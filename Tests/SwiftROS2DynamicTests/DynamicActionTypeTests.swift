import ActionMsgs
import BuiltinInterfaces
import SwiftROS2Dynamic
import SwiftROS2Messages
import TypeDescriptionInterfaces
import UniqueIdentifierMsgs
import XCTest

/// Action types and what rosidl makes from them. `DescribedTypeTests` reads and writes the messages
/// that rclpy serialized.
final class DynamicActionTypeTests: XCTestCase {
    private let wait = [
        "a_msgs/action/Wait": """
        # How to wait.
        uint8 STILL = 1
        uint8 MOVING = 2
        uint8 mode
        builtin_interfaces/Duration time
        ---
        builtin_interfaces/Duration total
        ---
        builtin_interfaces/Duration left
        """,
        "builtin_interfaces/msg/Duration": "int32 sec\nuint32 nanosec\n",
    ]

    private func lines(_ type: DynamicMessageType) -> [String] {
        type.fields.map { "\($0.type.definitionText) \($0.name)" }
    }

    func testAnActionFromItsText() throws {
        let action = try DynamicActionType(named: "a_msgs/action/Wait", definitions: wait)
        XCTAssertEqual(
            [action.goal, action.result, action.feedback].map(\.name),
            ["a_msgs/action/Wait_Goal", "a_msgs/action/Wait_Result", "a_msgs/action/Wait_Feedback"])
        XCTAssertEqual(lines(action.goal), ["uint8 mode", "builtin_interfaces/Duration time"])
        XCTAssertEqual(action.goal.constants.map(\.name), ["STILL", "MOVING"])
        XCTAssertEqual(action.goal.constantGroups.map(\.comment), ["How to wait."])
        XCTAssertEqual(lines(action.result), ["builtin_interfaces/Duration total"])
        XCTAssertEqual(lines(action.feedback), ["builtin_interfaces/Duration left"])

        XCTAssertEqual(action.sendGoal.name, "a_msgs/action/Wait_SendGoal")
        XCTAssertEqual(
            lines(action.sendGoal.request), ["unique_identifier_msgs/UUID goal_id", "a_msgs/Wait_Goal goal"])
        XCTAssertEqual(lines(action.sendGoal.response), ["bool accepted", "builtin_interfaces/Time stamp"])
        XCTAssertEqual(action.getResult.name, "a_msgs/action/Wait_GetResult")
        XCTAssertEqual(lines(action.getResult.request), ["unique_identifier_msgs/UUID goal_id"])
        XCTAssertEqual(lines(action.getResult.response), ["int8 status", "a_msgs/Wait_Result result"])
        XCTAssertEqual(
            lines(action.feedbackMessage), ["unique_identifier_msgs/UUID goal_id", "a_msgs/Wait_Feedback feedback"])
    }

    /// A topic or a channel names one of the types: each is found by the name that rosidl gives it.
    func testEveryTypeByItsName() throws {
        let action = try DynamicActionType(named: "a_msgs/action/Wait", definitions: wait)
        let services = [action.sendGoal, action.getResult]
        let types =
            [action.goal, action.result, action.feedback, action.feedbackMessage]
            + services.flatMap { [$0.request, $0.response, $0.event] }
        XCTAssertEqual(Set(types.map(\.name)).count, 10)
        for type in types { XCTAssertEqual(try DynamicMessageType(named: type.name, definitions: wait), type) }
        for service in services {
            XCTAssertEqual(try DynamicServiceType(named: service.name, definitions: wait), service)
        }
        XCTAssertEqual(action.sendGoal.event.name, "a_msgs/action/Wait_SendGoal_Event")
        XCTAssertEqual(action.feedbackMessage.name, "a_msgs/action/Wait_FeedbackMessage")
    }

    func testNamesThatAreNotThere() {
        func assertError(_ expected: DynamicTypeError, line: UInt = #line, _ make: () throws -> Any) {
            XCTAssertThrowsError(try make(), line: line) {
                XCTAssertEqual($0 as? DynamicTypeError, expected, line: line)
            }
        }
        assertError(.missingType("a_msgs/action/Turn_Goal", referrer: "a_msgs/action/Turn")) {
            try DynamicMessageType(named: "a_msgs/action/Turn_FeedbackMessage", definitions: wait)
        }
        assertError(.notAService("a_msgs/action/Wait")) {
            try DynamicMessageType(named: "a_msgs/action/Wait_Request", definitions: wait)
        }
        assertError(.notAService("a_msgs/action/Wait")) {
            try DynamicServiceType(named: "a_msgs/action/Wait", definitions: wait)
        }
        for name in ["a_msgs/msg/Wait", "a_msgs/srv/Wait", "Wait"] {
            assertError(.invalidDefinition(type: name, reason: "not an action")) {
                try DynamicActionType(named: name, definitions: wait)
            }
        }
        assertError(
            .invalidDefinition(
                type: "a_msgs/action/Wait",
                reason: "line 1: expected exactly two '---' separators in action 'Wait' (found 1)")
        ) {
            try DynamicActionType(named: "a_msgs/action/Wait", definitions: ["a_msgs/action/Wait": "---\n"])
        }
    }

    /// What a node says of an action, of one of its services and of its feedback topic.
    func testADescribedActionAndItsText() throws {
        for name in ["Fibonacci", "NestedMessage"] {
            let response = try DescribedType.named("test_msgs/action/\(name)").response()
            let described = try DynamicActionType(response.typeDescription, sources: response.typeSources)
            XCTAssertEqual(described.name, "test_msgs/action/\(name)")
            let all = response.typeDescription.referencedTypeDescriptions
            for service in [described.sendGoal, described.getResult] {
                // rosidl's own description of the derived types says the same as the ones made here.
                let type = try XCTUnwrap(all.first { $0.typeName == service.name })
                let description = TypeDescriptionInterfaces.TypeDescription(
                    typeDescription: type, referencedTypeDescriptions: all)
                XCTAssertEqual(try DynamicServiceType(description, sources: response.typeSources), service)
            }
            for made in [described.feedbackMessage, described.sendGoal.event, described.getResult.event] {
                let type = try XCTUnwrap(all.first { $0.typeName == made.name })
                let description = TypeDescriptionInterfaces.TypeDescription(
                    typeDescription: type, referencedTypeDescriptions: all)
                let direct = try DynamicMessageType(description, sources: response.typeSources)
                XCTAssertEqual(lines(direct), lines(made))
                XCTAssertEqual(try direct.encode(), try made.encode())
            }
        }
        let message = try DescribedType.named("test_msgs/msg/Nested").response()
        XCTAssertThrowsError(try DynamicActionType(message.typeDescription)) {
            XCTAssertEqual(
                $0 as? DynamicTypeError, .invalidDefinition(type: "test_msgs/msg/Nested", reason: "not an action"))
        }
    }

    /// A description comes from the network: its parts may have any names.
    func testADescriptionWithOtherNames() throws {
        // The three parts are one type, which has the name of a type that is made from them.
        let part = FieldType(typeId: FieldType.FIELD_TYPE_NESTED_TYPE, nestedTypeName: "a_SendGoal_Event")
        let action = try DynamicActionType(
            TypeDescriptionInterfaces.TypeDescription(
                typeDescription: IndividualTypeDescription(
                    typeName: "a", fields: ["goal", "result", "feedback"].map { Field(name: $0, type: part) }),
                referencedTypeDescriptions: [
                    IndividualTypeDescription(
                        typeName: "a_SendGoal_Event",
                        fields: [Field(name: "x", type: FieldType(typeId: FieldType.FIELD_TYPE_BOOLEAN))])
                ]))
        XCTAssertEqual(lines(action.goal), ["bool x"])
        XCTAssertEqual(action.sendGoal.event.fields.map(\.name), ["info", "request", "response"])
        let request = try action.sendGoal.request.encode(["goal": ["x": true]])
        let event = try DynamicMessage(
            type: action.sendGoal.event, data: action.sendGoal.encodeEvent(.init(), request: request))
        XCTAssertEqual(event.trailingByteCount, 0)
    }

    func testAGeneratedAction() throws {
        let action = try DynamicActionType(describing: PauseAction.self)
        XCTAssertEqual(action.name, "a_msgs/action/Pause")
        XCTAssertEqual(action.goal.name, "unique_identifier_msgs/msg/UUID")
        XCTAssertEqual(action.result.name, "action_msgs/msg/GoalStatus")
        XCTAssertEqual(action.feedback.name, "builtin_interfaces/msg/Time")
        XCTAssertEqual(action.feedbackMessage.name, "a_msgs/action/Pause_FeedbackMessage")
    }

    func testTheDefinitionOfAFeedbackMessage() throws {
        let separator = String(repeating: "=", count: 80)
        let action = try DynamicActionType(named: "a_msgs/action/Wait", definitions: wait)
        XCTAssertEqual(
            action.feedbackMessage.messageDefinition,
            """
            unique_identifier_msgs/UUID goal_id
            a_msgs/Wait_Feedback feedback
            \(separator)
            MSG: unique_identifier_msgs/UUID
            uint8[16] uuid
            \(separator)
            MSG: a_msgs/Wait_Feedback
            builtin_interfaces/Duration left
            \(separator)
            MSG: builtin_interfaces/Duration
            int32 sec
            uint32 nanosec

            """)
    }
}

/// As swift-ros2-gen writes an action, with messages of other packages as its three parts.
private enum PauseAction: ROS2Action {
    typealias Goal = UniqueIdentifierUUID
    typealias Result = GoalStatus
    typealias Feedback = Time

    static let typeInfo = ROS2ActionTypeInfo(
        actionName: "a_msgs/action/Pause", goalTypeHash: nil, resultTypeHash: nil, feedbackTypeHash: nil,
        sendGoalRequestTypeHash: nil, sendGoalResponseTypeHash: nil, getResultRequestTypeHash: nil,
        getResultResponseTypeHash: nil, feedbackMessageTypeHash: nil, sendGoalServiceTypeHash: nil,
        getResultServiceTypeHash: nil)
}
