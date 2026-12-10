import SwiftROS2Messages
import Testing

/// A described type written by hand, as swift-ros2-gen would write it.
private struct Point: ROS2DescribedMessage, Equatable {
    static let rosTypeName = "demo_msgs/msg/Point"
    static let fields: [ROS2Field] = [
        ROS2Field(name: "x", type: .float32),
        ROS2Field(name: "label", type: .string(maxLength: 8), defaultValue: "\"p\"", since: .jazzy),
    ]

    var x: Float = 0
    var label = "p"

    func value(ofFieldAt index: Int) -> ROS2FieldValue? {
        switch index {
        case 0: return .float(Double(x))
        case 1: return .string(label)
        default: return nil
        }
    }
}

@Suite("Message description types")
struct MessageDescriptionTypesTests {
    @Test("a field type is written as a message definition writes it")
    func definitionText() {
        let cases: [(ROS2FieldType, String)] = [
            (.float64, "float64"),
            (.byte, "byte"),
            (.string(maxLength: nil), "string"),
            (.string(maxLength: 8), "string<=8"),
            (.wstring(maxLength: 3), "wstring<=3"),
            (.array(.float64, length: 9), "float64[9]"),
            (.sequence(.int32, maxLength: nil), "int32[]"),
            (.sequence(.int32, maxLength: 4), "int32[<=4]"),
            (.sequence(.string(maxLength: 5), maxLength: 2), "string<=5[<=2]"),
            (.message(Point.self), "demo_msgs/Point"),
            (.array(.message(Point.self), length: 2), "demo_msgs/Point[2]"),
        ]
        for (type, text) in cases {
            #expect(type.definitionText == text)
        }
        #expect(ROS2FieldType.message(Point.self) == .message(Point.self))
        #expect(ROS2FieldType.sequence(.int32, maxLength: 4) != .sequence(.int32, maxLength: nil))
    }

    @Test("only primitives are numbers")
    func numbers() {
        #expect(ROS2FieldType.bool.isNumber)
        #expect(ROS2FieldType.uint64.isNumber)
        #expect(!ROS2FieldType.string(maxLength: nil).isNumber)
        #expect(!ROS2FieldType.array(.float64, length: 3).isNumber)
        #expect(!ROS2FieldType.message(Point.self).isNumber)
    }

    @Test("a value converts to a number where it is one")
    func valueNumber() {
        #expect(ROS2FieldValue.bool(false).number == 0)
        #expect(ROS2FieldValue.int(-3).number == -3)
        #expect(ROS2FieldValue.uint(UInt64.max).number == Double(UInt64.max))
        #expect(ROS2FieldValue.float(0.5).number == 0.5)
        #expect(ROS2FieldValue.string("1").number == nil)
        #expect(ROS2FieldValue.message(Point()).number == nil)
        #expect(ROS2FieldValue.array(ROS2ArrayValue([1.0])).number == nil)
    }

    @Test("an array value reads its elements in place")
    func arrayValue() {
        let floats = ROS2ArrayValue([Float(1.5), -2])
        #expect(floats.count == 2)
        #expect(floats.map(\.number) == [1.5, -2])
        let signed = ROS2ArrayValue([Int8(-1)])
        guard case .int(-1) = signed[0] else {
            Issue.record("Int8 is signed")
            return
        }
        let unsigned = ROS2ArrayValue([UInt16(65535)])
        guard case .uint(65535) = unsigned[0] else {
            Issue.record("UInt16 is unsigned")
            return
        }
        let points = ROS2ArrayValue([Point(x: 3)])
        guard case .message(let point) = points[0] else {
            Issue.record("a message element")
            return
        }
        #expect(point.value(ofField: "x")?.number == 3)
        #expect(ROS2ArrayValue([String]()).isEmpty)
    }

    @Test("a field is present from since and before until")
    func presence() {
        #expect(!Point.fields[1].isPresent(in: .humble))
        #expect(Point.fields[1].isPresent(in: .jazzy))
        #expect(Point.fields[1].isPresent(in: .rolling))
        let bounded = ROS2Field(name: "f", type: .bool, since: .kilted, until: .lyrical)
        #expect(ROS2Distro.allCases.filter(bounded.isPresent(in:)) == [.kilted])
    }

    @Test("a hand-written type has no constants and writes its definition")
    func handWritten() {
        #expect(Point.constants.isEmpty)
        #expect(Point.messageDefinition(for: .humble) == "float32 x\n")
        #expect(Point.messageDefinition(for: .jazzy) == "float32 x\nstring<=8 label \"p\"\n")
        #expect(Point().value(ofField: "label").flatMap { if case .string(let s) = $0 { s } else { nil } } == "p")
    }
}
