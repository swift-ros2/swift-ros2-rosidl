import Foundation
import Testing

@testable import SwiftROS2Gen

@Suite("SwiftEmitter describes the fields of every message type")
struct EmitterDescriptionTests {
    private static func emit(_ fields: [FieldIR], constants: [ConstantIR] = []) -> String {
        let ir = MessageIR(
            package: "test_msgs", typeName: "Described", fields: fields, constants: constants,
            perDistroHashes: ["jazzy": "RIHS01_" + String(repeating: "0", count: 64)])
        return SwiftEmitter.emit(ir, sourceLabel: "test_msgs/msg/Described.msg")
    }

    @Test("ROS names, types and default values go into fields; values are read by position")
    func fieldsAndValues() {
        let out = Self.emit([
            FieldIR(
                ros2Name: "angle_min", swiftName: "angleMin", type: .primitive(.float32),
                defaultValue: .float(-1.5)),
            FieldIR(
                ros2Name: "covariance", swiftName: "covariance",
                type: .array(element: .primitive(.float64), length: 3),
                defaultValue: .array([.float(0), .float(1), .float(2)])),
            FieldIR(
                ros2Name: "frame", swiftName: "frame", type: .boundedString(isWide: false, upperBound: 8),
                defaultValue: .string("base \"link\"")),
            FieldIR(
                ros2Name: "points", swiftName: "points",
                type: .sequence(element: .nested(package: "geometry_msgs", typeName: "Point"), upperBound: 4)),
        ])
        #expect(out.contains("public struct Described: ROS2Message, ROS2DescribedMessage, Equatable, Sendable {"))
        #expect(out.contains("    public static let rosTypeName = \"test_msgs/msg/Described\"\n"))
        #expect(out.contains("        ROS2Field(name: \"angle_min\", type: .float32, defaultValue: \"-1.5\"),\n"))
        #expect(
            out.contains(
                "        ROS2Field(name: \"covariance\", type: .array(.float64, length: 3), "
                    + "defaultValue: \"[0.0, 1.0, 2.0]\"),\n"))
        #expect(
            out.contains(
                "        ROS2Field(name: \"frame\", type: .string(maxLength: 8), "
                    + "defaultValue: \"\\\"base \\\\\\\"link\\\\\\\"\\\"\"),\n"))
        #expect(
            out.contains("        ROS2Field(name: \"points\", type: .sequence(.message(Point.self), maxLength: 4)),\n"))
        #expect(out.contains("        case 0: return .float(Double(angleMin))\n"))
        #expect(out.contains("        case 1: return .array(ROS2ArrayValue(covariance))\n"))
        #expect(out.contains("        case 2: return .string(frame)\n"))
        #expect(out.contains("        case 3: return .array(ROS2ArrayValue(points))\n"))
        #expect(out.contains("        default: return nil\n"))
        #expect(!out.contains("public static let constants"))
    }

    @Test("a field named index is read through self, past the parameter")
    func indexField() {
        let out = Self.emit([FieldIR(ros2Name: "index", swiftName: "index", type: .primitive(.uint32))])
        #expect(out.contains("    public func value(ofFieldAt index: Int) -> ROS2FieldValue? {\n"))
        #expect(out.contains("        case 0: return .uint(UInt64(self.index))\n"))
    }

    @Test("constants are listed in definition order; a type without fields reads nothing")
    func constantsOnly() {
        let out = Self.emit(
            [],
            constants: [
                ConstantIR(ros2Name: "LIMIT", swiftName: "LIMIT", type: .int16, value: .int(-3)),
                ConstantIR(ros2Name: "NAME", swiftName: "NAME", type: .string, value: .string("a")),
            ])
        #expect(out.contains("    public static let fields: [ROS2Field] = []\n"))
        #expect(out.contains("        ROS2Constant(name: \"LIMIT\", type: .int16, value: \"-3\"),\n"))
        #expect(
            out.contains(
                "        ROS2Constant(name: \"NAME\", type: .string(maxLength: nil), value: \"\\\"a\\\"\"),\n"))
        #expect(out.contains("    public func value(ofFieldAt index: Int) -> ROS2FieldValue? { nil }\n"))
    }

    @Test("a line past 120 columns puts one argument on each line; one element has no comma")
    func wrapsLongLines() {
        let out = Self.emit([
            FieldIR(
                ros2Name: "a_rather_long_field_name_for_wrapping", swiftName: "aRatherLongFieldNameForWrapping",
                type: .sequence(
                    element: .nested(package: "some_long_package_msgs", typeName: "SomeLongMessageName"),
                    upperBound: 16))
        ])
        #expect(
            out.contains(
                """
                        ROS2Field(
                            name: "a_rather_long_field_name_for_wrapping",
                            type: .sequence(.message(SomeLongMessageName.self), maxLength: 16)
                        )

                """))
        for line in out.split(separator: "\n") {
            #expect(line.count <= 120, "\(line)")
        }
    }

    @Test("a package's type list names its message types in ROS name order")
    func typeList() {
        let file = Pipeline.typeListFile(package: "demo_msgs", structNames: ["Alpha", "BoolMsg"])
        #expect(file.relativePath == "DemoMsgs/DemoMsgsMessageTypes.swift")
        #expect(
            file.contents == """
                // Generated by swift-ros2-gen \u{2014} DO NOT EDIT.
                // Source: demo_msgs/msg

                import SwiftROS2Messages

                /// The message types of the ROS package `demo_msgs`.
                public enum DemoMsgsMessageTypes {
                    /// Every message type of `demo_msgs/msg`, sorted by ROS type name.
                    public static let all: [any (ROS2Message & ROS2DescribedMessage).Type] = [
                        Alpha.self,
                        BoolMsg.self,
                    ]
                }

                """)
    }
}
