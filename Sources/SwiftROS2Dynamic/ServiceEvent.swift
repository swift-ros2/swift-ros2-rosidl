// ServiceEvent.swift
// The events of a service: what rosidl adds to a .srv file for service introspection.

import Foundation
import ServiceMsgs
import SwiftROS2CDR
import SwiftROS2Messages

extension DynamicServiceType {
    /// Makes the service type that describes a generated service, as `distro` has it.
    public init<Service: ROS2ServiceType>(describing type: Service.Type, distro: ROS2Distro = .jazzy) throws
    where Service.Request: ROS2DescribedMessage, Service.Response: ROS2DescribedMessage {
        self.init(
            name: type.typeInfo.serviceName,
            request: try DynamicMessageType(describing: Service.Request.self, distro: distro),
            response: try DynamicMessageType(describing: Service.Response.self, distro: distro))
    }

    /// The type of the service's events, `std_srvs/srv/SetBool_Event`, which a node with service
    /// introspection publishes on `<service>/_service_event` and rosbag2 records.
    ///
    /// Its fields are `info`, a `service_msgs/msg/ServiceEventInfo`, and `request` and `response`,
    /// sequences that hold the message or nothing.
    public var event: DynamicMessageType {
        let types = [Self.eventInfo, request, response]
        return DynamicMessageType(
            name: name + ServiceEvent.suffix,
            fields: [
                DynamicField(name: "info", type: .message(Self.eventInfo), defaultValue: nil),
                DynamicField(name: "request", type: .sequence(.message(request), maxLength: 1), defaultValue: nil),
                DynamicField(name: "response", type: .sequence(.message(response), maxLength: 1), defaultValue: nil),
            ],
            constants: [], constantGroups: [],
            // The two counts are all that an event without a request and a response has after `info`.
            minimumSize: Self.eventInfo.minimumSize + 8,
            expandedFieldCount: types.reduce(types.count) { $0 + $1.expandedFieldCount },
            depth: 1 + (types.map(\.depth).max() ?? 0))
    }

    // A generated type without a field that this module does not read.
    // swift-format-ignore: NeverUseForceTry
    private static let eventInfo = try! DynamicMessageType(describing: ServiceEventInfo.self)

    /// Writes an event of the service (a message of the type ``event``) with its encapsulation
    /// header.
    ///
    /// `request` and `response` are serialized messages with their headers, as a client sends and
    /// receives them; nil leaves the field empty. An event has the request or the response, by
    /// `info.eventType`, or neither where only the metadata is introspected. Their values are
    /// taken over bit by bit, and bytes that do not fit the type throw a `CDRDecodingError`.
    ///
    /// ```swift
    /// let info = ServiceEventInfo(eventType: ServiceEventInfo.REQUEST_SENT, stamp: now, sequenceNumber: 1)
    /// let bytes = try service.encodeEvent(info, request: sent)
    /// ```
    public func encodeEvent(_ info: ServiceEventInfo, request: Data? = nil, response: Data? = nil) throws -> Data {
        let encoder = CDREncoder()
        encoder.writeEncapsulationHeader()
        try info.encode(to: encoder)
        for (type, data) in [(self.request, request), (self.response, response)] {
            encoder.writeUInt32(data == nil ? 0 : 1)
            if let data { try DynamicReader.copy(type, from: data, to: encoder) }
        }
        return encoder.getData()
    }
}

/// The names of an event's type.
enum ServiceEvent {
    /// What rosidl appends to a service's name for the type of its events.
    static let suffix = "_Event"

    /// The event of the service `name`, whose request and response are entries of their own.
    static func entry(of name: String) -> DynamicTypeTable.Entry {
        func field(_ field: String, _ type: DynamicTypeTable.FieldType) -> DynamicTypeTable.Field {
            DynamicTypeTable.Field(name: field, type: type, defaultValue: nil)
        }
        return DynamicTypeTable.Entry(fields: [
            field("info", .message(ServiceEventInfo.rosTypeName)),
            field("request", .sequence(.message(name + "_Request"), maxLength: 1)),
            field("response", .sequence(.message(name + "_Response"), maxLength: 1)),
        ])
    }
}
