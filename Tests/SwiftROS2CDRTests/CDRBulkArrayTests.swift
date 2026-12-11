// CDRBulkArrayTests.swift
// The array readers and writers copy fixed-width elements in one pass. These tests pin them to
// the element-by-element form they replace: the same bytes, the same alignment, the same errors.

import XCTest

@testable import SwiftROS2CDR

final class CDRBulkArrayTests: XCTestCase {

    /// One scalar type: its bulk writer and reader and the per-element ones they must match.
    private struct Scalar<T: Equatable> {
        let name: String
        let values: [T]
        let writeOne: (CDREncoder, T) -> Void
        let writeAll: (CDREncoder, [T]) -> Void
        let readOne: (CDRDecoder) throws -> T
        let readAll: (CDRDecoder, Int) throws -> [T]
    }

    /// Bytes written by `body` after the encapsulation header.
    private func encoded(_ body: (CDREncoder) -> Void) -> Data {
        let encoder = CDREncoder()
        encoder.writeEncapsulationHeader()
        body(encoder)
        return encoder.getData()
    }

    /// For every misalignment the element can meet (a leading `uint8` run of 0 to 7 bytes) and for
    /// 0, 1 and several elements: the bulk writer writes the bytes of the per-element loop, and
    /// the bulk reader reads them back and leaves the decoder where the loop would.
    private func check<T: Equatable>(_ scalar: Scalar<T>, file: StaticString = #filePath, line: UInt = #line) throws {
        for lead in 0..<8 {
            for count in [0, 1, scalar.values.count] {
                let values = Array(scalar.values.prefix(count))
                let writeLead: (CDREncoder) -> Void = { encoder in
                    for _ in 0..<lead { encoder.writeUInt8(0xAB) }
                }
                let loop = encoded { encoder in
                    writeLead(encoder)
                    for value in values { scalar.writeOne(encoder, value) }
                    encoder.writeUInt8(0xCD)
                }
                let bulk = encoded { encoder in
                    writeLead(encoder)
                    scalar.writeAll(encoder, values)
                    encoder.writeUInt8(0xCD)
                }
                XCTAssertEqual(
                    [UInt8](bulk), [UInt8](loop), "\(scalar.name) lead \(lead) count \(count): bytes", file: file,
                    line: line)

                let decoder = try CDRDecoder(data: bulk)
                for _ in 0..<lead { _ = try decoder.readUInt8() }
                let read = try scalar.readAll(decoder, count)
                XCTAssertEqual(
                    read, values, "\(scalar.name) lead \(lead) count \(count): values", file: file, line: line)
                XCTAssertEqual(
                    try decoder.readUInt8(), 0xCD, "\(scalar.name): decoder position", file: file, line: line)
                XCTAssertEqual(decoder.remainingBytes, 0, file: file, line: line)

                let oneByOne = try CDRDecoder(data: loop)
                for _ in 0..<lead { _ = try oneByOne.readUInt8() }
                let perElement = try (0..<count).map { _ in try scalar.readOne(oneByOne) }
                XCTAssertEqual(read, perElement, file: file, line: line)
            }
        }
    }

    func testEveryScalarTypeMatchesThePerElementForm() throws {
        try check(
            Scalar(
                name: "bool", values: [true, false, true, true, false],
                writeOne: { $0.writeBool($1) }, writeAll: { $0.writeBoolArray($1) },
                readOne: { try $0.readBool() }, readAll: { try $0.readBoolArray(count: $1) }))
        try check(
            Scalar(
                name: "int8", values: [-128, -1, 0, 1, 127],
                writeOne: { $0.writeInt8($1) }, writeAll: { $0.writeInt8Array($1) },
                readOne: { try $0.readInt8() }, readAll: { try $0.readInt8Array(count: $1) }))
        try check(
            Scalar(
                name: "uint8", values: [0, 1, 0x7F, 0x80, 0xFF],
                writeOne: { $0.writeUInt8($1) }, writeAll: { $0.writeUInt8Array($1) },
                readOne: { try $0.readUInt8() }, readAll: { try $0.readUInt8Array(count: $1) }))
        try check(
            Scalar(
                name: "int16", values: [.min, -2, 0, 0x1234, .max],
                writeOne: { $0.writeInt16($1) }, writeAll: { $0.writeInt16Array($1) },
                readOne: { try $0.readInt16() }, readAll: { try $0.readInt16Array(count: $1) }))
        try check(
            Scalar(
                name: "uint16", values: [0, 1, 0x1234, 0xFF00, .max],
                writeOne: { $0.writeUInt16($1) }, writeAll: { $0.writeUInt16Array($1) },
                readOne: { try $0.readUInt16() }, readAll: { try $0.readUInt16Array(count: $1) }))
        try check(
            Scalar(
                name: "int32", values: [.min, -2, 0, 0x1234_5678, .max],
                writeOne: { $0.writeInt32($1) }, writeAll: { $0.writeInt32Array($1) },
                readOne: { try $0.readInt32() }, readAll: { try $0.readInt32Array(count: $1) }))
        try check(
            Scalar(
                name: "uint32", values: [0, 1, 0x1234_5678, 0xFF00_00FF, .max],
                writeOne: { $0.writeUInt32($1) }, writeAll: { $0.writeUInt32Array($1) },
                readOne: { try $0.readUInt32() }, readAll: { try $0.readUInt32Array(count: $1) }))
        try check(
            Scalar(
                name: "int64", values: [.min, -2, 0, 0x1234_5678_9ABC_DEF0, .max],
                writeOne: { $0.writeInt64($1) }, writeAll: { $0.writeInt64Array($1) },
                readOne: { try $0.readInt64() }, readAll: { try $0.readInt64Array(count: $1) }))
        try check(
            Scalar(
                name: "uint64", values: [0, 1, 0x1234_5678_9ABC_DEF0, 0xFF00_0000_0000_00FF, .max],
                writeOne: { $0.writeUInt64($1) }, writeAll: { $0.writeUInt64Array($1) },
                readOne: { try $0.readUInt64() }, readAll: { try $0.readUInt64Array(count: $1) }))
        try check(
            Scalar(
                name: "float32", values: [-.infinity, -1.5, 0, .leastNonzeroMagnitude, 3.25e7],
                writeOne: { $0.writeFloat32($1) }, writeAll: { $0.writeFloat32Array($1) },
                readOne: { try $0.readFloat32() }, readAll: { try $0.readFloat32Array(count: $1) }))
        try check(
            Scalar(
                name: "float64", values: [-.infinity, -1.5, 0, .leastNonzeroMagnitude, 6.02e23],
                writeOne: { $0.writeFloat64($1) }, writeAll: { $0.writeFloat64Array($1) },
                readOne: { try $0.readFloat64() }, readAll: { try $0.readFloat64Array(count: $1) }))
    }

    func testNaNKeepsItsBitPattern() throws {
        let payload = Float64(bitPattern: 0x7FF8_0000_0000_1234)
        let data = encoded { $0.writeFloat64Array([payload]) }
        let read = try CDRDecoder(data: data).readFloat64Array(count: 1)
        XCTAssertEqual(read.first?.bitPattern, payload.bitPattern)
    }

    func testABoolByteOtherThanOneReadsAsTrue() throws {
        let decoder = try CDRDecoder(data: Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x02, 0xFF]))
        XCTAssertEqual(try decoder.readBoolArray(count: 4), [false, true, true, true])
    }

    func testASequenceIsItsLengthThenTheArray() throws {
        let values: [Int16] = [1, -2, 3]
        let data = encoded { encoder in
            encoder.writeUInt8(7)
            encoder.writeUInt32(UInt32(values.count))
            encoder.writeInt16Array(values)
        }
        let decoder = try CDRDecoder(data: data)
        _ = try decoder.readUInt8()
        XCTAssertEqual(try decoder.readInt16Array(count: decoder.readSequenceCount()), values)
        XCTAssertEqual(decoder.remainingBytes, 0)
    }

    func testTheTypedSequenceHelpersKeepTheirBytes() throws {
        let doubles: [Double] = [1, 2, 3]
        let floats: [Float] = [4, 5]
        let ints: [Int32] = [6, -7]
        let helpers = encoded { encoder in
            encoder.writeUInt8(1)
            encoder.writeFloat64Sequence(doubles)
            encoder.writeFloat32Sequence(floats)
            encoder.writeInt32Sequence(ints)
        }
        let loop = encoded { encoder in
            encoder.writeUInt8(1)
            encoder.writeUInt32(3)
            for v in doubles { encoder.writeFloat64(v) }
            encoder.writeUInt32(2)
            for v in floats { encoder.writeFloat32(v) }
            encoder.writeUInt32(2)
            for v in ints { encoder.writeInt32(v) }
        }
        XCTAssertEqual([UInt8](helpers), [UInt8](loop))
        let decoder = try CDRDecoder(data: helpers)
        _ = try decoder.readUInt8()
        XCTAssertEqual(try decoder.readFloat64Sequence(), doubles)
        XCTAssertEqual(try decoder.readFloat32Sequence(), floats)
        XCTAssertEqual(try decoder.readInt32Sequence(), ints)
    }

    func testAByteSequenceReadsAsAnArray() throws {
        let bytes: [UInt8] = Array(0..<200).map { UInt8($0) }
        let data = encoded { $0.writeUInt8Sequence(bytes) }
        let decoder = try CDRDecoder(data: data)
        XCTAssertEqual(try decoder.readUInt8Array(count: decoder.readByteSequenceCount()), bytes)
        XCTAssertEqual(decoder.remainingBytes, 0)
    }

    func testAByteSequenceCountIsCappedLikeReadUInt8Sequence() throws {
        let decoder = try CDRDecoder(data: Data([0x00, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF]))
        XCTAssertThrowsError(try decoder.readByteSequenceCount()) { error in
            guard case CDRDecodingError.byteSequenceTooLarge(let bytes, let max) = error else {
                return XCTFail("Expected byteSequenceTooLarge, got \(error)")
            }
            XCTAssertEqual(bytes, UInt32.max)
            XCTAssertEqual(max, CDRDecoder.maxByteSequenceLength)
        }
    }

    func testAShortBufferThrowsBeforeAnythingIsRead() throws {
        // Two float64 elements need 16 bytes after alignment; only 12 follow.
        let decoder = try CDRDecoder(data: Data([0x00, 0x01, 0x00, 0x00] + [UInt8](repeating: 0, count: 12)))
        XCTAssertThrowsError(try decoder.readFloat64Array(count: 2)) { error in
            guard case CDRDecodingError.unexpectedEndOfData(let expected, let remaining) = error else {
                return XCTFail("Expected unexpectedEndOfData, got \(error)")
            }
            XCTAssertEqual(expected, 16)
            XCTAssertEqual(remaining, 12)
        }
    }

    func testACountWhoseByteSizeOverflowsThrows() throws {
        let decoder = try CDRDecoder(data: Data([0x00, 0x01, 0x00, 0x00] + [UInt8](repeating: 0, count: 8)))
        XCTAssertThrowsError(try decoder.readUInt64Array(count: Int.max / 4)) { error in
            guard case CDRDecodingError.unexpectedEndOfData = error else {
                return XCTFail("Expected unexpectedEndOfData, got \(error)")
            }
        }
    }

    func testANegativeOrZeroCountReadsNothing() throws {
        let decoder = try CDRDecoder(data: Data([0x00, 0x01, 0x00, 0x00, 0x01]))
        XCTAssertEqual(try decoder.readFloat64Array(count: 0), [])
        XCTAssertEqual(try decoder.readInt32Array(count: -3), [])
        XCTAssertEqual(decoder.remainingBytes, 1)
    }

    func testADecoderOverASliceReadsFromTheSliceStart() throws {
        // A Data slice whose startIndex is not 0, as a transport may hand one over.
        let values: [Float] = [1.5, -2.5, 3.5]
        let whole = Data([0xEE, 0xEE, 0xEE]) + encoded { $0.writeFloat32Array(values) }
        let slice = whole[whole.startIndex + 3..<whole.endIndex]
        XCTAssertNotEqual(slice.startIndex, 0)
        XCTAssertEqual(try CDRDecoder(data: slice).readFloat32Array(count: 3), values)
    }
}
