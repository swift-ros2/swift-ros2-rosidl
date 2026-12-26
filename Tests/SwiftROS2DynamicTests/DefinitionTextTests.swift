import SwiftROS2Dynamic
import XCTest

final class DefinitionTextTests: XCTestCase {
    func testAServiceFromItsText() throws {
        let service = try DynamicServiceType(
            named: "a_msgs/srv/ChangeMode",
            definitions: [
                "a_msgs/srv/ChangeMode": """
                # What to change to.
                uint8 STOP = 1
                uint8 AUTONOMOUS = 2
                uint8 mode
                ---
                Status status
                """,
                "a_msgs/msg/Status": "bool success\nstring message\n",
            ])
        XCTAssertEqual(service.request.name, "a_msgs/srv/ChangeMode_Request")
        XCTAssertEqual(service.request.constants.map(\.name), ["STOP", "AUTONOMOUS"])
        XCTAssertEqual(service.response.fields.map(\.type.definitionText), ["a_msgs/Status"])
        XCTAssertTrue(service.response.constants.isEmpty)
        XCTAssertEqual(try service.request.encode(["mode": 2]), Data([0, 1, 0, 0, 2]))
        XCTAssertThrowsError(try DynamicServiceType(named: "a_msgs/msg/Status", definitions: [:])) {
            XCTAssertEqual($0 as? DynamicTypeError, .notAService("a_msgs/msg/Status"))
        }
    }

    /// The shape of Autoware's `MrmState`: two blocks, each under a comment that names its field.
    func testConstantsUnderComments() throws {
        let text = """
            builtin_interfaces/Time stamp

            # For common use
            uint16 UNKNOWN = 0

            # For state
            #  (what it does)
            uint16 NORMAL = 1
            uint16 OPERATING = 2
            # For behavior
            uint16 NONE = 1
            uint16 PULL_OVER = 3
            uint16 state  # not a heading
            uint16 LATE = 9
            uint16 behavior
            """
        for text in [text, text.replacingOccurrences(of: "\n", with: "\r\n")] {
            let type = try DynamicMessageType(
                named: "a_msgs/msg/State",
                definitions: ["a_msgs/msg/State": text, "builtin_interfaces/msg/Time": "int32 sec\nuint32 nanosec\n"])
            XCTAssertEqual(
                type.constantGroups.map(\.comment),
                ["For common use", "For state (what it does)", "For behavior", ""])
            XCTAssertEqual(type.constantGroups.map(\.constants), [0..<1, 1..<3, 3..<5, 5..<6])
            XCTAssertEqual(type.fields.map(\.name), ["stamp", "state", "behavior"])
        }
    }

    /// The defaults of test_msgs/msg/Strings, as its file has them.
    func testQuotesInADefault() throws {
        let type = try DynamicMessageType(
            named: "a_msgs/msg/A",
            definitions: [
                "a_msgs/msg/A": #"""
                string a "Hello world!"
                string b "Hello'world!"
                string c 'Hello"world!'
                string d 'Hello\'world!'
                string e "Hello\"world!"
                string[] f ["a, b", 'c', ""]
                """#
            ])
        XCTAssertEqual(
            type.fields.map(\.defaultValue),
            [
                "Hello world!", "Hello'world!", "Hello\"world!", "Hello'world!", "Hello\"world!",
                #"["a, b", 'c', ""]"#,
            ])
        let message = try DynamicMessage(type: type, data: type.encode())
        guard case .array(let items) = message.value(ofField: "f") else { return XCTFail("no array") }
        XCTAssertEqual(items.map { if case .string(let text) = $0 { text } else { "-" } }, ["a, b", "c", ""])
    }

    func testNumbersInOtherBases() throws {
        let type = try DynamicMessageType(
            named: "a_msgs/msg/A",
            definitions: [
                "a_msgs/msg/A": """
                uint8 HEX=0x1F
                uint8 BINARY=0b101
                int8 NEGATIVE=-0x10
                uint64 LARGE=18446744073709551615
                bool ON=true
                float32 HALF=0.5
                string TEXT="0x10"
                uint16 mask 0xFF00
                """
            ])
        XCTAssertEqual(type.constants.map(\.number), [31, 5, -16, 0x1p64, 1, 0.5, nil])
        XCTAssertEqual(try type.encode(), Data([0, 1, 0, 0, 0x00, 0xFF]))
    }

    func testOnlyTheTypesThatAreNeededAreRead() throws {
        let type = try DynamicMessageType(
            named: "a_msgs/msg/A", definitions: ["a_msgs/msg/A": "char a\n", "a_msgs/msg/Broken": "not a definition ["])
        XCTAssertEqual(type.fields.first?.type, .uint8)
    }
}
