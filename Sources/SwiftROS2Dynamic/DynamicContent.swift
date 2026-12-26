// DynamicContent.swift
// Writes a message of a type that is known only at run time.

import Foundation
import SwiftROS2CDR

/// What to write into a field of a message: a number, a text, or the fields of a nested message
/// by name.
///
/// Literals make one, so a request reads like its definition:
///
/// ```swift
/// let bytes = try type.encode(["mode": 2, "pose": ["position": ["x": 1.5]]])
/// ```
public enum DynamicContent: Sendable, Equatable {
    /// A `bool`.
    case bool(Bool)
    /// An integer of any type, or a whole number for a `float32` or `float64`.
    case int(Int64)
    /// An integer past the largest `int64`.
    case uint(UInt64)
    /// A number for a `float32` or `float64`, or a whole one for an integer.
    case float(Double)
    /// A `string`.
    case string(String)
    /// Fields of a nested message by ROS name. A field left out has its default value.
    case fields([String: DynamicContent])
    /// The elements of an array or a sequence.
    case elements([DynamicContent])
}

extension DynamicContent: ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    /// A `bool`.
    public init(booleanLiteral value: Bool) { self = .bool(value) }

    /// An integer.
    public init(integerLiteral value: Int64) { self = .int(value) }

    /// A number.
    public init(floatLiteral value: Double) { self = .float(value) }

    /// A `string`.
    public init(stringLiteral value: String) { self = .string(value) }

    /// Elements.
    public init(arrayLiteral elements: DynamicContent...) { self = .elements(elements) }

    /// Fields by name. The last of two with one name counts.
    public init(dictionaryLiteral elements: (String, DynamicContent)...) {
        self = .fields(Dictionary(elements) { _, last in last })
    }
}

/// Why ``DynamicMessageType/encode(_:)`` cannot write a message. `field` is the path of the field,
/// `pose.position.x` or `points[2].x`.
public enum DynamicContentError: Error, Equatable, Sendable {
    /// The message has no such field.
    case unknownField(String)
    /// The content is of another kind than the field, whose type is `expected`.
    case wrongKind(field: String, expected: String)
    /// The number does not fit the field, whose type is `expected`.
    case outOfRange(field: String, expected: String)
    /// A fixed-size array of `expected` elements was given `actual`.
    case wrongCount(field: String, expected: Int, actual: Int)
    /// A bounded string or sequence of at most `maximum` was given `actual`.
    case tooLong(field: String, maximum: Int, actual: Int)
    /// The default value of the field cannot be read as its type.
    case invalidDefault(field: String, text: String)
}

extension DynamicMessageType {
    /// Writes a message with `fields`, by ROS name, as CDR with its encapsulation header.
    ///
    /// A field left out has the default value of its definition, or zero, an empty string or an
    /// empty sequence. Nothing is rounded or cut: a number that the field's type does not hold is
    /// an error.
    public func encode(_ fields: [String: DynamicContent] = [:]) throws -> Data {
        let encoder = CDREncoder(estimatedSize: minimumSize + DynamicReader.headerSize)
        encoder.writeEncapsulationHeader()
        try encode(fields, path: "", to: encoder)
        return encoder.getData()
    }

    fileprivate func encode(_ content: [String: DynamicContent], path: String, to encoder: CDREncoder) throws {
        let prefix = path.isEmpty ? "" : path + "."
        // Sorted, so that the same wrong content always gives the same error.
        if let unknown = content.keys.sorted().first(where: { fieldIndex(named: $0) == nil }) {
            throw DynamicContentError.unknownField(prefix + unknown)
        }
        if fields.isEmpty { encoder.writeUInt8(0) }
        for field in fields {
            let path = prefix + field.name
            var value = content[field.name]
            if value == nil, let text = field.defaultValue {
                value = DefaultText.content(text, type: field.type)
                if value == nil { throw DynamicContentError.invalidDefault(field: path, text: text) }
            }
            try field.type.encode(value, path: path, to: encoder)
        }
    }
}

extension DynamicFieldType {
    /// Writes `content`, or the zero value of the type for nil.
    fileprivate func encode(_ content: DynamicContent?, path: String, to encoder: CDREncoder) throws {
        let wrongKind = DynamicContentError.wrongKind(field: path, expected: definitionText)

        func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            let value: T?
            switch content {
            case nil: value = 0
            case .int(let number): value = T(exactly: number)
            case .uint(let number): value = T(exactly: number)
            case .float(let number): value = T(exactly: number)
            default: throw wrongKind
            }
            guard let value else { throw DynamicContentError.outOfRange(field: path, expected: definitionText) }
            return value
        }

        func float() throws -> Double {
            switch content {
            case nil: return 0
            case .int(let number): return Double(number)
            case .uint(let number): return Double(number)
            case .float(let number): return number
            default: throw wrongKind
            }
        }

        switch self {
        case .bool:
            switch content {
            case nil: encoder.writeBool(false)
            case .bool(let value): encoder.writeBool(value)
            default: throw wrongKind
            }
        case .byte, .uint8: encoder.writeUInt8(try integer(UInt8.self))
        case .int8: encoder.writeInt8(try integer(Int8.self))
        case .int16: encoder.writeInt16(try integer(Int16.self))
        case .uint16: encoder.writeUInt16(try integer(UInt16.self))
        case .int32: encoder.writeInt32(try integer(Int32.self))
        case .uint32: encoder.writeUInt32(try integer(UInt32.self))
        case .int64: encoder.writeInt64(try integer(Int64.self))
        case .uint64: encoder.writeUInt64(try integer(UInt64.self))
        case .float32:
            let value = try float()
            // A finite number past the largest `float32` would become infinity.
            guard !value.isFinite || Float(value).isFinite else {
                throw DynamicContentError.outOfRange(field: path, expected: definitionText)
            }
            encoder.writeFloat32(Float(value))
        case .float64: encoder.writeFloat64(try float())
        case .string(let maxLength):
            switch content {
            case nil: encoder.writeString("")
            case .string(let text):
                if let maxLength, text.utf8.count > maxLength {
                    throw DynamicContentError.tooLong(field: path, maximum: maxLength, actual: text.utf8.count)
                }
                encoder.writeString(text)
            default: throw wrongKind
            }
        case .message(let type):
            switch content {
            case nil: try type.encode([:], path: path, to: encoder)
            case .fields(let fields): try type.encode(fields, path: path, to: encoder)
            default: throw wrongKind
            }
        case .array(let element, let length):
            switch content {
            case nil: for _ in 0..<length { try element.encode(nil, path: path, to: encoder) }
            case .elements(let elements):
                guard elements.count == length else {
                    throw DynamicContentError.wrongCount(field: path, expected: length, actual: elements.count)
                }
                try element.encode(elements: elements, path: path, to: encoder)
            default: throw wrongKind
            }
        case .sequence(let element, let maxLength):
            switch content {
            case nil: encoder.writeUInt32(0)
            case .elements(let elements):
                if let maxLength, elements.count > maxLength {
                    throw DynamicContentError.tooLong(field: path, maximum: maxLength, actual: elements.count)
                }
                encoder.writeUInt32(UInt32(elements.count))
                try element.encode(elements: elements, path: path, to: encoder)
            default: throw wrongKind
            }
        }
    }

    private func encode(elements: [DynamicContent], path: String, to encoder: CDREncoder) throws {
        for (index, element) in elements.enumerated() {
            try encode(element, path: "\(path)[\(index)]", to: encoder)
        }
    }
}

/// Reads the text of a default value or a constant. It has two spellings: that of a `.msg` file
/// (`[1, 2]`, `true`, `0x10`) and that of a node's description, where rosidl wrote a Python value
/// (`(1, 2)`, `True`, `16`).
enum DefaultText {
    /// `text` as content for a field of `type`, or nil where it is none.
    static func content(_ text: String, type: DynamicFieldType) -> DynamicContent? {
        switch type {
        case .bool:
            switch text.lowercased() {
            case "true", "1": return .bool(true)
            case "false", "0": return .bool(false)
            default: return nil
            }
        case .string: return .string(text)
        case .float32, .float64: return Double(text).map(DynamicContent.float)
        case .message: return nil
        case .array(let element, _), .sequence(let element, _):
            guard let items = items(text) else { return nil }
            var elements: [DynamicContent] = []
            for item in items {
                var item = item
                if case .string = element { item = unquoted(item) ?? item }
                guard let content = content(item, type: element) else { return nil }
                elements.append(content)
            }
            return .elements(elements)
        default:
            return integer(text)
        }
    }

    /// A decimal number, or one with Python's prefix for another base (`0x1F`, `0b101`, `0o17`).
    private static func integer(_ text: String) -> DynamicContent? {
        let isNegative = text.hasPrefix("-")
        let digits = text.drop { $0 == "-" || $0 == "+" }
        guard text.count - digits.count <= 1 else { return nil }
        let radix = ["0x": 16, "0b": 2, "0o": 8][digits.prefix(2).lowercased()]
        let sign = isNegative ? "-" : ""
        let number = sign + (radix == nil ? digits : digits.dropFirst(2))
        return Int64(number, radix: radix ?? 10).map(DynamicContent.int)
            ?? UInt64(number, radix: radix ?? 10).map(DynamicContent.uint)
    }

    /// `text` without the quotes around it and the backslashes before quotes in it, or nil for a
    /// text without quotes around it.
    static func unquoted(_ text: String) -> String? {
        guard text.count >= 2, let quote = text.first, quote == "\"" || quote == "'", text.last == quote else {
            return nil
        }
        var result = ""
        var escaped = false
        for character in text.dropFirst().dropLast() {
            if escaped {
                if character != quote && character != "\\" { result.append("\\") }
                result.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return escaped ? result + "\\" : result
    }

    /// The items of `[a, b]` or `(a, b)`, or nil for another form. A comma in quotes does not part.
    private static func items(_ text: String) -> [String]? {
        guard text.count >= 2, let last = text.last, ["[": "]", "(": ")"][text.first] == last else { return nil }
        var items: [String] = []
        var item = ""
        var quote: Character?
        var escaped = false
        for character in text.dropFirst().dropLast() {
            if character == ",", quote == nil {
                items.append(item.trimmingCharacters(in: .whitespaces))
                item = ""
                continue
            }
            item.append(character)
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = quote != nil
            } else if character == quote {
                quote = nil
            } else if quote == nil, character == "\"" || character == "'" {
                quote = character
            }
        }
        item = item.trimmingCharacters(in: .whitespaces)
        // Python writes one element as `(1,)`.
        if !item.isEmpty { items.append(item) }
        return items
    }
}
