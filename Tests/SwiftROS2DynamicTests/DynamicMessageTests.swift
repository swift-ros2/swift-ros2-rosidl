import ActionMsgs
import BuiltinInterfaces
import RclInterfaces
import SwiftROS2CDR
import SwiftROS2Dynamic
import SwiftROS2Messages
import TypeDescriptionInterfaces
import XCTest

final class DynamicMessageTests: XCTestCase {
    /// Every generated message type is read the same through its description as by its own code.
    func testGeneratedTypesReadTheSame() throws {
        var generator = SplitMix64(state: 1)
        let types: [any (ROS2Message & ROS2DescribedMessage).Type] =
            RclInterfacesMessageTypes.all + ActionMsgsMessageTypes.all + BuiltinInterfacesMessageTypes.all
            + TypeDescriptionInterfacesMessageTypes.all
        XCTAssertGreaterThan(types.count, 20)
        for type in types {
            let dynamic = try DynamicMessageType(describing: type)
            XCTAssertEqual(dynamic.name, type.rosTypeName)
            for _ in 0..<20 {
                let data = try dynamic.encode(content(for: dynamic, using: &generator))
                let message = try DynamicMessage(type: dynamic, data: data)
                XCTAssertEqual(message.trailingByteCount, 0)
                let generated = try type.init(from: CDRDecoder(data: data))
                assertSame(message, generated, dynamic.name)
                let encoder = CDREncoder()
                encoder.writeEncapsulationHeader()
                try generated.encode(to: encoder)
                XCTAssertEqual(encoder.getData(), data, dynamic.name)
            }
        }
    }

    func testTheFieldsOfADistribution() throws {
        let definition = "uint8 level\n"
        let type = try DynamicMessageType(named: "a_msgs/msg/A", definitions: ["a_msgs/msg/A": definition])
        XCTAssertEqual(type.fields.map(\.name), ["level"])
    }

    func testANestedMessageKeepsItsAlignment() throws {
        let type = try makeType("uint8 flag\nInner[] inner\nuint8 last\n", ["Inner": "uint8 a\nfloat64 b\n"])
        let data = try type.encode([
            "flag": 1, "inner": [["a": 2, "b": 2.5], ["a": 3, "b": -0.5]], "last": 9,
        ])
        let message = try DynamicMessage(type: type, data: data)
        guard case .array(let inner) = message.value(ofField: "inner"), case .message(let second) = inner[1] else {
            return XCTFail("no array of messages")
        }
        XCTAssertEqual(inner.count, 2)
        XCTAssertEqual(second.value(ofField: "a")?.number, 3)
        XCTAssertEqual(second.value(ofField: "b")?.number, -0.5)
        XCTAssertEqual(message.value(ofField: "last")?.number, 9)
        XCTAssertNil(message.value(ofField: "missing"))
        XCTAssertNil(message.value(ofFieldAt: 3))
    }

    func testAnEmptySequenceTakesNoAlignment() throws {
        let type = try makeType("float64[] values\nuint8 last\n")
        let data = try type.encode(["last": 7])
        XCTAssertEqual(data, Data([0, 1, 0, 0, 0, 0, 0, 0, 7]))
        XCTAssertEqual(try DynamicMessage(type: type, data: data).value(ofField: "last")?.number, 7)

        // At the end of a message there are no bytes for one either.
        let ending = try makeType("float64[] values\n")
        let message = try DynamicMessage(type: ending, data: ending.encode())
        guard case .array(let values) = message.value(ofField: "values") else { return XCTFail("no array") }
        XCTAssertTrue(values.isEmpty)
    }

    func testANestedMessageWithoutFieldsTakesOneByte() throws {
        let type = try makeType("Inner a\nInner[2] b\nuint8 last\n", ["Inner": "# nothing\n"])
        let data = try type.encode(["last": 7])
        XCTAssertEqual(data, Data([0, 1, 0, 0, 0, 0, 0, 7]))
        XCTAssertEqual(try DynamicMessage(type: type, data: data).value(ofField: "last")?.number, 7)
    }

    /// A message with more than its type allows was written along another type.
    func testABoundThatIsNotKept() throws {
        let wide = try makeType("string name\nint32[] few\n")
        let bounded = try makeType("string<=3 name\nint32[<=2] few\n")
        XCTAssertNoThrow(try DynamicMessage(type: bounded, data: wide.encode(["name": "abc", "few": [1, 2]])))
        XCTAssertThrowsError(try DynamicMessage(type: bounded, data: wide.encode(["name": "abcd"]))) {
            guard case .boundedStringTooLong(bytes: 4, max: 3)? = $0 as? CDRDecodingError else {
                return XCTFail("\($0)")
            }
        }
        XCTAssertThrowsError(try DynamicMessage(type: bounded, data: wide.encode(["few": [1, 2, 3]]))) {
            guard case .sequenceTooLarge(elements: 3, max: 2)? = $0 as? CDRDecodingError else {
                return XCTFail("\($0)")
            }
        }
    }

    func testASliceOfDataIsRead() throws {
        let type = try makeType("int32 a\nstring b\n")
        let data = try type.encode(["a": -5, "b": "text"])
        let slice = (Data([9, 9, 9]) + data).dropFirst(3)
        let message = try DynamicMessage(type: type, data: slice)
        XCTAssertEqual(message.value(ofField: "a")?.number, -5)
        guard case .string("text") = message.value(ofField: "b") else { return XCTFail("no string") }
    }

    func testAStringThatIsNotUTF8IsStillRead() throws {
        let type = try makeType("string a\n")
        let message = try DynamicMessage(type: type, data: Data([0, 1, 0, 0, 3, 0, 0, 0, 0x61, 0xFF, 0]))
        guard case .string(let text) = message.value(ofField: "a") else { return XCTFail("no string") }
        XCTAssertEqual(text, "a\u{FFFD}")
    }

    func testBytesAfterTheMessage() throws {
        let type = try makeType("uint8 a\n")
        XCTAssertEqual(try DynamicMessage(type: type, data: Data([0, 1, 0, 0, 1, 0, 0, 0])).trailingByteCount, 3)
    }

    /// A length is checked against the bytes that are there before anything is made for it.
    func testALengthPastTheEnd() throws {
        let type = try makeType("Inner[] inner\n", ["Inner": "float64[36] covariance\n"])
        let data = Data([0, 1, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertThrowsError(try DynamicMessage(type: type, data: data)) {
            guard case .unexpectedEndOfData? = $0 as? CDRDecodingError else { return XCTFail("\($0)") }
        }
    }

    // MARK: Writing

    func testContentThatDoesNotFit() throws {
        let type = try makeType(
            "uint8 mode\nInner pose\nInner[2] pair\nstring<=3 name\nint32[<=2] few\nfloat32 speed\nbool on\n",
            ["Inner": "float64 x\n"])
        func assertFails(
            _ content: [String: DynamicContent], _ error: DynamicContentError, line: UInt = #line
        ) {
            XCTAssertThrowsError(try type.encode(content), line: line) {
                XCTAssertEqual($0 as? DynamicContentError, error, line: line)
            }
        }
        assertFails(["mod": 1], .unknownField("mod"))
        assertFails(["pose": ["y": 1]], .unknownField("pose.y"))
        assertFails(["mode": 256], .outOfRange(field: "mode", expected: "uint8"))
        assertFails(["mode": -1], .outOfRange(field: "mode", expected: "uint8"))
        assertFails(["mode": 1.5], .outOfRange(field: "mode", expected: "uint8"))
        assertFails(["mode": "2"], .wrongKind(field: "mode", expected: "uint8"))
        assertFails(["on": 1], .wrongKind(field: "on", expected: "bool"))
        assertFails(["speed": 1e39], .outOfRange(field: "speed", expected: "float32"))
        assertFails(["pose": 1], .wrongKind(field: "pose", expected: "test_msgs/Inner"))
        assertFails(["pair": [["x": 1]]], .wrongCount(field: "pair", expected: 2, actual: 1))
        assertFails(["pair": [["x": 1], ["x": "a"]]], .wrongKind(field: "pair[1].x", expected: "float64"))
        assertFails(["name": "abcd"], .tooLong(field: "name", maximum: 3, actual: 4))
        assertFails(["few": [1, 2, 3]], .tooLong(field: "few", maximum: 2, actual: 3))
        XCTAssertNoThrow(try type.encode(["mode": 2.0, "speed": 1, "on": true, "name": "abc", "few": [1, 2]]))
    }

    func testADefaultThatCannotBeRead() throws {
        let type = try makeType("int32 a many\n")
        XCTAssertThrowsError(try type.encode()) {
            XCTAssertEqual($0 as? DynamicContentError, .invalidDefault(field: "a", text: "many"))
        }
        // Reading does not need it, nor does writing the field.
        XCTAssertNoThrow(try DynamicMessage(type: type, data: try type.encode(["a": 1])))
    }

    // MARK: Helpers

    private func makeType(_ text: String, _ nested: [String: String] = [:]) throws -> DynamicMessageType {
        var definitions = ["test_msgs/msg/Outer": text]
        for (name, text) in nested { definitions["test_msgs/msg/\(name)"] = text }
        return try DynamicMessageType(named: "test_msgs/msg/Outer", definitions: definitions)
    }

    private func content(for type: DynamicMessageType, using generator: inout SplitMix64) -> [String: DynamicContent] {
        var content: [String: DynamicContent] = [:]
        for field in type.fields { content[field.name] = self.content(for: field.type, using: &generator) }
        return content
    }

    private func content(for type: DynamicFieldType, using generator: inout SplitMix64) -> DynamicContent {
        switch type {
        case .bool: return .bool(.random(using: &generator))
        case .byte, .uint8: return .int(.random(in: 0...255, using: &generator))
        case .int8: return .int(.random(in: -128...127, using: &generator))
        case .int16: return .int(Int64(Int16.random(in: .min ... .max, using: &generator)))
        case .uint16: return .int(Int64(UInt16.random(in: .min ... .max, using: &generator)))
        case .int32: return .int(Int64(Int32.random(in: .min ... .max, using: &generator)))
        case .uint32: return .int(Int64(UInt32.random(in: .min ... .max, using: &generator)))
        case .int64: return .int(.random(in: .min ... .max, using: &generator))
        case .uint64: return .uint(.random(in: .min ... .max, using: &generator))
        case .float32, .float64: return .float(Double(Int.random(in: -4096...4096, using: &generator)) / 64)
        case .string: return .string(["", "a", "map", "Größe"].randomElement(using: &generator) ?? "")
        case .message(let message): return .fields(content(for: message, using: &generator))
        case .array(let element, let length):
            return .elements((0..<length).map { _ in content(for: element, using: &generator) })
        case .sequence(let element, let maxLength):
            let count = Int.random(in: 0...min(maxLength ?? 4, 4), using: &generator)
            return .elements((0..<count).map { _ in content(for: element, using: &generator) })
        }
    }

    private func assertSame(_ message: DynamicMessage, _ generated: any ROS2DescribedMessage, _ path: String) {
        for (index, field) in message.type.fields.enumerated() {
            assertSame(message.value(ofFieldAt: index), generated.value(ofField: field.name), "\(path).\(field.name)")
        }
    }

    private func assertSame(_ value: DynamicValue?, _ generated: ROS2FieldValue?, _ path: String) {
        switch (value, generated) {
        case (.bool(let a), .bool(let b)): XCTAssertEqual(a, b, path)
        case (.int(let a), .int(let b)): XCTAssertEqual(a, b, path)
        case (.uint(let a), .uint(let b)): XCTAssertEqual(a, b, path)
        case (.float(let a), .float(let b)): XCTAssertEqual(a, b, path)
        case (.string(let a), .string(let b)): XCTAssertEqual(a, b, path)
        case (.message(let a), .message(let b)): assertSame(a, b, path)
        case (.array(let a), .array(let b)):
            XCTAssertEqual(a.count, b.count, path)
            for (index, (a, b)) in zip(a, b).enumerated() { assertSame(a, b, "\(path)[\(index)]") }
        default: XCTFail("\(path): the kinds differ")
        }
    }
}
