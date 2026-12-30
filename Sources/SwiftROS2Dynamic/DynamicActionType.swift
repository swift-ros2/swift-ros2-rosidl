// DynamicActionType.swift
// An action type as a value, with the services and the message that rosidl makes from it.

import BuiltinInterfaces
import SwiftROS2Messages
import UniqueIdentifierMsgs

/// An action type that is known only while the program runs: its goal, its result and its feedback.
///
/// None of the three is a topic's or a service's type by itself. On the wire an action is two
/// services, ``sendGoal`` and ``getResult``, and a topic of ``feedbackMessage``, which add the
/// goal's id. (Every action's third service, `cancel_goal`, and its `status` topic have the
/// types `action_msgs/srv/CancelGoal` and `action_msgs/msg/GoalStatusArray`.) Service
/// introspection publishes the ``DynamicServiceType/event`` of each service.
public struct DynamicActionType: Sendable, Equatable {
    /// The ROS type name, such as `nav2_msgs/action/NavigateToPose`.
    public let name: String

    /// The type of a goal, `nav2_msgs/action/NavigateToPose_Goal`.
    public let goal: DynamicMessageType

    /// The type of a result.
    public let result: DynamicMessageType

    /// The type of a feedback, without the id of its goal.
    public let feedback: DynamicMessageType

    /// The service `<action>/_action/send_goal`: `goal_id` and `goal`, answered by `accepted` and
    /// `stamp`.
    public var sendGoal: DynamicServiceType {
        service(
            Self.sendGoalSuffix, request: [("goal_id", .message(Self.goalID)), ("goal", .message(goal))],
            response: [("accepted", .bool), ("stamp", .message(Self.time))])
    }

    /// The service `<action>/_action/get_result`: `goal_id`, answered by `status`, a value of
    /// `action_msgs/msg/GoalStatus`, and `result`.
    public var getResult: DynamicServiceType {
        service(
            Self.getResultSuffix, request: [("goal_id", .message(Self.goalID))],
            response: [("status", .int8), ("result", .message(result))])
    }

    /// The message of the topic `<action>/_action/feedback`: `goal_id` and `feedback`.
    public var feedbackMessage: DynamicMessageType {
        DynamicMessageType(
            derived: name + Self.feedbackMessageSuffix,
            fields: [("goal_id", .message(Self.goalID)), ("feedback", .message(feedback))])
    }

    // What rosidl appends to the action's name.
    static let sendGoalSuffix = "_SendGoal"
    static let getResultSuffix = "_GetResult"
    static let feedbackMessageSuffix = "_FeedbackMessage"

    private func service(
        _ suffix: String, request: [(String, DynamicFieldType)], response: [(String, DynamicFieldType)]
    ) -> DynamicServiceType {
        let service = name + suffix
        return DynamicServiceType(
            name: service, request: DynamicMessageType(derived: service + "_Request", fields: request),
            response: DynamicMessageType(derived: service + "_Response", fields: response))
    }

    // Generated types without a field that this module does not read.
    // swift-format-ignore: NeverUseForceTry
    private static let goalID = try! DynamicMessageType(describing: UniqueIdentifierUUID.self)
    // swift-format-ignore: NeverUseForceTry
    private static let time = try! DynamicMessageType(describing: Time.self)
}

extension DynamicTypeError {
    /// `type` has no goal, result and feedback. (Not a case of its own, which would break a
    /// `switch` over the cases of 1.5.)
    static func notAnAction(_ type: String) -> DynamicTypeError {
        .invalidDefinition(type: type, reason: "not an action")
    }
}

extension DynamicActionType {
    /// Makes the action type that describes a generated action, as `distro` has it.
    public init<Action: ROS2Action>(describing type: Action.Type, distro: ROS2Distro = .jazzy) throws
    where
        Action.Goal: ROS2DescribedMessage, Action.Result: ROS2DescribedMessage, Action.Feedback: ROS2DescribedMessage
    {
        self.init(
            name: type.typeInfo.actionName, goal: try DynamicMessageType(describing: Action.Goal.self, distro: distro),
            result: try DynamicMessageType(describing: Action.Result.self, distro: distro),
            feedback: try DynamicMessageType(describing: Action.Feedback.self, distro: distro))
    }
}
