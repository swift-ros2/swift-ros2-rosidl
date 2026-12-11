import BuiltinInterfaces
import Foundation
import RclInterfaces
import SwiftROS2Messages
import XCTest

/// The descriptions swift-ros2-gen writes into the generated types: field names and types,
/// values read by position or name, the `ros2msg` definition and the package's type list.
final class MessageDescriptionTests: XCTestCase {

    func testFieldsUseROSNamesInDefinitionOrder() {
        XCTAssertEqual(
            ParameterDescriptor.fields.map(\.name),
            [
                "name", "type", "description", "additional_constraints", "read_only", "dynamic_typing",
                "floating_point_range", "integer_range",
            ])
        XCTAssertEqual(ParameterDescriptor.fields[6].type, .sequence(.message(FloatingPointRange.self), maxLength: 1))
        XCTAssertEqual(ParameterDescriptor.fields[4].defaultValue, "false")
        XCTAssertEqual(ParameterDescriptor.rosTypeName, ParameterDescriptor.typeInfo.typeName)
        XCTAssertEqual(ParameterDescriptor.fieldIndex(named: "read_only"), 4)
        XCTAssertNil(ParameterDescriptor.fieldIndex(named: "readOnly"))
    }

    func testValueOfFieldReadsEveryKind() throws {
        let value = ParameterValue(
            type: ParameterType.PARAMETER_INTEGER, boolValue: true, integerValue: -42, doubleValue: 2.5,
            stringValue: "text", byteArrayValue: [0xAA, 0x01], boolArrayValue: [false, true],
            integerArrayValue: [7, -8, 9], doubleArrayValue: [0.25], stringArrayValue: ["a", "b"])

        XCTAssertEqual(value.value(ofField: "type")?.number, Double(ParameterType.PARAMETER_INTEGER))
        XCTAssertEqual(value.value(ofField: "bool_value")?.number, 1)
        XCTAssertEqual(value.value(ofField: "integer_value")?.number, -42)
        XCTAssertEqual(value.value(ofField: "double_value")?.number, 2.5)
        guard case .string("text") = value.value(ofField: "string_value") else {
            return XCTFail("string_value")
        }
        XCTAssertNil(value.value(ofField: "string_value")?.number)

        let bytes = try XCTUnwrap(array(value.value(ofField: "byte_array_value")))
        XCTAssertEqual(bytes.map(\.number), [0xAA, 0x01])
        guard case .uint(0xAA) = bytes[0] else { return XCTFail("a byte is unsigned") }
        let integers = try XCTUnwrap(array(value.value(ofField: "integer_array_value")))
        XCTAssertEqual(integers.count, 3)
        guard case .int(-8) = integers[1] else { return XCTFail("an int64 is signed") }
        XCTAssertEqual(try XCTUnwrap(array(value.value(ofField: "bool_array_value"))).map(\.number), [0, 1])
        XCTAssertEqual(try XCTUnwrap(array(value.value(ofField: "double_array_value"))).map(\.number), [0.25])
        let strings = try XCTUnwrap(array(value.value(ofField: "string_array_value")))
        guard case .string("b") = strings[1] else { return XCTFail("string_array_value[1]") }
    }

    func testNestedMessageIsReadThroughItsOwnDescription() throws {
        let log = Log(stamp: Time(sec: 12, nanosec: 34), level: Log.WARN, name: "node")
        guard case .message(let stamp) = log.value(ofField: "stamp") else { return XCTFail("stamp") }
        XCTAssertEqual(stamp.value(ofField: "sec")?.number, 12)
        XCTAssertEqual(stamp.value(ofField: "nanosec")?.number, 34)
        XCTAssertEqual((stamp as? Time)?.nanosec, 34)
        XCTAssertEqual(log.value(ofField: "level")?.number, Double(Log.WARN))

        let event = ParameterEvent(
            newParameters: [Parameter(name: "a", value: ParameterValue(doubleValue: 1.5))])
        let list = try XCTUnwrap(array(event.value(ofField: "new_parameters")))
        guard case .message(let parameter) = list[0], case .message(let inner) = parameter.value(ofField: "value")
        else { return XCTFail("new_parameters[0].value") }
        XCTAssertEqual(inner.value(ofField: "double_value")?.number, 1.5)
    }

    func testNoValueOutsideTheFields() {
        let time = Time(sec: 1, nanosec: 2)
        XCTAssertNil(time.value(ofFieldAt: -1))
        XCTAssertNil(time.value(ofFieldAt: Time.fields.count))
        XCTAssertNil(time.value(ofField: "nanoseconds"))
        XCTAssertNotNil(time.value(ofFieldAt: Time.fields.count - 1))
    }

    func testDefinitionListsEachDependencyAfterTheType() {
        let separator = String(repeating: "=", count: 80)
        XCTAssertEqual(
            ParameterDescriptor.messageDefinition(for: .jazzy),
            """
            string name
            uint8 type
            string description
            string additional_constraints
            bool read_only false
            bool dynamic_typing false
            rcl_interfaces/FloatingPointRange[<=1] floating_point_range
            rcl_interfaces/IntegerRange[<=1] integer_range
            \(separator)
            MSG: rcl_interfaces/FloatingPointRange
            float64 from_value
            float64 to_value
            float64 step
            \(separator)
            MSG: rcl_interfaces/IntegerRange
            int64 from_value
            int64 to_value
            uint64 step

            """)
    }

    func testDefinitionVisitsDependenciesDepthFirstAndOnce() {
        let text = ParameterEvent.messageDefinition(for: .lyrical)
        let headers = text.split(separator: "\n").filter { $0.hasPrefix("MSG: ") }
        XCTAssertEqual(
            headers,
            ["MSG: builtin_interfaces/Time", "MSG: rcl_interfaces/Parameter", "MSG: rcl_interfaces/ParameterValue"])
        XCTAssertTrue(text.hasPrefix("builtin_interfaces/Time stamp\nstring node\n"))
        XCTAssertTrue(text.contains("rcl_interfaces/Parameter[] deleted_parameters\n"))
        XCTAssertTrue(text.contains("MSG: rcl_interfaces/ParameterValue\nuint8 type\nbool bool_value\n"))
        XCTAssertTrue(text.contains("\nstring[] string_array_value\n"))
    }

    func testDefinitionStartsWithTheConstants() {
        let text = Log.messageDefinition(for: .kilted)
        XCTAssertTrue(
            text.hasPrefix(
                "uint8 DEBUG=10\nuint8 INFO=20\nuint8 WARN=30\nuint8 ERROR=40\nuint8 FATAL=50\n"
                    + "builtin_interfaces/Time stamp\nuint8 level\n"))
        XCTAssertEqual(Log.constants.map(\.name), ["DEBUG", "INFO", "WARN", "ERROR", "FATAL"])
        XCTAssertTrue(Time.constants.isEmpty)
    }

    func testDefinitionHasTheFieldsOfTheDistribution() {
        func fieldLines(_ distro: ROS2Distro) -> [Substring] {
            ModernVarying.messageDefinition(for: distro).split(separator: "\n")
        }
        XCTAssertEqual(fieldLines(.humble), ["int32 a", "string until_lyrical"])
        XCTAssertEqual(fieldLines(.jazzy), ["int32 a", "float32 since_jazzy", "string until_lyrical"])
        XCTAssertEqual(
            fieldLines(.kilted), ["int32 a", "float32 since_jazzy", "uint8 kilted_only 7", "string until_lyrical"])
        XCTAssertEqual(fieldLines(.lyrical), ["int32 a", "float32 since_jazzy", "float64 since_lyrical"])
        XCTAssertEqual(fieldLines(.rolling), fieldLines(.lyrical))

        let kiltedOnly = ModernVarying.fields[2]
        XCTAssertEqual(ROS2Distro.allCases.filter(kiltedOnly.isPresent(in:)), [.kilted])
    }

    func testTypeListHoldsThePackagesMessagesByName() {
        let all = RclInterfacesMessageTypes.all
        let names = all.map { $0.rosTypeName }
        XCTAssertEqual(names, names.sorted())
        XCTAssertTrue(names.contains("rcl_interfaces/msg/ParameterDescriptor"))
        XCTAssertFalse(names.contains { $0.contains("/srv/") })
        for type in all {
            XCTAssertEqual(type.rosTypeName, type.typeInfo.typeName)
        }
        XCTAssertEqual(BuiltinInterfacesMessageTypes.all.map { $0.rosTypeName }.count, 2)
    }

    private func array(_ value: ROS2FieldValue?) -> ROS2ArrayValue? {
        guard case .array(let elements) = value else { return nil }
        return elements
    }
}
