import SwiftROS2CDR
import SwiftROS2Dynamic
import XCTest

/// Types from the text in a recording, as rosbag2 and as `messageDefinition` write it.
final class RecordedDefinitionTests: XCTestCase {
    private let line = String(repeating: "=", count: 80)

    private func fields(_ type: DynamicMessageType) -> [String] {
        type.fields.flatMap { field in
            let nested = message(in: field.type).map { [$0.name] + fields($0) } ?? []
            return ["\(field.type.definitionText) \(field.name)"] + nested
        }
    }

    private func message(in type: DynamicFieldType) -> DynamicMessageType? {
        switch type {
        case .message(let message): return message
        case .array(let element, _), .sequence(let element, _): return message(in: element)
        default: return nil
        }
    }

    /// Every message that rclpy wrote is read by the definition that rosbag2 records for its topic:
    /// for an event or a feedback message that is the text of the whole service or action.
    func testReadsMessagesByWhatRosbag2Records() throws {
        var names: Set<String> = []
        for described in DescribedType.all {
            guard let definition = described.definition else { continue }
            for sample in described.messages {
                let type = try DynamicMessageType(named: sample.type, messageDefinition: definition)
                XCTAssertEqual(type.name, sample.type)
                XCTAssertEqual(fields(type), fields(try described.messageType(sample.type)), sample.type)
                let message = try DynamicMessage(type: type, data: sample.data)
                if let values = sample.values { assertEqual(message, values, sample.type) }
                names.insert(sample.type)
            }
        }
        // 11 messages, 2 services with 3 each and an action with 10.
        XCTAssertEqual(names.count, 27)
    }

    /// What `messageDefinition` writes gives the type back, with the names of all its parts.
    func testReadsWhatMessageDefinitionWrites() throws {
        for described in DescribedType.all where !described.type.hasSuffix("WStrings") {
            for name in Set(described.messages.map(\.type)) {
                let type = try described.messageType(name)
                let again = try DynamicMessageType(named: name, messageDefinition: type.messageDefinition)
                XCTAssertEqual(again.name, name)
                XCTAssertEqual(fields(again), fields(type), name)
                XCTAssertEqual(again.constants, type.constants, name)
                XCTAssertEqual(again.constantGroups, type.constantGroups, name)
                XCTAssertEqual(again.messageDefinition, type.messageDefinition, name)
            }
        }
    }

    /// Other forms that files may have: no empty line before a separator, Windows line ends, the
    /// kind in a header, a second definition of a type, and none of `Time`.
    func testOtherWriters() throws {
        let text = """
            std_msgs/Header header
            Item[] items
            \(line)
            MSG: std_msgs/msg/Header
            builtin_interfaces/Time stamp
            string frame_id
            \(line)
            MSG: a_msgs/Item
            float64 x
            \(line)
            MSG: a_msgs/Item
            string another
            """
        for text in [text, text.replacingOccurrences(of: "\n", with: "\r\n")] {
            let type = try DynamicMessageType(named: "a_msgs/msg/List", messageDefinition: text)
            XCTAssertEqual(
                fields(type),
                [
                    "std_msgs/Header header", "std_msgs/msg/Header", "builtin_interfaces/Time stamp",
                    "builtin_interfaces/msg/Time", "int32 sec", "uint32 nanosec", "string frame_id",
                    "a_msgs/Item[] items", "a_msgs/msg/Item", "float64 x",
                ])
        }
    }

    func testTextThatDoesNotDefineTheType() throws {
        func assertError(_ name: String, _ text: String, _ expected: DynamicTypeError, line: UInt = #line) {
            XCTAssertThrowsError(try DynamicMessageType(named: name, messageDefinition: text), line: line) {
                XCTAssertEqual($0 as? DynamicTypeError, expected, line: line)
            }
        }
        assertError(
            "a_msgs/msg/A", "b_msgs/B b\n", .missingType("b_msgs/msg/B", referrer: "a_msgs/msg/A"))
        // An IDL file, by itself and as a dependency.
        let idl = "\(line)\nIDL: b_msgs/msg/B\nmodule b_msgs { };\n"
        assertError("b_msgs/msg/B", idl, .missingType("b_msgs/msg/B", referrer: nil))
        assertError("a_msgs/msg/A", "b_msgs/B b\n\n" + idl, .missingType("b_msgs/msg/B", referrer: "a_msgs/msg/A"))
        // The status topic of an action, for which newer versions of rosbag2 record the action's text.
        assertError(
            "action_msgs/msg/GoalStatusArray", "\(line)\nACTION: a_msgs/action/Go\n---\n---\n",
            .missingType("action_msgs/msg/GoalStatusArray", referrer: nil))
        assertError(
            "a_msgs/msg/A", "int32 a\nfloat64[ b\n",
            .invalidDefinition(
                type: "a_msgs/msg/A", reason: "line 2: malformed array/sequence token 'float64[' — missing ']'"))
        assertError("a_msgs/msg/A", "a_msgs/A a\n", .recursiveType("a_msgs/msg/A"))
        XCTAssertTrue(try DynamicMessageType(named: "std_msgs/msg/Empty", messageDefinition: "").fields.isEmpty)
    }

    /// Cut anywhere, a text gives a type or an error.
    func testATextThatEndsEarly() throws {
        for described in DescribedType.all {
            guard let definition = described.definition, definition.utf8.count < 3000 else { continue }
            let name = described.messages.last?.type ?? described.type
            for count in stride(from: 0, to: definition.count, by: 7) {
                _ = try? DynamicMessageType(named: name, messageDefinition: String(definition.prefix(count)))
            }
        }
    }
}
