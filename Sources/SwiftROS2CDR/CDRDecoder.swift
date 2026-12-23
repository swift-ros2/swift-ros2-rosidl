// CDRDecoder.swift
// Pure Swift XCDR v1 little-endian decoder for ROS 2 messages

import Foundation

/// Errors that can occur during CDR deserialization
public enum CDRDecodingError: Error, LocalizedError {
    case invalidEncapsulationHeader
    case unexpectedEndOfData(expected: Int, remaining: Int)
    case invalidStringEncoding
    case sequenceTooLarge(elements: UInt32, max: Int)
    case byteSequenceTooLarge(bytes: UInt32, max: Int)
    case stringTooLarge(length: UInt32, max: Int)
    case missingStringNullTerminator
    case boundedStringTooLong(bytes: UInt32, max: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidEncapsulationHeader:
            return "Invalid XCDR v1 encapsulation header (expected [0x00, 0x01, 0x00, 0x00])"
        case .unexpectedEndOfData(let expected, let remaining):
            return "Unexpected end of CDR data: need \(expected) bytes but only \(remaining) remain"
        case .invalidStringEncoding:
            return "Invalid UTF-8 string encoding in CDR data"
        case .sequenceTooLarge(let elements, let max):
            return "CDR sequence declares \(elements) elements which exceeds maximum \(max)"
        case .byteSequenceTooLarge(let bytes, let max):
            return "CDR byte sequence declares \(bytes) bytes which exceeds maximum \(max)"
        case .stringTooLarge(let length, let max):
            return "CDR string declares length \(length) which exceeds maximum \(max)"
        case .missingStringNullTerminator:
            return "CDR string is missing its trailing null terminator"
        case .boundedStringTooLong(let bytes, let max):
            return "CDR string holds \(bytes) bytes which exceeds its bound of \(max)"
        }
    }
}

/// XCDR v1 little-endian decoder for ROS 2 CDR deserialization
///
/// Mirrors `CDREncoder` for the decode direction. Alignment rules are identical:
/// alignment is relative to the data stream start (after the 4-byte encapsulation header).
public final class CDRDecoder {
    private let data: Data
    private var offset: Int

    private static let encapsulationHeaderSize = 4

    /// Maximum number of elements allowed in a typed sequence (Float64/Float32/Int32/...).
    /// Wire-declared counts drive `reserveCapacity`; this cap prevents OOM DoS from a
    /// malicious length prefix. 64M elements = up to 512 MB for Float64, well above any
    /// realistic sensor payload.
    public static let maxSequenceElements: Int = 64 * 1024 * 1024

    /// Maximum byte length allowed for a `uint8[]` sequence (e.g. CompressedImage.data,
    /// PointCloud2.data). 256 MB accommodates large sensor buffers while bounding DoS.
    public static let maxByteSequenceLength: Int = 256 * 1024 * 1024

    /// Maximum length (including trailing null) that a CDR string may declare: the cap of a byte
    /// sequence, ``maxByteSequenceLength``. A string that declares more throws
    /// ``CDRDecodingError/stringTooLarge(length:max:)``.
    ///
    /// The cap refuses a length that no real message carries, and that is all it is for. It is
    /// not what bounds memory: a string is sliced out of the bytes that have arrived, after the
    /// check that they are all there, and nothing is reserved from its length prefix. So a
    /// smaller cap protects nothing and drops valid messages, as 64 KiB did. A `string` is not
    /// only an identifier or a `frame_id`: a robot's URDF on `/robot_description` is one
    /// `std_msgs/msg/String` of often hundreds of kilobytes, and JSON in a `String` can be
    /// larger. A bounded string (`string<=N`) is also held to its own bound, by
    /// ``readString(maxLength:)``.
    public static let maxStringLength: Int = maxByteSequenceLength

    /// When true, deserialize the pre-Jazzy schema (omits fields added after Humble,
    /// e.g. `sensor_msgs/Range.variance`). Defaults to false = Jazzy-compatible.
    /// Fixed at construction so decoding a partially-consumed buffer cannot change variants.
    public let isLegacySchema: Bool

    /// The raw value of the ROS 2 distribution whose message schemas this decoder reads
    /// (`"lyrical"`), or nil for a decoder made with ``init(data:isLegacySchema:)``.
    ///
    /// This module cannot name `ROS2Distro`: `SwiftROS2Messages` creates a decoder for a
    /// distribution with `CDRDecoder(data:distro:)` and reads it back as `schemaDistro`, which
    /// generated types compare against to read a field only on the distributions that have it.
    public let schemaDistroName: String?

    /// The release-order position of the distribution named ``schemaDistroName``, set together
    /// with it by `SwiftROS2Messages`, so `schemaDistro` needs no string parsing per guard.
    package let schemaDistroReleaseIndex: Int?

    /// Create a decoder from CDR data (validates encapsulation header)
    public init(data: Data, isLegacySchema: Bool = false) throws {
        try Self.validateEncapsulationHeader(data)
        self.isLegacySchema = isLegacySchema
        self.schemaDistroName = nil
        self.schemaDistroReleaseIndex = nil
        self.data = data
        self.offset = Self.encapsulationHeaderSize
    }

    /// Creates a decoder for the schemas of one distribution (validates the encapsulation
    /// header). Only `SwiftROS2Messages` calls it, from a `ROS2Distro`, so the name, its release
    /// index and the legacy flag always agree; everyone else uses `CDRDecoder(data:distro:)`.
    package init(data: Data, schemaDistroName: String, releaseIndex: Int, isLegacySchema: Bool) throws {
        try Self.validateEncapsulationHeader(data)
        self.isLegacySchema = isLegacySchema
        self.schemaDistroName = schemaDistroName
        self.schemaDistroReleaseIndex = releaseIndex
        self.data = data
        self.offset = Self.encapsulationHeaderSize
    }

    /// Throws unless `data` starts with the XCDR v1 little-endian header `[0x00, 0x01, 0x00, 0x00]`.
    private static func validateEncapsulationHeader(_ data: Data) throws {
        guard data.count >= 4 else {
            throw CDRDecodingError.invalidEncapsulationHeader
        }
        guard data[data.startIndex] == 0x00,
            data[data.startIndex + 1] == 0x01,
            data[data.startIndex + 2] == 0x00,
            data[data.startIndex + 3] == 0x00
        else {
            throw CDRDecodingError.invalidEncapsulationHeader
        }
    }

    /// Remaining bytes available
    public var remainingBytes: Int {
        data.count - offset
    }

    // MARK: - Primitive Types

    public func readUInt8() throws -> UInt8 {
        try ensureAvailable(1)
        let value = data[data.startIndex + offset]
        offset += 1
        return value
    }

    public func readInt8() throws -> Int8 {
        Int8(bitPattern: try readUInt8())
    }

    public func readBool() throws -> Bool {
        try readUInt8() != 0
    }

    public func readUInt16() throws -> UInt16 {
        try alignTo(2)
        try ensureAvailable(2)
        let value = data.withUnsafeBytes { ptr -> UInt16 in
            ptr.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
        }
        offset += 2
        return UInt16(littleEndian: value)
    }

    public func readInt16() throws -> Int16 {
        Int16(bitPattern: try readUInt16())
    }

    public func readUInt32() throws -> UInt32 {
        try alignTo(4)
        try ensureAvailable(4)
        let value = data.withUnsafeBytes { ptr -> UInt32 in
            ptr.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        }
        offset += 4
        return UInt32(littleEndian: value)
    }

    public func readInt32() throws -> Int32 {
        Int32(bitPattern: try readUInt32())
    }

    public func readUInt64() throws -> UInt64 {
        try alignTo(8)
        try ensureAvailable(8)
        let value = data.withUnsafeBytes { ptr -> UInt64 in
            ptr.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
        }
        offset += 8
        return UInt64(littleEndian: value)
    }

    public func readInt64() throws -> Int64 {
        Int64(bitPattern: try readUInt64())
    }

    public func readFloat32() throws -> Float {
        let bits = try readUInt32()
        return Float(bitPattern: bits)
    }

    public func readFloat64() throws -> Double {
        let bits = try readUInt64()
        return Double(bitPattern: bits)
    }

    // MARK: - String

    /// Read a CDR string (uint32 length including null + chars + null byte)
    public func readString() throws -> String {
        try readStringBody(length: try readUInt32())
    }

    /// Read a bounded string (`string<=N`). `maxLength` is the IDL bound `N` in UTF-8 bytes,
    /// without the trailing null, as rosidl counts it. A string that declares more bytes throws
    /// ``CDRDecodingError/boundedStringTooLong(bytes:max:)`` before its payload is read.
    public func readString(maxLength: Int) throws -> String {
        let length = try readUInt32()
        // `length` counts the trailing null, which the bound does not.
        if length > 0, Int(length) - 1 > maxLength {
            throw CDRDecodingError.boundedStringTooLong(bytes: length - 1, max: maxLength)
        }
        return try readStringBody(length: length)
    }

    private func readStringBody(length: UInt32) throws -> String {
        guard length > 0 else {
            // Non-standard but tolerated: length == 0 is treated as an empty
            // string. `CDREncoder.writeString` always emits length >= 1 with a
            // trailing null, so this branch only accepts malformed inputs; it
            // exists purely for backwards tolerance.
            return ""
        }
        guard length <= Self.maxStringLength else {
            throw CDRDecodingError.stringTooLarge(length: length, max: Self.maxStringLength)
        }
        let byteCount = Int(length)
        try ensureAvailable(byteCount)

        // `length` includes the trailing null terminator. Validate it is actually
        // present before slicing so malformed inputs fail fast instead of silently
        // dropping the final payload byte.
        let terminator = data[data.startIndex + offset + byteCount - 1]
        guard terminator == 0x00 else {
            throw CDRDecodingError.missingStringNullTerminator
        }

        let stringBytes = data[data.startIndex + offset..<data.startIndex + offset + byteCount - 1]
        offset += byteCount

        guard let string = String(data: stringBytes, encoding: .utf8) else {
            throw CDRDecodingError.invalidStringEncoding
        }
        return string
    }

    // MARK: - Arrays (fixed-size, NO length prefix)

    // Each array reader reads `count` elements with no length prefix, as a fixed-size array
    // (`T[N]`) is written, or as the elements of a sequence after ``readSequenceCount()``. It
    // aligns once, before the first element, and on a little-endian host copies the elements in
    // one pass: CDR here is little-endian, so the bytes are already the values. A `count` of 0
    // or less reads nothing and returns an empty array.

    /// Reads `count` `bool` elements. Any nonzero byte is `true`, as ``readBool()`` reads it.
    public func readBoolArray(count: Int) throws -> [Bool] {
        try readUInt8Array(count: count).map { $0 != 0 }
    }

    /// Reads `count` `int8` (or `char`) elements.
    public func readInt8Array(count: Int) throws -> [Int8] {
        try readScalars(count: count, element: readInt8)
    }

    /// Reads `count` `uint8` (or `byte`) elements into an array, copying them once.
    public func readUInt8Array(count: Int) throws -> [UInt8] {
        try readScalars(count: count, element: readUInt8)
    }

    /// Reads `count` `int16` elements.
    public func readInt16Array(count: Int) throws -> [Int16] {
        try readScalars(count: count, element: readInt16)
    }

    /// Reads `count` `uint16` elements.
    public func readUInt16Array(count: Int) throws -> [UInt16] {
        try readScalars(count: count, element: readUInt16)
    }

    /// Reads `count` `int32` elements.
    public func readInt32Array(count: Int) throws -> [Int32] {
        try readScalars(count: count, element: readInt32)
    }

    /// Reads `count` `uint32` elements.
    public func readUInt32Array(count: Int) throws -> [UInt32] {
        try readScalars(count: count, element: readUInt32)
    }

    /// Reads `count` `int64` elements.
    public func readInt64Array(count: Int) throws -> [Int64] {
        try readScalars(count: count, element: readInt64)
    }

    /// Reads `count` `uint64` elements.
    public func readUInt64Array(count: Int) throws -> [UInt64] {
        try readScalars(count: count, element: readUInt64)
    }

    /// Reads `count` `float64` elements.
    public func readFloat64Array(count: Int) throws -> [Double] {
        try readScalars(count: count, element: readFloat64)
    }

    /// Reads `count` `float32` elements.
    public func readFloat32Array(count: Int) throws -> [Float] {
        try readScalars(count: count, element: readFloat32)
    }

    /// Reads `count` elements of `T`, a fixed-width number whose CDR form is its little-endian
    /// bytes, aligned to its size. `element` reads one, for a big-endian host.
    @inline(__always)
    private func readScalars<T>(count: Int, element: () throws -> T) throws -> [T] {
        guard count > 0 else { return [] }
        #if _endian(little)
            let size = MemoryLayout<T>.size
            if size > 1 {
                try alignTo(size)
            }
            let (byteCount, overflow) = count.multipliedReportingOverflow(by: size)
            guard !overflow, byteCount <= remainingBytes else {
                throw CDRDecodingError.unexpectedEndOfData(
                    expected: overflow ? Int.max : byteCount, remaining: remainingBytes)
            }
            let start = offset
            let result = [T](unsafeUninitializedCapacity: count) { elements, initialized in
                data.withUnsafeBytes { bytes in
                    UnsafeMutableRawBufferPointer(elements).copyMemory(
                        from: UnsafeRawBufferPointer(rebasing: bytes[start..<start + byteCount]))
                }
                initialized = count
            }
            offset += byteCount
            return result
        #else
            var result = [T]()
            result.reserveCapacity(count)
            for _ in 0..<count {
                result.append(try element())
            }
            return result
        #endif
    }

    // MARK: - Sequences (variable-length, WITH uint32 length prefix)

    public func readFloat64Sequence() throws -> [Double] {
        try readFloat64Array(count: try readBoundedSequenceCount())
    }

    public func readFloat32Sequence() throws -> [Float] {
        try readFloat32Array(count: try readBoundedSequenceCount())
    }

    public func readInt32Sequence() throws -> [Int32] {
        try readInt32Array(count: try readBoundedSequenceCount())
    }

    public func readUInt8Sequence() throws -> Data {
        let count = try readByteSequenceCount()
        try ensureAvailable(count)
        let result = data[data.startIndex + offset..<data.startIndex + offset + count]
        offset += count
        return Data(result)
    }

    /// Read the uint32 length of a `uint8[]` (or `byte[]`) sequence and reject values beyond
    /// ``maxByteSequenceLength``, as ``readUInt8Sequence()`` does. Read the bytes with
    /// ``readUInt8Array(count:)``, which copies them once into an array.
    public func readByteSequenceCount() throws -> Int {
        let rawCount = try readUInt32()
        guard rawCount <= Self.maxByteSequenceLength else {
            throw CDRDecodingError.byteSequenceTooLarge(bytes: rawCount, max: Self.maxByteSequenceLength)
        }
        return Int(rawCount)
    }

    /// Read a uint32 sequence length and reject values beyond ``maxSequenceElements``.
    ///
    /// Use this when decoding a sequence of complex elements where you walk each element
    /// yourself (e.g., `[GoalInfo]`), so the same DoS guard applies as for the built-in
    /// typed-sequence helpers.
    public func readSequenceCount() throws -> Int {
        try readBoundedSequenceCount()
    }

    /// Read a uint32 sequence length and reject values beyond `maxSequenceElements`.
    /// Shared by all typed (non-byte) sequences so the cap applies uniformly.
    private func readBoundedSequenceCount() throws -> Int {
        let rawCount = try readUInt32()
        guard rawCount <= Self.maxSequenceElements else {
            throw CDRDecodingError.sequenceTooLarge(elements: rawCount, max: Self.maxSequenceElements)
        }
        return Int(rawCount)
    }

    // MARK: - Raw Bytes

    public func readRawBytes(count: Int) throws -> Data {
        try ensureAvailable(count)
        let result = data[data.startIndex + offset..<data.startIndex + offset + count]
        offset += count
        return Data(result)
    }

    public func skipBytes(_ count: Int) throws {
        try ensureAvailable(count)
        offset += count
    }

    // MARK: - Alignment

    private func alignTo(_ alignment: Int) throws {
        let relativePosition = offset - Self.encapsulationHeaderSize
        let remainder = relativePosition % alignment
        if remainder != 0 {
            let padding = alignment - remainder
            try ensureAvailable(padding)
            offset += padding
        }
    }

    // MARK: - Validation

    private func ensureAvailable(_ count: Int) throws {
        guard offset + count <= data.count else {
            throw CDRDecodingError.unexpectedEndOfData(
                expected: count,
                remaining: data.count - offset
            )
        }
    }
}
