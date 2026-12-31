// DynamicMessageType.swift
// A ROS 2 message type as a value: its fields with their types, and its constants.

/// A message type that is known only while the program runs.
///
/// The types that swift-ros2-gen writes are Swift types. This one is a value, made from what a
/// running node says of its types (``init(_:sources:)``), from the text of `.msg` files
/// (``init(named:definitions:)``), from the definition in a recording
/// (``init(named:messageDefinition:)``) or from a generated type (``init(describing:distro:)``). A
/// ``DynamicMessage`` reads a serialized message along it, and ``encode(_:)`` writes one.
///
/// A type made from a robot's answer is not trusted: one that contains itself, refers to a type
/// that is not there or is larger than ``DynamicTypeLimits`` allows cannot be made.
public struct DynamicMessageType: Sendable, Equatable {
    /// The ROS type name, such as `sensor_msgs/msg/LaserScan` or `std_srvs/srv/SetBool_Request`.
    public let name: String

    /// The fields in definition order. Empty for a message without fields, which is one unused
    /// byte on the wire.
    public let fields: [DynamicField]

    /// The constants in definition order. Empty where only the fields are known: a description
    /// without its source text has none.
    public let constants: [DynamicConstant]

    /// The runs of constants that stand together in the definition's text, with the comment
    /// above each. Empty for a type that was not made from text.
    public let constantGroups: [DynamicConstantGroup]

    /// The fewest bytes a message of this type takes, without padding. At least 1.
    let minimumSize: Int

    /// The number of fields with those of every nested message counted in, an array's elements once.
    let expandedFieldCount: Int

    /// The number of message types nested in one another, 1 for a type of plain fields.
    let depth: Int

    /// The position in ``fields`` of the field named `name`, or nil.
    public func fieldIndex(named name: String) -> Int? {
        fields.firstIndex { $0.name == name }
    }
}

/// One field of a ``DynamicMessageType``.
public struct DynamicField: Sendable, Equatable {
    /// The ROS name (`angle_min`).
    public let name: String

    /// The type.
    public let type: DynamicFieldType

    /// The default value's text (`1`, `true`, `[0, 0, 1]`, a string without its quotes), or nil
    /// for none. ``DynamicMessageType/encode(_:)`` writes it where no value is given.
    public let defaultValue: String?
}

/// The type of a ``DynamicField``. A `char` of a `.msg` file is a `uint8`, as rosidl has it.
public indirect enum DynamicFieldType: Sendable, Equatable {
    case bool
    case byte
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
    /// Another message.
    case message(DynamicMessageType)
    /// A fixed-size array, `T[N]`.
    case array(DynamicFieldType, length: Int)
    /// A sequence, `T[]`, or `T[<=N]` with `maxLength` N.
    case sequence(DynamicFieldType, maxLength: Int?)

    /// Whether a value of this type is a single number (or a `bool`, as 0 or 1).
    public var isNumber: Bool { scalarSize != nil }

    /// The type as a message definition writes it: `float64`, `string<=8`, `float64[9]`,
    /// `int32[<=4]`, `std_msgs/Header`.
    public var definitionText: String {
        switch self {
        case .bool: return "bool"
        case .byte: return "byte"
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
        case .message(let type):
            let parts = type.name.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 3 ? "\(parts[0])/\(parts[2])" : type.name
        case .array(let element, let length): return "\(element.definitionText)[\(length)]"
        case .sequence(let element, let maxLength):
            return "\(element.definitionText)[\(maxLength.map { "<=\($0)" } ?? "")]"
        }
    }

    /// The bytes of a number, which are also its alignment; nil for anything else.
    var scalarSize: Int? {
        switch self {
        case .bool, .byte, .int8, .uint8: return 1
        case .int16, .uint16: return 2
        case .int32, .uint32, .float32: return 4
        case .int64, .uint64, .float64: return 8
        case .string, .message, .array, .sequence: return nil
        }
    }

    /// The fewest bytes a value takes, without padding.
    var minimumSize: Int {
        switch self {
        case .string, .sequence: return 4
        case .message(let type): return type.minimumSize
        case .array(let element, let length): return element.minimumSize * length
        default: return scalarSize ?? 1
        }
    }

    /// The message type a value is or holds, or nil.
    var messageType: DynamicMessageType? {
        switch self {
        case .message(let type): return type
        case .array(let element, _), .sequence(let element, _): return element.messageType
        default: return nil
        }
    }
}

/// One constant of a ``DynamicMessageType``.
public struct DynamicConstant: Sendable, Equatable {
    /// The ROS name (`POWER_SUPPLY_STATUS_CHARGING`).
    public let name: String

    /// The type: a number, a `bool` or a string.
    public let type: DynamicFieldType

    /// The value as the definition writes it (`1`, `0x01`, `"text"`).
    public let value: String

    /// The value as a number, to compare with ``DynamicValue/number``; nil for a string.
    public var number: Double? {
        switch DefaultText.content(value, type: type) {
        case .bool(let value): return value ? 1 : 0
        case .int(let value): return Double(value)
        case .uint(let value): return Double(value)
        case .float(let value): return value
        default: return nil
        }
    }
}

/// Constants that stand on consecutive lines of a definition.
///
/// A definition does not say which field a constant is for. A comment above a run of constants
/// often does (`# For state`), so it is kept for whoever shows the names.
public struct DynamicConstantGroup: Sendable, Equatable {
    /// The comment on the lines right above the constants, without `#`; empty for none.
    public let comment: String

    /// The positions of the constants in ``DynamicMessageType/constants``.
    public let constants: Range<Int>
}

/// A service type that is known only while the program runs: its request and its response, and the
/// ``event`` made from them.
public struct DynamicServiceType: Sendable, Equatable {
    /// The ROS type name, such as `std_srvs/srv/SetBool`.
    public let name: String

    /// The type of a request.
    public let request: DynamicMessageType

    /// The type of a response.
    public let response: DynamicMessageType
}

/// What a ``DynamicMessageType`` may be at most.
///
/// Its description comes from the network. The limits are far above any real type and keep a
/// hostile one from taking the memory or the time of whoever reads it.
public enum DynamicTypeLimits {
    /// Message types nested in one another.
    public static let depth = 32

    /// Fields with those of every nested message counted in, an array's elements once.
    public static let expandedFields = 65_536

    /// The fewest bytes of a message: the sum of its fixed-size fields and arrays.
    public static let minimumSize = 64 * 1024 * 1024
}

/// Why a ``DynamicMessageType`` cannot be made.
public enum DynamicTypeError: Error, Equatable, Sendable {
    /// There is no description or definition of `type`, which `referrer` names; nil for the type
    /// asked for itself.
    case missingType(String, referrer: String?)
    /// `type` contains itself.
    case recursiveType(String)
    /// `type` is larger than ``DynamicTypeLimits`` allows.
    case tooLarge(String)
    /// A field of a type this module does not read: a `wstring`, or a type id that is not known.
    case unsupportedField(type: String, field: String)
    /// The text of `type` cannot be read as a definition, where `reason` names the line, or
    /// `type` is not an action.
    case invalidDefinition(type: String, reason: String)
    /// `type` is not a service: it has no request and response.
    case notAService(String)
}
