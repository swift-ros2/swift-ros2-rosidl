import SwiftROS2Dynamic
import TypeDescriptionInterfaces
import XCTest

/// Descriptions no robot sends: each is refused, and none takes long.
final class DynamicTypeLimitTests: XCTestCase {
    private typealias Description = TypeDescriptionInterfaces.TypeDescription

    private func type(_ name: String, _ fields: [(String, FieldType)]) -> IndividualTypeDescription {
        IndividualTypeDescription(
            typeName: "a_msgs/msg/\(name)", fields: fields.map { Field(name: $0.0, type: $0.1) })
    }

    private func nested(_ name: String, id: UInt8 = FieldType.FIELD_TYPE_NESTED_TYPE, capacity: UInt64 = 0) -> FieldType
    {
        FieldType(typeId: id, capacity: capacity, nestedTypeName: "a_msgs/msg/\(name)")
    }

    private func assertRefused(_ types: [IndividualTypeDescription], _ error: DynamicTypeError, line: UInt = #line) {
        let description = Description(typeDescription: types[0], referencedTypeDescriptions: Array(types.dropFirst()))
        XCTAssertThrowsError(try DynamicMessageType(description), line: line) {
            XCTAssertEqual($0 as? DynamicTypeError, error, line: line)
        }
    }

    func testATypeThatIsNotThere() {
        assertRefused(
            [type("A", [("b", nested("B"))])], .missingType("a_msgs/msg/B", referrer: "a_msgs/msg/A"))
    }

    func testATypeThatContainsItself() {
        assertRefused([type("A", [("a", nested("A"))])], .recursiveType("a_msgs/msg/A"))
        assertRefused(
            [type("A", [("b", nested("B", id: 145))]), type("B", [("a", nested("A"))])],
            .recursiveType("a_msgs/msg/A"))
    }

    func testADeepType() {
        let types = (0..<100).map { index in
            type("T\(index)", [index == 99 ? ("x", FieldType(typeId: 11)) : ("next", nested("T\(index + 1)"))])
        }
        assertRefused(types, .tooLarge("a_msgs/msg/T32"))
    }

    /// The depth counts also below a type that was already made for another field.
    func testADeepTypeUnderAnother() {
        func chain(_ name: String, to end: FieldType) -> [IndividualTypeDescription] {
            (0..<20).map { type("\(name)\($0)", [("next", $0 == 19 ? end : nested("\(name)\($0 + 1)"))]) }
        }
        let types =
            [type("A", [("lower", nested("L0")), ("upper", nested("U0"))])]
            + chain("L", to: FieldType(typeId: 11)) + chain("U", to: nested("L0"))
        assertRefused(types, .tooLarge("a_msgs/msg/U7"))
    }

    /// Ten fields of the next type each: ten to the power of the depth.
    func testATypeThatGrowsWithItsDepth() {
        let types = (0..<20).map { index in
            type(
                "T\(index)",
                (0..<10).map { ("f\($0)", index == 19 ? FieldType(typeId: 11) : nested("T\(index + 1)")) })
        }
        assertRefused(types, .tooLarge("a_msgs/msg/T15"))
    }

    func testAnArrayPastAnySize() {
        for capacity: UInt64 in [.max, 1 << 40, 1 << 27] {
            assertRefused(
                [type("A", [("x", FieldType(typeId: FieldType.FIELD_TYPE_DOUBLE_ARRAY, capacity: capacity))])],
                .tooLarge("a_msgs/msg/A"))
        }
        assertRefused(
            [type("A", [("x", FieldType(typeId: FieldType.FIELD_TYPE_DOUBLE_ARRAY))])],
            .unsupportedField(type: "a_msgs/msg/A", field: "x"))
    }

    /// The numbers of `FieldType.msg`: a value, and 48 further an array, a bounded and an unbounded
    /// sequence of it.
    func testEveryNumber() throws {
        let names: [UInt8: String] = [
            1: "a_msgs/B", 2: "int8", 3: "uint8", 4: "int16", 5: "uint16", 6: "int32", 7: "uint32", 8: "int64",
            9: "uint64", 10: "float32", 11: "float64", 13: "uint8", 15: "bool", 16: "byte", 17: "string",
            21: "string<=5",
        ]
        for (id, name) in names {
            for (block, suffix) in ["", "[3]", "[<=3]", "[]"].enumerated() {
                let field = FieldType(
                    typeId: id + 48 * UInt8(block), capacity: 3, stringCapacity: 5, nestedTypeName: "a_msgs/msg/B")
                let description = Description(
                    typeDescription: type("A", [("x", field)]),
                    referencedTypeDescriptions: [type("B", [("y", FieldType(typeId: 11))])])
                let made = try DynamicMessageType(description)
                XCTAssertEqual(made.fields.first?.type.definitionText, name + suffix)
            }
        }
    }

    func testUnknownNumbers() {
        for id: UInt8 in [0, 12, 14, 18, 19, 20, 22, 23, 48, 60, 193, 255] {
            assertRefused(
                [type("A", [("x", FieldType(typeId: id, capacity: 1))])],
                .unsupportedField(type: "a_msgs/msg/A", field: "x"))
        }
    }

    func testTextThatIsNoDefinition() {
        XCTAssertThrowsError(
            try DynamicMessageType(named: "a_msgs/msg/A", definitions: ["a_msgs/msg/A": "int32 a\nfloat64[ b\n"])
        ) {
            guard case .invalidDefinition("a_msgs/msg/A", let reason)? = $0 as? DynamicTypeError else {
                return XCTFail("\($0)")
            }
            XCTAssertTrue(reason.hasPrefix("line 2: "), reason)
        }
        XCTAssertThrowsError(try DynamicMessageType(named: "a_msgs/msg/A", definitions: [:])) {
            XCTAssertEqual($0 as? DynamicTypeError, .missingType("a_msgs/msg/A", referrer: nil))
        }
    }
}
