// DynamicMessage.swift
// A serialized message read along a type that is known only at run time.

import Foundation
import SwiftROS2CDR

/// A serialized message and the type it is read along.
///
/// Making one walks the whole message once, so bytes that do not fit the type are refused there
/// and reading a field cannot fail. The message keeps its bytes: a field is read when it is asked
/// for, a long array element by element, and nothing is decoded that nobody looks at.
///
/// ```swift
/// let type = try DynamicMessageType(answer.typeDescription, sources: answer.typeSources)
/// let message = try DynamicMessage(type: type, data: payload)
/// message.value(ofField: "mode")?.number
/// ```
public struct DynamicMessage: Sendable {
    /// The type the bytes are read along.
    public let type: DynamicMessageType

    /// The bytes after the message, for one read from ``init(type:data:)``. A middleware pads a
    /// message to four bytes at most, so more of them mean that the type is not the sender's.
    public let trailingByteCount: Int

    /// The whole serialized message, encapsulation header included, also for a nested one.
    private let data: Data

    /// Where each field starts in ``data``, before its alignment.
    private let offsets: [Int]

    /// Reads `data`, a serialized message with its encapsulation header.
    ///
    /// Throws a `CDRDecodingError` for a header other than that of little-endian CDR, for bytes
    /// that end early, and for a length that the bytes left or the type's own bound cannot hold.
    public init(type: DynamicMessageType, data: Data) throws {
        // The header is checked where every other message's is.
        _ = try CDRDecoder(data: data)
        try self.init(type: type, data: data, offset: DynamicReader.headerSize)
    }

    /// Reads the message of `type` that starts at `offset` in `data`.
    init(type: DynamicMessageType, data: Data, offset: Int) throws {
        self.type = type
        self.data = data
        var offsets: [Int] = []
        offsets.reserveCapacity(type.fields.count)
        trailingByteCount = try data.withUnsafeBytes { bytes in
            var reader = DynamicReader(bytes: bytes, offset: offset)
            if type.fields.isEmpty { try reader.advance(1) }
            for field in type.fields {
                offsets.append(reader.offset)
                try reader.skip(field.type)
            }
            return bytes.count - reader.offset
        }
        self.offsets = offsets
    }

    /// The value of the field at `index` in the type's fields, or nil for an index out of range.
    public func value(ofFieldAt index: Int) -> DynamicValue? {
        guard offsets.indices.contains(index) else { return nil }
        // The bytes were walked when the message was made: this cannot throw.
        return try? DynamicReader.value(type.fields[index].type, in: data, at: offsets[index])
    }

    /// The value of the field named `name` (`angle_min`), or nil for no such field.
    public func value(ofField name: String) -> DynamicValue? {
        type.fieldIndex(named: name).flatMap { value(ofFieldAt: $0) }
    }
}

/// The value of a field in a ``DynamicMessage``.
public enum DynamicValue: Sendable {
    /// A `bool`.
    case bool(Bool)
    /// An `int8`, `int16`, `int32` or `int64`.
    case int(Int64)
    /// A `byte`, `uint8`, `uint16`, `uint32` or `uint64`.
    case uint(UInt64)
    /// A `float32` or `float64`.
    case float(Double)
    /// A `string`. Bytes that are not UTF-8 are replaced, so that the rest can be read.
    case string(String)
    /// A message.
    case message(DynamicMessage)
    /// A fixed-size array or a sequence.
    case array(DynamicArray)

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

/// The elements of an array or a sequence in a ``DynamicMessage``, each read when it is asked for.
public struct DynamicArray: RandomAccessCollection, Sendable {
    /// Where the elements are.
    private enum Layout {
        /// Numbers: the first one's offset and the bytes of each.
        case numbers(start: Int, size: Int)
        /// Strings or messages, whose sizes differ: every element's offset.
        case offsets([Int])
    }

    /// The type of an element.
    public let elementType: DynamicFieldType

    /// The number of elements.
    public let count: Int

    private let data: Data
    private let layout: Layout

    /// The `count` elements of `elementType` that start at `reader`'s offset in `data`.
    fileprivate init(
        _ elementType: DynamicFieldType, count: Int, data: Data, reader: inout DynamicReader
    ) throws {
        self.elementType = elementType
        self.count = count
        self.data = data
        if let size = elementType.scalarSize {
            if count > 0 { try reader.align(size) }
            layout = .numbers(start: reader.offset, size: size)
        } else {
            var offsets: [Int] = []
            offsets.reserveCapacity(count)
            for _ in 0..<count {
                offsets.append(reader.offset)
                try reader.skip(elementType)
            }
            layout = .offsets(offsets)
        }
    }

    /// 0.
    public var startIndex: Int { 0 }

    /// ``count``.
    public var endIndex: Int { count }

    /// The element at `position`, which must be in `0..<count`.
    public subscript(position: Int) -> DynamicValue {
        precondition(position >= 0 && position < count, "DynamicArray index \(position) out of range 0..<\(count)")
        let offset: Int
        switch layout {
        case .numbers(let start, let size): offset = start + position * size
        case .offsets(let offsets): offset = offsets[position]
        }
        // The bytes were walked when the message was made: this cannot throw.
        // swift-format-ignore: NeverUseForceTry
        return try! DynamicReader.value(elementType, in: data, at: offset)
    }
}

/// Walks serialized bytes along a type. Offsets count from the start of the data, header included.
struct DynamicReader {
    static let headerSize = 4

    let bytes: UnsafeRawBufferPointer
    private(set) var offset: Int

    init(bytes: UnsafeRawBufferPointer, offset: Int) {
        self.bytes = bytes
        self.offset = offset
    }

    private var remaining: Int { bytes.count - offset }

    /// Moves to the next multiple of `size`, which counts from the end of the header.
    mutating func align(_ size: Int) throws {
        let past = (offset - Self.headerSize) % size
        if past != 0 { try advance(size - past) }
    }

    mutating func advance(_ count: Int) throws {
        guard count <= remaining else {
            throw CDRDecodingError.unexpectedEndOfData(expected: count, remaining: remaining)
        }
        offset += count
    }

    /// Reads a number of `T`'s size and byte order.
    private mutating func load<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        try align(MemoryLayout<T>.size)
        let start = offset
        try advance(MemoryLayout<T>.size)
        return T(littleEndian: bytes.loadUnaligned(fromByteOffset: start, as: T.self))
    }

    /// The bytes of a string, without its trailing null.
    private mutating func string(maxLength: Int?) throws -> UnsafeRawBufferPointer {
        let length = Int(try load(UInt32.self))
        // Not what CDR says, but `CDRDecoder` takes it for an empty string too.
        guard length > 0 else { return UnsafeRawBufferPointer(rebasing: bytes[offset..<offset]) }
        if let maxLength, length - 1 > maxLength {
            throw CDRDecodingError.boundedStringTooLong(bytes: UInt32(length - 1), max: maxLength)
        }
        let start = offset
        try advance(length)
        guard bytes[offset - 1] == 0 else { throw CDRDecodingError.missingStringNullTerminator }
        return UnsafeRawBufferPointer(rebasing: bytes[start..<offset - 1])
    }

    /// The number of elements of a sequence. A count that the bytes left cannot hold is refused
    /// before anything is made for it.
    private mutating func sequenceCount(_ element: DynamicFieldType, maxLength: Int?) throws -> Int {
        let count = Int(try load(UInt32.self))
        if let maxLength, count > maxLength {
            throw CDRDecodingError.sequenceTooLarge(elements: UInt32(count), max: maxLength)
        }
        let needed = count * element.minimumSize
        guard needed <= remaining else {
            throw CDRDecodingError.unexpectedEndOfData(expected: needed, remaining: remaining)
        }
        return count
    }

    /// Moves past a value of `type`, checking it as reading it would.
    mutating func skip(_ type: DynamicFieldType) throws {
        switch type {
        case .string(let maxLength): _ = try string(maxLength: maxLength)
        case .message(let message):
            if message.fields.isEmpty { try advance(1) }
            for field in message.fields { try skip(field.type) }
        case .array(let element, let length): try skip(element, count: length)
        case .sequence(let element, let maxLength):
            try skip(element, count: try sequenceCount(element, maxLength: maxLength))
        default:
            let size = type.scalarSize ?? 1
            try align(size)
            try advance(size)
        }
    }

    private mutating func skip(_ element: DynamicFieldType, count: Int) throws {
        // An empty array takes nothing, not even its alignment.
        guard count > 0 else { return }
        if let size = element.scalarSize {
            try align(size)
            try advance(count * size)
        } else {
            for _ in 0..<count { try skip(element) }
        }
    }

    /// Writes the message of `type` in `data`, which has an encapsulation header, to `encoder`.
    /// Its bytes are checked as reading them would, and aligned for the place they go to.
    static func copy(_ type: DynamicMessageType, from data: Data, to encoder: CDREncoder) throws {
        _ = try CDRDecoder(data: data)
        try data.withUnsafeBytes { bytes in
            var reader = DynamicReader(bytes: bytes, offset: headerSize)
            try reader.copy(.message(type), to: encoder)
        }
    }

    private mutating func copy(_ type: DynamicFieldType, to encoder: CDREncoder) throws {
        switch type {
        case .string(let maxLength):
            let text = try string(maxLength: maxLength)
            encoder.writeUInt32(UInt32(text.count + 1))
            encoder.writeRawBytes(Data(text))
            encoder.writeUInt8(0)
        case .message(let message):
            if message.fields.isEmpty {
                try advance(1)
                encoder.writeUInt8(0)
            }
            for field in message.fields { try copy(field.type, to: encoder) }
        case .array(let element, let length): try copy(element, count: length, to: encoder)
        case .sequence(let element, let maxLength):
            let count = try sequenceCount(element, maxLength: maxLength)
            encoder.writeUInt32(UInt32(count))
            try copy(element, count: count, to: encoder)
        default:
            switch type.scalarSize {
            case 2: encoder.writeUInt16(try load(UInt16.self))
            case 4: encoder.writeUInt32(try load(UInt32.self))
            case 8: encoder.writeUInt64(try load(UInt64.self))
            default: encoder.writeUInt8(try load(UInt8.self))
            }
        }
    }

    private mutating func copy(_ element: DynamicFieldType, count: Int, to encoder: CDREncoder) throws {
        guard count > 0 else { return }
        try copy(element, to: encoder)
        if let size = element.scalarSize {
            // The first number aligned both sides: the others follow without a gap.
            let start = offset
            try advance((count - 1) * size)
            encoder.writeRawBytes(Data(bytes[start..<offset]))
        } else {
            for _ in 1..<count { try copy(element, to: encoder) }
        }
    }

    /// The value of `type` that starts at `offset` in `data`.
    static func value(_ type: DynamicFieldType, in data: Data, at offset: Int) throws -> DynamicValue {
        if case .message(let message) = type {
            return .message(try DynamicMessage(type: message, data: data, offset: offset))
        }
        return try data.withUnsafeBytes { bytes in
            var reader = DynamicReader(bytes: bytes, offset: offset)
            return try reader.value(type, in: data)
        }
    }

    private mutating func value(_ type: DynamicFieldType, in data: Data) throws -> DynamicValue {
        switch type {
        case .bool: return .bool(try load(UInt8.self) != 0)
        case .byte, .uint8: return .uint(UInt64(try load(UInt8.self)))
        case .int8: return .int(Int64(try load(Int8.self)))
        case .int16: return .int(Int64(try load(Int16.self)))
        case .uint16: return .uint(UInt64(try load(UInt16.self)))
        case .int32: return .int(Int64(try load(Int32.self)))
        case .uint32: return .uint(UInt64(try load(UInt32.self)))
        case .int64: return .int(try load(Int64.self))
        case .uint64: return .uint(try load(UInt64.self))
        case .float32: return .float(Double(Float(bitPattern: try load(UInt32.self))))
        case .float64: return .float(Double(bitPattern: try load(UInt64.self)))
        case .string(let maxLength):
            return .string(String(decoding: try string(maxLength: maxLength), as: UTF8.self))
        case .message(let message):
            return .message(try DynamicMessage(type: message, data: data, offset: offset))
        case .array(let element, let length):
            return .array(try DynamicArray(element, count: length, data: data, reader: &self))
        case .sequence(let element, let maxLength):
            let count = try sequenceCount(element, maxLength: maxLength)
            return .array(try DynamicArray(element, count: count, data: data, reader: &self))
        }
    }
}
