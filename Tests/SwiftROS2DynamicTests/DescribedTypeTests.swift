import SwiftROS2CDR
import SwiftROS2Dynamic
import TypeDescriptionInterfaces
import XCTest

/// Types from the answers of a real node, and messages of them that rclpy wrote.
final class DescribedTypeTests: XCTestCase {
    func testReadsWhatRclpyWrote() throws {
        var count = 0
        for described in DescribedType.all {
            for sample in described.messages {
                let type = try described.messageType(sample.type)
                XCTAssertEqual(type.name, sample.type)
                let message = try DynamicMessage(type: type, data: sample.data)
                XCTAssertLessThan(message.trailingByteCount, 4, sample.type)
                if let values = sample.values { assertEqual(message, values, sample.type) }
                count += 1
            }
        }
        XCTAssertEqual(count, 147)
    }

    func testWritesTheBytesRclpyWrites() throws {
        for described in DescribedType.all {
            for sample in described.messages {
                let type = try described.messageType(sample.type)
                // No values: the defaults of the definition, which rclpy sets by itself.
                let data = try type.encode(sample.values?.mapValues(\.content) ?? [:])
                XCTAssertEqual(data, Data(sample.data.prefix(data.count)), sample.type)
                XCTAssertLessThan(sample.data.count - data.count, 4, sample.type)
            }
        }
    }

    /// The text of a definition and the numbers of a description say the same of a type.
    func testTextAndDescriptionGiveTheSameType() throws {
        for described in DescribedType.all where !described.type.hasSuffix("WStrings") {
            let response = try described.response()
            let definitions = Dictionary(
                response.typeSources.map { ($0.typeName, $0.rawFileContents) }, uniquingKeysWith: { first, _ in first })
            for name in Set(described.messages.map(\.type)) {
                let fromDescription = try described.messageType(name)
                let fromText = try DynamicMessageType(named: name, definitions: definitions)
                XCTAssertEqual(fromText.constants, fromDescription.constants, name)
                XCTAssertEqual(fromText.constantGroups, fromDescription.constantGroups, name)
                XCTAssertEqual(
                    fromText.fields.map { "\($0.type.definitionText) \($0.name)" },
                    fromDescription.fields.map { "\($0.type.definitionText) \($0.name)" }, name)
                // The spelling of a default differs, its value does not. (rosidl adds backslashes to a
                // line with both quotes in the text it compiles into a node, which only Strings has.)
                if name == "test_msgs/msg/Strings" { continue }
                XCTAssertEqual(try fromText.encode(), try fromDescription.encode(), name)
            }
        }
    }

    func testConstantsAndTheirComments() throws {
        let type = try DescribedType.named("sensor_msgs/msg/BatteryState").messageType("")
        let status = type.constants.filter { $0.name.hasPrefix("POWER_SUPPLY_STATUS_") }
        XCTAssertEqual(status.map(\.value), ["0", "1", "2", "3", "4"])
        XCTAssertEqual(status.map(\.number), [0, 1, 2, 3, 4])
        XCTAssertEqual(status.first?.type, .uint8)
        XCTAssertEqual(type.constantGroups.count, 3)
        XCTAssertEqual(type.constantGroups.first?.constants, 0..<5)
        XCTAssertEqual(type.constantGroups.map(\.constants).last?.upperBound, type.constants.count)
    }

    /// A node on rmw_cyclonedds_cpp ends the text of a source with a NUL where the file has its
    /// last newline, and what follows a NUL is no text.
    func testReadsTheSourcesOfANodeOnCycloneDDS() throws {
        for end in ["\0", "\0\u{1}x"] {
            for described in DescribedType.all where !described.type.hasSuffix("WStrings") {
                let response = try described.response()
                let sources = response.typeSources.map {
                    TypeSource(
                        typeName: $0.typeName, encoding: $0.encoding,
                        rawFileContents: $0.rawFileContents.isEmpty ? "" : $0.rawFileContents + end)
                }
                func assertEqual<T: Equatable>(_ type: (TypeDescription, [TypeSource]) throws -> T) throws {
                    XCTAssertEqual(
                        try type(response.typeDescription, sources),
                        try type(response.typeDescription, response.typeSources), described.type)
                }
                if described.type.contains("/action/") {
                    try assertEqual { try DynamicActionType($0, sources: $1) }
                } else if described.type.contains("/srv/") {
                    try assertEqual { try DynamicServiceType($0, sources: $1) }
                } else {
                    try assertEqual { try DynamicMessageType($0, sources: $1) }
                }
            }
        }
    }

    func testAMessageWithoutFields() throws {
        let type = try DescribedType.named("test_msgs/msg/Empty").messageType("")
        XCTAssertTrue(type.fields.isEmpty)
        XCTAssertEqual(try type.encode(), Data([0, 1, 0, 0, 0]))
        XCTAssertNoThrow(try DynamicMessage(type: type, data: Data([0, 1, 0, 0, 0])))
        XCTAssertThrowsError(try DynamicMessage(type: type, data: Data([0, 1, 0, 0])))
    }

    func testAWideStringIsRefused() throws {
        XCTAssertThrowsError(try DescribedType.named("test_msgs/msg/WStrings").messageType("")) {
            XCTAssertEqual(
                $0 as? DynamicTypeError, .unsupportedField(type: "test_msgs/msg/WStrings", field: "wstring_value"))
        }
    }

    func testAMessageIsNoService() throws {
        let response = try DescribedType.named("test_msgs/msg/Nested").response()
        XCTAssertThrowsError(try DynamicServiceType(response.typeDescription)) {
            XCTAssertEqual($0 as? DynamicTypeError, .notAService("test_msgs/msg/Nested"))
        }
    }

    /// Every message is refused when it ends early, whatever byte it ends at.
    func testBytesThatEndEarly() throws {
        for name in ["test_msgs/msg/BoundedSequences", "test_msgs/msg/Strings", "sensor_msgs/msg/BatteryState"] {
            let described = try DescribedType.named(name)
            let type = try described.messageType(name)
            let data = try type.encode(try XCTUnwrap(described.messages.first?.values).mapValues(\.content))
            for count in 0..<data.count {
                XCTAssertThrowsError(try DynamicMessage(type: type, data: data.prefix(count)), "\(name) \(count)")
            }
        }
    }

    /// Random bytes are read or refused, never more.
    func testRandomBytes() throws {
        var generator = SplitMix64(state: 7)
        for name in ["test_msgs/msg/UnboundedSequences", "test_msgs/msg/BoundedSequences", "test_msgs/msg/MultiNested"]
        {
            let described = try DescribedType.named(name)
            let type = try described.messageType(name)
            let valid = try XCTUnwrap(described.messages.first?.data)
            for _ in 0..<300 {
                var bytes = [UInt8](valid)
                for _ in 0..<3 {
                    bytes[Int.random(in: 4..<bytes.count, using: &generator)] = .random(in: 0...255, using: &generator)
                }
                if let message = try? DynamicMessage(type: type, data: Data(bytes)) { visit(.message(message)) }
            }
        }
    }

    private func visit(_ value: DynamicValue?) {
        switch value {
        case .message(let message): for index in message.type.fields.indices { visit(message.value(ofFieldAt: index)) }
        case .array(let values): for value in values.prefix(100) { visit(value) }
        case nil: XCTFail("a field of a message that was made has no value")
        default: break
        }
    }
}

/// A small generator with a seed, so that a failure repeats.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
