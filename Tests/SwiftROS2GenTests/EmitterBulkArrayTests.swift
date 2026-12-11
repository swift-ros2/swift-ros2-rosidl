import Foundation
import Testing

@testable import SwiftROS2Gen

@Suite("SwiftEmitter writes and reads arrays of fixed-width primitives in one call")
struct EmitterBulkArrayTests {
    private static func emit(_ fields: [FieldIR]) -> String {
        let ir = MessageIR(
            package: "test_msgs", typeName: "Arrays", fields: fields,
            perDistroHashes: ["jazzy": "RIHS01_" + String(repeating: "0", count: 64)])
        return SwiftEmitter.emit(ir, sourceLabel: "test_msgs/msg/Arrays.msg")
    }

    private static func field(_ name: String, _ type: FieldType) -> FieldIR {
        FieldIR(ros2Name: name, swiftName: name, type: type)
    }

    @Test(
        "every fixed-width primitive, as a fixed array and as a sequence",
        arguments: [
            (PrimitiveType.bool, "Bool"), (.byte, "UInt8"), (.uint8, "UInt8"), (.char, "Int8"),
            (.int8, "Int8"), (.int16, "Int16"), (.uint16, "UInt16"), (.int32, "Int32"),
            (.uint32, "UInt32"), (.int64, "Int64"), (.uint64, "UInt64"), (.float32, "Float32"),
            (.float64, "Float64"),
        ])
    func scalar(primitive: PrimitiveType, method: String) {
        let out = Self.emit([
            Self.field("fixed", .array(element: .primitive(primitive), length: 9)),
            Self.field("open", .sequence(element: .primitive(primitive), upperBound: nil)),
        ])
        #expect(out.contains("        encoder.write\(method)Array(fixed)\n"))
        #expect(out.contains("        self.fixed = try decoder.read\(method)Array(count: 9)\n"))
        #expect(out.contains("        encoder.writeUInt32(UInt32(open.count))\n") || method == "UInt8")
        if method == "UInt8" {
            // A byte sequence keeps writeUInt8Sequence and the byte-sequence length cap.
            #expect(out.contains("        encoder.writeUInt8Sequence(open)\n"))
            #expect(
                out.contains("        self.open = try decoder.readUInt8Array(count: decoder.readByteSequenceCount())\n")
            )
        } else {
            #expect(out.contains("        encoder.write\(method)Array(open)\n"))
            #expect(
                out.contains("        self.open = try decoder.read\(method)Array(count: decoder.readSequenceCount())\n")
            )
        }
        #expect(!out.contains("for v in"))
        #expect(!out.contains("reserveCapacity"))
    }

    @Test("a bounded sequence checks its bound before the elements are read")
    func bounded() {
        let out = Self.emit([Self.field("values", .sequence(element: .primitive(.float32), upperBound: 4))])
        #expect(out.contains("        guard values.count <= 4 else {\n"))
        #expect(out.contains("        encoder.writeFloat32Array(values)\n"))
        #expect(
            out.contains(
                """
                        do {
                            let count = try decoder.readSequenceCount()
                            guard count <= 4 else {
                                throw CDRDecodingError.sequenceTooLarge(elements: UInt32(count), max: 4)
                            }
                            self.values = try decoder.readFloat32Array(count: count)
                        }

                """))
    }

    @Test("strings, bounded strings and nested messages keep the per-element loop")
    func perElement() {
        let out = Self.emit([
            Self.field("names", .sequence(element: .primitive(.string), upperBound: nil)),
            Self.field("labels", .array(element: .boundedString(isWide: false, upperBound: 8), length: 2)),
            Self.field(
                "points", .sequence(element: .nested(package: "geometry_msgs", typeName: "Point"), upperBound: nil)),
        ])
        #expect(out.contains("for v in names {"))
        #expect(out.contains("for v in labels {"))
        #expect(out.contains("for v in points {"))
        #expect(!out.contains("Array(names)"))
    }
}
