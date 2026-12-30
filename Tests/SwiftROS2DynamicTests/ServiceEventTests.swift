import ActionMsgs
import BuiltinInterfaces
import RclInterfaces
import ServiceMsgs
import SwiftROS2CDR
import SwiftROS2Dynamic
import SwiftROS2Messages
import XCTest

/// The events of a service. `DescribedTypeTests` reads and writes those that rclpy serialized.
final class ServiceEventTests: XCTestCase {
    private let setBool = [
        "std_srvs/srv/SetBool": "bool data # e.g. for hardware\n---\nbool success\nstring message\n"
    ]

    func testTheEventOfAServiceFromItsText() throws {
        let service = try DynamicServiceType(named: "std_srvs/srv/SetBool", definitions: setBool)
        let event = service.event
        XCTAssertEqual(event.name, "std_srvs/srv/SetBool_Event")
        XCTAssertEqual(
            event.fields.map { "\($0.type.definitionText) \($0.name)" },
            [
                "service_msgs/ServiceEventInfo info", "std_srvs/SetBool_Request[<=1] request",
                "std_srvs/SetBool_Response[<=1] response",
            ])
        // By its own name too.
        XCTAssertEqual(try DynamicMessageType(named: "std_srvs/srv/SetBool_Event", definitions: setBool), event)
        XCTAssertThrowsError(try DynamicMessageType(named: "std_srvs/srv/Trigger_Event", definitions: setBool)) {
            XCTAssertEqual(
                $0 as? DynamicTypeError,
                .missingType("std_srvs/srv/Trigger_Request", referrer: "std_srvs/srv/Trigger"))
        }
    }

    /// `ServiceEventInfo` needs no definition, nor does the `Time` in it. A service that has a `Time`
    /// of its own does, also for its event.
    func testAnEventNeedsWhatItsServiceNeeds() throws {
        let definitions = ["a_msgs/srv/Wait": "builtin_interfaces/Time until\n---\n"]
        for name in ["a_msgs/srv/Wait_Request", "a_msgs/srv/Wait_Event"] {
            XCTAssertThrowsError(try DynamicMessageType(named: name, definitions: definitions)) {
                XCTAssertEqual(
                    $0 as? DynamicTypeError,
                    .missingType("builtin_interfaces/msg/Time", referrer: "a_msgs/srv/Wait_Request"))
            }
        }
    }

    /// The bytes of an event with every number and every alignment.
    func testTheBytesOfAnEvent() throws {
        let service = try DynamicServiceType(named: "std_srvs/srv/SetBool", definitions: setBool)
        let info = ServiceEventInfo(
            eventType: ServiceEventInfo.REQUEST_SENT, stamp: Time(sec: 1, nanosec: 2),
            clientGid: Array(1...16), sequenceNumber: 3)
        let header: [UInt8] = [
            0, 1, 0, 0,  // little-endian CDR
            0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0,  // the event type with its padding, the stamp
            1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 0, 0, 0, 0,  // the client, padding
            3, 0, 0, 0, 0, 0, 0, 0,  // the sequence number
        ]
        XCTAssertEqual(
            try service.encodeEvent(info, request: service.request.encode(["data": true])),
            Data(header + [1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(
            try service.encodeEvent(info, response: service.response.encode(["success": true, "message": "ok"])),
            Data(header + [0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, 0x6F, 0x6B, 0]))
        XCTAssertEqual(try service.encodeEvent(info), Data(header + [0, 0, 0, 0, 0, 0, 0, 0]))
    }

    /// A request that was serialized by itself, put into an event, is what rclpy writes there: the
    /// parts of an event stand at another alignment than a message of their own.
    func testWritesTheEventsRclpyWrites() throws {
        var count = 0
        for described in DescribedType.all where described.type.contains("/srv/") {
            let response = try described.response()
            let service = try DynamicServiceType(response.typeDescription, sources: response.typeSources)
            for sample in described.messages where sample.type.hasSuffix("_Event") {
                guard case .object(let info)? = sample.values?["info"] else { continue }
                func part(_ name: String, _ type: DynamicMessageType) throws -> Data? {
                    guard case .array(let elements)? = sample.values?[name], case .object(let values)? = elements.first
                    else { return nil }
                    return try type.encode(values.mapValues(\.content))
                }
                let infoType = try DynamicMessageType(describing: ServiceEventInfo.self)
                let infoBytes = try infoType.encode(info.mapValues(\.content))
                let data = try service.encodeEvent(
                    ServiceEventInfo(from: CDRDecoder(data: infoBytes)), request: part("request", service.request),
                    response: part("response", service.response))
                XCTAssertEqual(data, Data(sample.data.prefix(data.count)), sample.type)
                XCTAssertLessThan(sample.data.count - data.count, 4, sample.type)
                count += 1
            }
        }
        XCTAssertEqual(count, 16)
    }

    /// Arrays of every kind, a string that is not UTF-8 and a NaN pass bit by bit.
    func testTheValuesAreTakenOverBitByBit() throws {
        let definitions = [
            "a_msgs/srv/Load": """
            uint8 first
            string name
            float32 number
            uint8[3] fixed
            float64[] values
            int16[<=4] small
            Item[] items
            ---
            """,
            "a_msgs/msg/Item": "bool on\nstring[] names\nuint64 id\n",
        ]
        let service = try DynamicServiceType(named: "a_msgs/srv/Load", definitions: definitions)
        var request = try service.request.encode([
            "first": 7, "name": "ab", "number": 1, "fixed": [1, 2, 3], "values": [1.5, -2, 3], "small": [-1, 2, -3],
            "items": [["on": true, "names": ["x", "", "yz"], "id": 9], ["id": 10]],
        ])
        // "ab" stands after the header, `first`, its padding and the length.
        XCTAssertEqual(request[12], UInt8(ascii: "a"))
        request[12] = 0xFF
        // `number`, after "ab", its null and one byte of padding: a NaN with a payload.
        request.replaceSubrange(16..<20, with: [0x01, 0x02, 0xA0, 0x7F])
        let event = try DynamicMessage(type: service.event, data: service.encodeEvent(.init(), request: request))
        XCTAssertEqual(event.trailingByteCount, 0)
        guard case .array(let elements)? = event.value(ofField: "request"), case .message(let copy)? = elements.first
        else { return XCTFail("no request") }
        XCTAssertEqual(copy.value(ofField: "first")?.number, 7)
        XCTAssertEqual(copy.value(ofField: "number")?.number?.isNaN, true)
        XCTAssertEqual(numbers(copy.value(ofField: "fixed")), [1, 2, 3])
        XCTAssertEqual(numbers(copy.value(ofField: "values")), [1.5, -2, 3])
        XCTAssertEqual(numbers(copy.value(ofField: "small")), [-1, 2, -3])
        guard case .array(let items)? = copy.value(ofField: "items"), case .message(let last)? = items.last else {
            return XCTFail("no items")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(last.value(ofField: "id")?.number, 10)
        let bytes = [UInt8](try service.encodeEvent(.init(), request: request))
        XCTAssertTrue(bytes.contains(0xFF))
        XCTAssertNotNil(bytes.indices.dropLast(3).first { Array(bytes[$0..<$0 + 4]) == [0x01, 0x02, 0xA0, 0x7F] })
    }

    func testBytesOfAnotherTypeAreRefused() throws {
        let service = try DynamicServiceType(named: "std_srvs/srv/SetBool", definitions: setBool)
        let response = try service.response.encode(["message": "a text"])
        for count in 0..<response.count {
            XCTAssertThrowsError(try service.encodeEvent(.init(), response: response.prefix(count)), "\(count)")
        }
        XCTAssertNoThrow(try service.encodeEvent(.init(), response: response))
    }

    func testTheEventOfAGeneratedService() throws {
        let service = try DynamicServiceType(describing: CancelGoalSrv.self)
        XCTAssertEqual(service.name, "action_msgs/srv/CancelGoal")
        XCTAssertEqual(service.request.fields.map(\.name), ["goal_info"])
        XCTAssertEqual(service.response.constants.map(\.name).first, "ERROR_NONE")
        let encoder = CDREncoder()
        encoder.writeEncapsulationHeader()
        try CancelGoalRequest(goalInfo: GoalInfo(stamp: Time(sec: 5, nanosec: 6))).encode(to: encoder)
        let event = try DynamicMessage(
            type: service.event, data: service.encodeEvent(.init(sequenceNumber: 4), request: encoder.getData()))
        guard case .message(let info)? = event.value(ofField: "info") else { return XCTFail("no info") }
        XCTAssertEqual(info.value(ofField: "sequence_number")?.number, 4)
        XCTAssertEqual(info.type.constants.map(\.name).last, "RESPONSE_RECEIVED")
    }

    func testTheDefinitionOfAnEvent() throws {
        let separator = String(repeating: "=", count: 80)
        let service = try DynamicServiceType(named: "std_srvs/srv/SetBool", definitions: setBool)
        XCTAssertEqual(
            service.event.messageDefinition,
            """
            service_msgs/ServiceEventInfo info
            std_srvs/SetBool_Request[<=1] request
            std_srvs/SetBool_Response[<=1] response
            \(separator)
            MSG: service_msgs/ServiceEventInfo
            uint8 REQUEST_SENT=0
            uint8 REQUEST_RECEIVED=1
            uint8 RESPONSE_SENT=2
            uint8 RESPONSE_RECEIVED=3
            uint8 event_type
            builtin_interfaces/Time stamp
            uint8[16] client_gid
            int64 sequence_number
            \(separator)
            MSG: builtin_interfaces/Time
            int32 sec
            uint32 nanosec
            \(separator)
            MSG: std_srvs/SetBool_Request
            bool data
            \(separator)
            MSG: std_srvs/SetBool_Response
            bool success
            string message

            """)
    }

    /// The names of the values survive: constants stay in their runs, under their comments.
    func testTheDefinitionKeepsTheCommentsAboveConstants() throws {
        let text = """
            # For common use
            uint16 UNKNOWN = 0

            uint16 NORMAL = 1
            uint16 OPERATING = 2
            uint16 state
            # For behavior
            string NAME = "a b"
            string<=4 behavior
            """
        let type = try DynamicMessageType(named: "a_msgs/msg/A", definitions: ["a_msgs/msg/A": text])
        let again = try DynamicMessageType(
            named: "a_msgs/msg/A", definitions: ["a_msgs/msg/A": type.messageDefinition])
        XCTAssertEqual(again, type)
        XCTAssertEqual(again.constantGroups.map(\.comment), ["For common use", "", "For behavior"])
    }

    /// A generated type and the dynamic one made from it write the same definition.
    func testTheDefinitionOfAGeneratedType() throws {
        for type in RclInterfacesMessageTypes.all + ActionMsgsMessageTypes.all {
            let dynamic = try DynamicMessageType(describing: type).messageDefinition
            // `char` is `uint8` in a dynamic type, which has no defaults in its definition.
            guard !type.messageDefinition(for: .jazzy).contains(" false") else { continue }
            XCTAssertEqual(dynamic, type.messageDefinition(for: .jazzy), type.rosTypeName)
        }
    }

    private func numbers(_ value: DynamicValue?) -> [Double] {
        guard case .array(let elements)? = value else { return [] }
        return elements.compactMap(\.number)
    }
}
