// LargeStringCDRTests.swift
// A string of more than 64 KiB on the wire, which the decoder used to refuse. A robot's
// `/robot_description` is its URDF in one `std_msgs/msg/String`, often hundreds of kilobytes, and
// JSON in a `String` can be larger. The payloads are built by hand, byte by byte, and never by
// the encoder they are compared with.

import RclInterfaces
import SwiftROS2CDR
import XCTest

final class LargeStringCDRTests: XCTestCase {

    /// A URDF-like text of exactly `byteCount` UTF-8 bytes. Every line carries its own number, so
    /// no part of the text repeats, and two three-byte characters, so the text has fewer
    /// characters than bytes: a length prefix counts bytes.
    private func urdf(byteCount: Int) -> String {
        var text = ""
        var index = 0
        while true {
            let line = "<link name=\"link_\(index)\"/>  <!-- 関節 \(index) -->\n"
            guard text.utf8.count + line.utf8.count <= byteCount else { break }
            text += line
            index += 1
        }
        return text + String(repeating: " ", count: byteCount - text.utf8.count)
    }

    /// The payload of a `std_msgs/msg/String` whose `data` is `text`: the encapsulation header,
    /// `lengthPrefix` (little-endian, and it counts the trailing null), the text and the null.
    private func stringPayload(lengthPrefix: [UInt8], text: String) -> Data {
        var bytes: [UInt8] = [0x00, 0x01, 0x00, 0x00]
        bytes += lengthPrefix
        bytes += Array(text.utf8)
        bytes.append(0x00)
        return Data(bytes)
    }

    /// The encoder writes `golden` for `text`, and `golden` decodes to `text` with no byte left.
    private func assertStringPayload(
        _ golden: Data, is text: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let encoder = CDREncoder()
        encoder.writeEncapsulationHeader()
        encoder.writeString(text)
        XCTAssertEqual(encoder.getData(), golden, file: file, line: line)

        let decoder = try CDRDecoder(data: golden)
        let decoded = try decoder.readString()
        // Not XCTAssertEqual, which would print both texts when they differ.
        XCTAssertTrue(
            decoded == text, "decoded \(decoded.utf8.count) bytes that are not the text", file: file, line: line)
        XCTAssertEqual(decoder.remainingBytes, 0, file: file, line: line)
    }

    // MARK: - std_msgs/msg/String

    func testAStringOf100000BytesDecodesAndEncodesToGoldenBytes() throws {
        let text = urdf(byteCount: 100_000)
        XCTAssertEqual(text.utf8.count, 100_000)
        XCTAssertLessThan(text.unicodeScalars.count, 100_000)
        // 100 001 bytes with the null: 0x0001_86A1.
        try assertStringPayload(stringPayload(lengthPrefix: [0xA1, 0x86, 0x01, 0x00], text: text), is: text)
    }

    func testAStringOfOneMebibyteDecodesAndEncodesToGoldenBytes() throws {
        let text = urdf(byteCount: 1_048_576)
        XCTAssertEqual(text.utf8.count, 1_048_576)
        // 1 048 577 bytes with the null: 0x0010_0001.
        try assertStringPayload(stringPayload(lengthPrefix: [0x01, 0x00, 0x10, 0x00], text: text), is: text)
    }

    // MARK: - Bounded strings

    func testABoundedStringAbove64KiBIsReadUpToItsBound() throws {
        // `string<=100000` holding exactly 100 000 bytes.
        let text = urdf(byteCount: 100_000)
        let decoder = try CDRDecoder(data: stringPayload(lengthPrefix: [0xA1, 0x86, 0x01, 0x00], text: text))
        XCTAssertTrue(try decoder.readString(maxLength: 100_000) == text)
        XCTAssertEqual(decoder.remainingBytes, 0)
    }

    func testABoundedStringAbove64KiBIsStillHeldToItsBound() throws {
        // `string<=99999` holding 100 000 bytes: one over. The bound rejects it and counts the
        // bytes without the null, as rosidl does.
        let text = urdf(byteCount: 100_000)
        let decoder = try CDRDecoder(data: stringPayload(lengthPrefix: [0xA1, 0x86, 0x01, 0x00], text: text))
        XCTAssertThrowsError(try decoder.readString(maxLength: 99_999)) { error in
            guard case CDRDecodingError.boundedStringTooLong(let bytes, let max) = error else {
                return XCTFail("Expected boundedStringTooLong, got \(error)")
            }
            XCTAssertEqual(bytes, 100_000)
            XCTAssertEqual(max, 99_999)
        }
    }

    // MARK: - Generated code

    func testAGeneratedMessageReadsAndWritesALargeStringField() throws {
        // `rcl_interfaces/msg/ParameterValue` holding a `robot_description` parameter, as
        // `GetParameters` returns it. The string is in the middle of the message, so the fields
        // after it are aligned from where 100 000 bytes of text end.
        let text = urdf(byteCount: 100_000)
        var bytes: [UInt8] = [0x00, 0x01, 0x00, 0x00]
        bytes += [0x04, 0x00]  // type = PARAMETER_STRING, bool_value
        bytes += [UInt8](repeating: 0x00, count: 6)  // padding to 8
        bytes += [UInt8](repeating: 0x00, count: 16)  // integer_value, double_value
        bytes += [0xA1, 0x86, 0x01, 0x00]  // string_value: 100 001 bytes with the null
        bytes += Array(text.utf8)
        bytes.append(0x00)
        bytes += [UInt8](repeating: 0x00, count: 3)  // padding to 4
        bytes += [UInt8](repeating: 0x00, count: 20)  // the five array values, all empty
        let golden = Data(bytes)

        let decoder = try CDRDecoder(data: golden)
        let value = try ParameterValue(from: decoder)
        XCTAssertEqual(decoder.remainingBytes, 0)
        XCTAssertEqual(value.type, ParameterType.PARAMETER_STRING)
        XCTAssertTrue(value.stringValue == text)
        XCTAssertTrue(value == ParameterValue(type: ParameterType.PARAMETER_STRING, stringValue: text))

        let encoder = CDREncoder()
        encoder.writeEncapsulationHeader()
        try value.encode(to: encoder)
        XCTAssertEqual(encoder.getData(), golden)
    }
}
