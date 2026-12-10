import Foundation
import Testing

@testable import SwiftROS2Gen

/// A sequence field keeps its default, as rosidl does (swift-ros2/swift-ros2-rosidl#56).
@Suite("Sequence defaults")
struct SequenceDefaultTests {
    private static func field(_ type: IDLFieldType, _ expression: String, line: Int = 1) -> IDLFile {
        IDLFile(
            package: "fake_pkg", typeName: "Foo",
            fields: [IDLField(name: "values", type: type, defaultExpression: expression, sourceLine: line)])
    }

    @Test(
        "a sequence default is parsed like an array's",
        arguments: [
            (
                IDLFieldType.sequence(element: .primitive(.int32), upperBound: nil), "[1, 2, 3]",
                DefaultValue.array([.int(1), .int(2), .int(3)])
            ),
            (.sequence(element: .primitive(.int32), upperBound: 3), "[4, 5]", .array([.int(4), .int(5)])),
            (.sequence(element: .primitive(.int32), upperBound: 2), "[4, 5]", .array([.int(4), .int(5)])),
            (
                .sequence(element: .primitive(.float64), upperBound: nil), "[0.5, -1]",
                .array([.float(0.5), .float(-1)])
            ),
            (
                .sequence(element: .primitive(.bool), upperBound: nil), "[true, false]",
                .array([.bool(true), .bool(false)])
            ),
            (.sequence(element: .primitive(.int32), upperBound: nil), "[]", .array([])),
            (.sequence(element: .primitive(.int32), upperBound: nil), " [ ] ", .array([])),
            (.sequence(element: .nested(package: "fake_pkg", typeName: "Bar"), upperBound: nil), "[]", .array([])),
        ])
    func parses(_ type: IDLFieldType, _ expression: String, _ expected: DefaultValue) throws {
        let ir = try IRBuilder.build(jazzy: Self.field(type, expression))
        #expect(ir.fields[0].defaultValue == expected)
    }

    @Test("a string item keeps a comma inside its quotes")
    func quotedComma() throws {
        let ir = try IRBuilder.build(
            jazzy: Self.field(
                .sequence(element: .primitive(.string), upperBound: nil), #"["", "max, value", "min value"]"#))
        #expect(ir.fields[0].defaultValue == .array([.string(""), .string("max, value"), .string("min value")]))
    }

    @Test("a bounded sequence's default may not hold more than its bound")
    func overBound() {
        #expect(throws: IRBuildError("default for 'values' has 3 elements, exceeds bound 2", line: 4)) {
            _ = try IRBuilder.build(
                jazzy: Self.field(.sequence(element: .primitive(.int32), upperBound: 2), "[1, 2, 3]", line: 4))
        }
    }

    @Test("a sequence default that is no list, or has an empty item, is an error")
    func malformed() {
        #expect(throws: IRBuildError("default for sequence field 'values' must be '[...]', got '1, 2'", line: 1)) {
            _ = try IRBuilder.build(jazzy: Self.field(.sequence(element: .primitive(.int32), upperBound: nil), "1, 2"))
        }
        #expect(throws: IRBuildError.self) {
            _ = try IRBuilder.build(
                jazzy: Self.field(.sequence(element: .primitive(.int32), upperBound: nil), "[1, , 2]"))
        }
    }

    @Test("the generated init and the field descriptions carry the default")
    func generated() throws {
        let input = try TempIDLPackage.make([
            "msg/Seq.msg": "int32[] values [1, 2, 3]\nint32[<=3] bounded [4, 5]\nint32 plain 7\nint32[] none\n"
        ])
        defer { TempIDLPackage.remove(input) }
        let files = try Pipeline.generateMulti([.init(input: input)])
        let source = try #require(files.first { $0.relativePath == "FixtureMsgs/Seq.swift" }?.contents)
        #expect(source.contains("        values: [Int32] = [1, 2, 3],\n"))
        #expect(source.contains("        bounded: [Int32] = [4, 5],\n"))
        #expect(source.contains("        plain: Int32 = 7,\n"))
        #expect(source.contains("        none: [Int32] = []\n"))
        #expect(
            source.contains(
                "        ROS2Field(name: \"values\", type: .sequence(.int32, maxLength: nil), defaultValue: \"[1, 2, 3]\"),\n"
            ))
        #expect(
            source.contains(
                "        ROS2Field(name: \"bounded\", type: .sequence(.int32, maxLength: 3), defaultValue: \"[4, 5]\"),\n"
            ))
        #expect(source.contains("        ROS2Field(name: \"none\", type: .sequence(.int32, maxLength: nil)),\n"))
    }
}
