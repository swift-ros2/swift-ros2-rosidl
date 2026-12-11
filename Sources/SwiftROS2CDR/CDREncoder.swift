// CDREncoder.swift
// Pure Swift XCDR v1 little-endian encoder for ROS 2 messages

import Foundation

/// XCDR v1 little-endian encoder for ROS 2 CDR serialization
///
/// CDR alignment is calculated relative to the data stream start (after the 4-byte encapsulation header).
/// Fixed-size arrays serialize WITHOUT length prefix. Variable-length sequences serialize WITH a uint32 length prefix.
public final class CDREncoder {
    private var buffer: Data

    private static let encapsulationHeaderSize = 4

    /// When true, serialize the pre-Jazzy schema (omits fields added after Humble,
    /// e.g. `sensor_msgs/Range.variance`). Defaults to false = Jazzy-compatible.
    /// Fixed at construction so a partially-written buffer cannot change variants mid-encode.
    public let isLegacySchema: Bool

    /// The raw value of the ROS 2 distribution whose message schemas this encoder writes
    /// (`"lyrical"`), or nil for an encoder made with ``init(estimatedSize:isLegacySchema:)``.
    ///
    /// This module cannot name `ROS2Distro`: `SwiftROS2Messages` creates an encoder for a
    /// distribution with `CDREncoder(distro:)` and reads it back as `schemaDistro`, which
    /// generated types compare against to write a field only on the distributions that have it.
    public let schemaDistroName: String?

    /// The release-order position of the distribution named ``schemaDistroName``, set together
    /// with it by `SwiftROS2Messages`, so `schemaDistro` needs no string parsing per guard.
    package let schemaDistroReleaseIndex: Int?

    /// Creates an encoder for the Humble schema (`isLegacySchema`) or the Jazzy schema.
    public init(estimatedSize: Int = 256, isLegacySchema: Bool = false) {
        buffer = Data(capacity: estimatedSize)
        self.isLegacySchema = isLegacySchema
        self.schemaDistroName = nil
        self.schemaDistroReleaseIndex = nil
    }

    /// Creates an encoder for the schemas of one distribution. Only `SwiftROS2Messages` calls
    /// it, from a `ROS2Distro`, so the name, its release index and the legacy flag always agree;
    /// everyone else uses `CDREncoder(distro:)`.
    package init(estimatedSize: Int = 256, schemaDistroName: String, releaseIndex: Int, isLegacySchema: Bool) {
        buffer = Data(capacity: estimatedSize)
        self.isLegacySchema = isLegacySchema
        self.schemaDistroName = schemaDistroName
        self.schemaDistroReleaseIndex = releaseIndex
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    // MARK: - Encapsulation Header

    /// Write XCDR v1 encapsulation header: [0x00, 0x01, 0x00, 0x00] (little-endian plain CDR)
    public func writeEncapsulationHeader() {
        buffer.append(contentsOf: [0x00, 0x01, 0x00, 0x00] as [UInt8])
    }

    // MARK: - Primitive Types

    public func writeUInt8(_ value: UInt8) {
        buffer.append(value)
    }

    public func writeInt8(_ value: Int8) {
        buffer.append(UInt8(bitPattern: value))
    }

    public func writeBool(_ value: Bool) {
        writeUInt8(value ? 1 : 0)
    }

    public func writeUInt16(_ value: UInt16) {
        alignTo(2)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeInt16(_ value: Int16) {
        alignTo(2)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeUInt32(_ value: UInt32) {
        alignTo(4)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeInt32(_ value: Int32) {
        alignTo(4)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeUInt64(_ value: UInt64) {
        alignTo(8)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeInt64(_ value: Int64) {
        alignTo(8)
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeFloat32(_ value: Float) {
        alignTo(4)
        var v = value.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    public func writeFloat64(_ value: Double) {
        alignTo(8)
        var v = value.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    // MARK: - String

    /// Write a CDR string (uint32 length including null + chars + null byte)
    public func writeString(_ value: String) {
        let utf8 = Array(value.utf8)
        let length = UInt32(utf8.count + 1)
        writeUInt32(length)
        buffer.append(contentsOf: utf8)
        buffer.append(0)
    }

    // MARK: - Arrays (fixed-size, NO length prefix)

    // Each array writer writes the elements with no length prefix, as a fixed-size array
    // (`T[N]`) is written, or as the elements of a sequence after its `writeUInt32` length. It
    // aligns once, before the first element, and on a little-endian host appends the elements in
    // one pass: CDR here is little-endian, so the values are already the bytes. An empty array
    // writes nothing, not even alignment padding.

    /// Writes `bool` elements, one byte each (`1` or `0`).
    public func writeBoolArray(_ array: [Bool]) {
        writeScalars(array, element: writeBool)
    }

    /// Writes `int8` (or `char`) elements.
    public func writeInt8Array(_ array: [Int8]) {
        writeScalars(array, element: writeInt8)
    }

    /// Writes `uint8` (or `byte`) elements.
    public func writeUInt8Array(_ array: [UInt8]) {
        writeScalars(array, element: writeUInt8)
    }

    /// Writes `int16` elements.
    public func writeInt16Array(_ array: [Int16]) {
        writeScalars(array, element: writeInt16)
    }

    /// Writes `uint16` elements.
    public func writeUInt16Array(_ array: [UInt16]) {
        writeScalars(array, element: writeUInt16)
    }

    /// Writes `int32` elements.
    public func writeInt32Array(_ array: [Int32]) {
        writeScalars(array, element: writeInt32)
    }

    /// Writes `uint32` elements.
    public func writeUInt32Array(_ array: [UInt32]) {
        writeScalars(array, element: writeUInt32)
    }

    /// Writes `int64` elements.
    public func writeInt64Array(_ array: [Int64]) {
        writeScalars(array, element: writeInt64)
    }

    /// Writes `uint64` elements.
    public func writeUInt64Array(_ array: [UInt64]) {
        writeScalars(array, element: writeUInt64)
    }

    /// Writes `float64` elements.
    public func writeFloat64Array(_ array: [Double]) {
        writeScalars(array, element: writeFloat64)
    }

    /// Writes `float32` elements.
    public func writeFloat32Array(_ array: [Float]) {
        writeScalars(array, element: writeFloat32)
    }

    /// Writes `array`, whose elements are fixed-width numbers (or `Bool`, stored as `1` or `0`)
    /// whose CDR form is their little-endian bytes, aligned to their size. `element` writes
    /// one, for a big-endian host.
    @inline(__always)
    private func writeScalars<T>(_ array: [T], element: (T) -> Void) {
        guard !array.isEmpty else { return }
        #if _endian(little)
            let size = MemoryLayout<T>.size
            if size > 1 {
                alignTo(size)
            }
            array.withUnsafeBufferPointer { buffer.append($0) }
        #else
            for value in array {
                element(value)
            }
        #endif
    }

    // MARK: - Sequences (variable-length, WITH uint32 length prefix)

    public func writeFloat64Sequence(_ sequence: [Double]) {
        writeUInt32(UInt32(sequence.count))
        writeFloat64Array(sequence)
    }

    public func writeFloat32Sequence(_ sequence: [Float]) {
        writeUInt32(UInt32(sequence.count))
        writeFloat32Array(sequence)
    }

    public func writeInt32Sequence(_ sequence: [Int32]) {
        writeUInt32(UInt32(sequence.count))
        writeInt32Array(sequence)
    }

    public func writeUInt8Sequence(_ sequence: [UInt8]) {
        writeUInt32(UInt32(sequence.count))
        buffer.append(contentsOf: sequence)
    }

    public func writeUInt8Sequence(_ data: Data) {
        writeUInt32(UInt32(data.count))
        buffer.append(data)
    }

    // MARK: - Raw Bytes

    public func writeRawBytes(_ data: Data) {
        buffer.append(data)
    }

    public func writeRawBytes(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
    }

    public func writePadding(_ count: Int) {
        buffer.append(contentsOf: [UInt8](repeating: 0, count: count))
    }

    // MARK: - Alignment

    private func alignTo(_ alignment: Int) {
        let dataPosition = buffer.count - Self.encapsulationHeaderSize
        let offset = dataPosition % alignment
        if offset != 0 {
            let padding = alignment - offset
            buffer.append(contentsOf: [UInt8](repeating: 0, count: padding))
        }
    }

    // MARK: - Output

    public func getData() -> Data {
        buffer
    }

    public var count: Int {
        buffer.count
    }
}
