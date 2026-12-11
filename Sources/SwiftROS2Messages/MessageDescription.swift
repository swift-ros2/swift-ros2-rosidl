// MessageDescription.swift
// What a generated message type says about its fields: their ROS names and types, their values
// in a message, and the message definition as rosbag2 and MCAP record it.

import Foundation

/// A message type whose fields swift-ros2-gen describes.
///
/// Every generated message, service request and response, and action part conforms. It lists
/// its fields in definition order (``fields``), with their ROS names (`angle_min`, not the Swift
/// property `angleMin`) and types, and reads a field of a message by its position
/// (``value(ofFieldAt:)``) without reflection. ``messageDefinition(for:)`` writes the type's
/// definition with its dependencies in the `ros2msg` form that rosbag2 and MCAP record.
public protocol ROS2DescribedMessage: Sendable {
    /// The ROS type name, such as `sensor_msgs/msg/LaserScan` or
    /// `example_interfaces/action/Fibonacci_Goal`.
    static var rosTypeName: String { get }

    /// The fields in the order of the message definition, of every distribution the type was
    /// generated for. ``ROS2Field/isPresent(in:)`` says which distributions have a field.
    static var fields: [ROS2Field] { get }

    /// The constants of the message definition, in its order. Empty by default.
    static var constants: [ROS2Constant] { get }

    /// The value of the field at `index` in ``fields``, or nil for an index out of range.
    func value(ofFieldAt index: Int) -> ROS2FieldValue?
}

extension ROS2DescribedMessage {
    /// No constants.
    public static var constants: [ROS2Constant] { [] }

    /// The position in ``fields`` of the field whose ROS name is `name`, or nil.
    public static func fieldIndex(named name: String) -> Int? {
        fields.firstIndex { $0.name == name }
    }

    /// The value of the field whose ROS name is `name` (`angle_min`), or nil for no such field.
    public func value(ofField name: String) -> ROS2FieldValue? {
        Self.fieldIndex(named: name).flatMap { value(ofFieldAt: $0) }
    }

    /// The message definition in the `ros2msg` form that rosbag2 and MCAP record as a channel's
    /// schema: the constants and the fields `distro` has, then each message type they reach, once,
    /// after a line of 80 `=` and a `MSG: <package>/<Type>` line.
    ///
    /// It is written from the generated description, so it has no comments, a field's type is
    /// always qualified with its package (`std_msgs/Header`), and a default value or constant is
    /// written as the generator read it.
    public static func messageDefinition(for distro: ROS2Distro) -> String {
        var text = ROS2MessageDefinition.body(of: self, distro: distro)
        var seen: Set<String> = [rosTypeName]
        var pending = Array(ROS2MessageDefinition.dependencies(of: self, distro: distro).reversed())
        while let next = pending.popLast() {
            guard seen.insert(next.rosTypeName).inserted else { continue }
            text += String(repeating: "=", count: 80) + "\n"
            text += "MSG: \(ROS2MessageDefinition.shortName(next.rosTypeName))\n"
            text += ROS2MessageDefinition.body(of: next, distro: distro)
            pending.append(contentsOf: ROS2MessageDefinition.dependencies(of: next, distro: distro).reversed())
        }
        return text
    }
}

/// One field of a generated message type.
public struct ROS2Field: Sendable, Equatable {
    /// The ROS name, as the message definition spells it (`angle_min`).
    public let name: String

    /// The ROS type.
    public let type: ROS2FieldType

    /// The default value as the message definition writes it (`1`, `[0, 0, 0]`, `"text"`), or nil
    /// for none.
    public let defaultValue: String?

    /// The first distribution that has the field, or nil when the oldest one does.
    public let since: ROS2Distro?

    /// The first distribution after `since` that no longer has the field, or nil when the
    /// newest one has it.
    public let until: ROS2Distro?

    /// Describes a field. swift-ros2-gen writes these; `since` and `until` bound the
    /// distributions that have the field, as its codec reads it.
    public init(
        name: String, type: ROS2FieldType, defaultValue: String? = nil, since: ROS2Distro? = nil,
        until: ROS2Distro? = nil
    ) {
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.since = since
        self.until = until
    }

    /// Whether `distro`'s definition of the type has this field. A message of another
    /// distribution still holds the property, with its default value.
    public func isPresent(in distro: ROS2Distro) -> Bool {
        if let since, distro < since { return false }
        if let until, distro >= until { return false }
        return true
    }
}

/// One constant of a generated message type.
public struct ROS2Constant: Sendable, Equatable {
    /// The ROS name (`POWER_SUPPLY_STATUS_CHARGING`).
    public let name: String

    /// The ROS type: a primitive or a bounded string.
    public let type: ROS2FieldType

    /// The value as the message definition writes it (`1`, `"text"`).
    public let value: String

    /// Describes a constant. swift-ros2-gen writes these.
    public init(name: String, type: ROS2FieldType, value: String) {
        self.name = name
        self.type = type
        self.value = value
    }
}

/// The ROS type of a field.
public indirect enum ROS2FieldType: Sendable, Equatable {
    case bool
    case byte
    case char
    case int8
    case uint8
    case int16
    case uint16
    case int32
    case uint32
    case int64
    case uint64
    case float32
    case float64
    /// `string`, or `string<=N` with `maxLength` N (UTF-8 bytes).
    case string(maxLength: Int?)
    /// `wstring`, or `wstring<=N`.
    case wstring(maxLength: Int?)
    /// Another message type.
    case message(any ROS2DescribedMessage.Type)
    /// A fixed-size array, `T[N]`.
    case array(ROS2FieldType, length: Int)
    /// A sequence, `T[]`, or `T[<=N]` with `maxLength` N.
    case sequence(ROS2FieldType, maxLength: Int?)

    /// Whether a value of this type is a single number (or a `bool`, as 0 or 1).
    public var isNumber: Bool {
        switch self {
        case .bool, .byte, .char, .int8, .uint8, .int16, .uint16, .int32, .uint32, .int64, .uint64, .float32,
            .float64:
            return true
        case .string, .wstring, .message, .array, .sequence:
            return false
        }
    }

    /// The type as a message definition writes it: `float64`, `string<=8`, `float64[9]`,
    /// `int32[<=4]`, `std_msgs/Header`.
    public var definitionText: String {
        switch self {
        case .bool: return "bool"
        case .byte: return "byte"
        case .char: return "char"
        case .int8: return "int8"
        case .uint8: return "uint8"
        case .int16: return "int16"
        case .uint16: return "uint16"
        case .int32: return "int32"
        case .uint32: return "uint32"
        case .int64: return "int64"
        case .uint64: return "uint64"
        case .float32: return "float32"
        case .float64: return "float64"
        case .string(let maxLength): return maxLength.map { "string<=\($0)" } ?? "string"
        case .wstring(let maxLength): return maxLength.map { "wstring<=\($0)" } ?? "wstring"
        case .message(let type): return ROS2MessageDefinition.shortName(type.rosTypeName)
        case .array(let element, let length): return "\(element.definitionText)[\(length)]"
        case .sequence(let element, let maxLength):
            return "\(element.definitionText)[\(maxLength.map { "<=\($0)" } ?? "")]"
        }
    }

    /// Two types are equal when they are spelled the same: message types by their ROS name.
    public static func == (lhs: ROS2FieldType, rhs: ROS2FieldType) -> Bool {
        lhs.definitionText == rhs.definitionText
    }
}

/// The value of a field in a message.
public enum ROS2FieldValue: Sendable {
    /// A `bool`.
    case bool(Bool)
    /// An `int8`, `char`, `int16`, `int32` or `int64`.
    case int(Int64)
    /// A `byte`, `uint8`, `uint16`, `uint32` or `uint64`.
    case uint(UInt64)
    /// A `float32` or `float64`.
    case float(Double)
    /// A `string` or `wstring`.
    case string(String)
    /// A message.
    case message(any ROS2DescribedMessage)
    /// A fixed-size array or a sequence.
    case array(ROS2ArrayValue)

    /// The value as a number: a `bool` as 0 or 1, an integer converted (a 64-bit one past 2^53
    /// rounded), nil for a string, a message or an array.
    public var number: Double? {
        switch self {
        case .bool(let value): return value ? 1 : 0
        case .int(let value): return Double(value)
        case .uint(let value): return Double(value)
        case .float(let value): return value
        case .string, .message, .array: return nil
        }
    }
}

/// The elements of an array or sequence field, read one at a time without copying the array.
public struct ROS2ArrayValue: RandomAccessCollection, Sendable {
    /// The number of elements.
    public let count: Int
    private let element: @Sendable (Int) -> ROS2FieldValue

    /// The elements of a `bool` array.
    public init(_ values: [Bool]) {
        count = values.count
        element = { .bool(values[$0]) }
    }

    /// The elements of an integer array.
    public init<T: BinaryInteger & Sendable>(_ values: [T]) {
        count = values.count
        element = { T.isSigned ? .int(Int64(values[$0])) : .uint(UInt64(values[$0])) }
    }

    /// The elements of a `float32` or `float64` array.
    public init<T: BinaryFloatingPoint & Sendable>(_ values: [T]) {
        count = values.count
        element = { .float(Double(values[$0])) }
    }

    /// The elements of a string array.
    public init(_ values: [String]) {
        count = values.count
        element = { .string(values[$0]) }
    }

    /// The elements of a message array.
    public init<M: ROS2DescribedMessage>(_ values: [M]) {
        count = values.count
        element = { .message(values[$0]) }
    }

    /// 0.
    public var startIndex: Int { 0 }

    /// ``count``.
    public var endIndex: Int { count }

    /// The element at `position`, which must be in `0..<count`.
    public subscript(position: Int) -> ROS2FieldValue {
        precondition(position >= 0 && position < count, "ROS2ArrayValue index \(position) out of range 0..<\(count)")
        return element(position)
    }
}

/// The pieces ``ROS2DescribedMessage/messageDefinition(for:)`` is written from.
enum ROS2MessageDefinition {
    /// `std_msgs/Header` for `std_msgs/msg/Header`: the form a definition names a type in.
    static func shortName(_ rosTypeName: String) -> String {
        let parts = rosTypeName.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return rosTypeName }
        return "\(parts[0])/\(parts[2])"
    }

    /// The constant and field lines of `type` for `distro`, each ending in a newline.
    static func body(of type: any ROS2DescribedMessage.Type, distro: ROS2Distro) -> String {
        var text = ""
        for constant in type.constants {
            text += "\(constant.type.definitionText) \(constant.name)=\(constant.value)\n"
        }
        for field in type.fields where field.isPresent(in: distro) {
            text += "\(field.type.definitionText) \(field.name)"
            if let defaultValue = field.defaultValue {
                text += " \(defaultValue)"
            }
            text += "\n"
        }
        return text
    }

    /// The message types that the fields `distro` has refer to, in field order.
    static func dependencies(of type: any ROS2DescribedMessage.Type, distro: ROS2Distro)
        -> [any ROS2DescribedMessage.Type]
    {
        func messageType(_ fieldType: ROS2FieldType) -> (any ROS2DescribedMessage.Type)? {
            switch fieldType {
            case .message(let type): return type
            case .array(let element, _), .sequence(let element, _): return messageType(element)
            default: return nil
            }
        }
        return type.fields.filter { $0.isPresent(in: distro) }.compactMap { messageType($0.type) }
    }
}
