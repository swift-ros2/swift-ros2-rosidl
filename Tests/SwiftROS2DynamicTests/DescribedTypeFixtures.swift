import Foundation
import SwiftROS2CDR
import SwiftROS2Dynamic
import TypeDescriptionInterfaces
import XCTest

/// What a node of a running ROS 2 said of its types, and messages that rclpy serialized.
/// `Scripts/dynamic-fixtures.py` writes the file.
struct DescribedType: Decodable {
    struct Message: Decodable {
        let type: String
        /// The values as rclpy had them; nil for a message with nothing set.
        let values: [String: JSONValue]?
        let data: Data
    }

    let type: String
    /// The serialized response of `~/get_type_description`.
    let answer: Data
    /// What rosbag2 records as the definition, or nil where it records none.
    let definition: String?
    let messages: [Message]

    static let all: [DescribedType] = {
        do {
            let url = try XCTUnwrap(
                Bundle.module.url(
                    forResource: "described-types", withExtension: "json", subdirectory: "Resources"))
            return try JSONDecoder().decode([DescribedType].self, from: Data(contentsOf: url))
        } catch {
            fatalError("described-types.json: \(error)")
        }
    }()

    static func named(_ type: String) throws -> DescribedType {
        try XCTUnwrap(all.first { $0.type == type })
    }

    func response() throws -> GetTypeDescriptionResponse {
        try GetTypeDescriptionResponse(from: CDRDecoder(data: answer))
    }

    /// The described type of the message `name`: the type itself, or a part of a service or an action.
    func messageType(_ name: String) throws -> DynamicMessageType {
        let types = try messageTypes()
        return try XCTUnwrap(types.first { $0.name == name || $0.name == type }, name)
    }

    /// The services: the type itself, or the two of an action.
    func services() throws -> [DynamicServiceType] {
        let response = try response()
        if type.contains("/action/") {
            let action = try DynamicActionType(response.typeDescription, sources: response.typeSources)
            return [action.sendGoal, action.getResult]
        }
        guard type.contains("/srv/") else { return [] }
        return [try DynamicServiceType(response.typeDescription, sources: response.typeSources)]
    }

    private func messageTypes() throws -> [DynamicMessageType] {
        let parts = try services().flatMap { [$0.request, $0.response, $0.event] }
        let response = try response()
        if type.contains("/action/") {
            let action = try DynamicActionType(response.typeDescription, sources: response.typeSources)
            return parts + [action.goal, action.result, action.feedback, action.feedbackMessage]
        }
        guard parts.isEmpty else { return parts }
        return [try DynamicMessageType(response.typeDescription, sources: response.typeSources)]
    }
}

/// A JSON value with its integers kept whole.
enum JSONValue: Decodable, Equatable {
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(UInt64.self) {
            self = .uint(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    /// The value as something to write.
    var content: DynamicContent {
        switch self {
        case .bool(let value): return .bool(value)
        case .int(let value): return .int(value)
        case .uint(let value): return .uint(value)
        case .double(let value): return .float(value)
        case .string(let value): return .string(value)
        case .array(let values): return .elements(values.map(\.content))
        case .object(let values): return .fields(values.mapValues(\.content))
        }
    }
}

/// Fails unless `value` is what rclpy had, down to every element.
func assertEqual(
    _ value: DynamicValue?, _ expected: JSONValue, _ path: String, file: StaticString = #filePath, line: UInt = #line
) {
    switch (value, expected) {
    case (.bool(let value), .bool(let expected)): XCTAssertEqual(value, expected, path, file: file, line: line)
    case (.int(let value), .int(let expected)): XCTAssertEqual(value, expected, path, file: file, line: line)
    case (.uint(let value), .int(let expected)):
        XCTAssertEqual(value, UInt64(exactly: expected), path, file: file, line: line)
    case (.uint(let value), .uint(let expected)): XCTAssertEqual(value, expected, path, file: file, line: line)
    case (.float(let value), .double(let expected)): XCTAssertEqual(value, expected, path, file: file, line: line)
    case (.float(let value), .int(let expected)):
        XCTAssertEqual(value, Double(expected), path, file: file, line: line)
    case (.string(let value), .string(let expected)): XCTAssertEqual(value, expected, path, file: file, line: line)
    case (.array(let values), .array(let expected)):
        XCTAssertEqual(values.count, expected.count, path, file: file, line: line)
        for (index, (value, expected)) in zip(values, expected).enumerated() {
            assertEqual(value, expected, "\(path)[\(index)]", file: file, line: line)
        }
    case (.message(let message), .object(let expected)):
        assertEqual(message, expected, path, file: file, line: line)
    default:
        XCTFail("\(path): \(value.map { "\($0)" } ?? "nil") is not \(expected)", file: file, line: line)
    }
}

func assertEqual(
    _ message: DynamicMessage, _ expected: [String: JSONValue], _ path: String, file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertEqual(Set(message.type.fields.map(\.name)), Set(expected.keys), path, file: file, line: line)
    for (name, expected) in expected {
        assertEqual(message.value(ofField: name), expected, "\(path).\(name)", file: file, line: line)
    }
}
