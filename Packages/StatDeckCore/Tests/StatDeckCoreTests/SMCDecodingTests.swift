import Foundation
import Testing
@testable import StatDeckCore

@Suite("SMC decoding")
struct SMCDecodingTests {
    private func littleEndian(_ value: Float) -> [UInt8] {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { Array($0) }
    }

    @Test func floatIsLittleEndianIEEE754() {
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(42.5)) == 42.5)
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(-3.25)) == -3.25)
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(0)) == 0)
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(1_234.5) + [0xAA, 0xBB]) == 1_234.5)   // extra bytes ignored
    }

    @Test func nonFiniteFloatsAreRejected() {
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(.nan)) == nil)
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(.infinity)) == nil)
        #expect(SMCDecoding.decode(type: "flt ", bytes: littleEndian(-.infinity)) == nil)
    }

    @Test func unsignedIntegersAreBigEndian() {
        #expect(SMCDecoding.decode(type: "ui8 ", bytes: [200]) == 200)
        #expect(SMCDecoding.decode(type: "ui16", bytes: [0x01, 0x02]) == 258)
        #expect(SMCDecoding.decode(type: "ui16", bytes: [0xFF, 0xFF]) == 65_535)
        #expect(SMCDecoding.decode(type: "ui32", bytes: [0x00, 0x00, 0x01, 0x00]) == 256)
        #expect(SMCDecoding.decode(type: "ui32", bytes: [0xFF, 0xFF, 0xFF, 0xFF]) == 4_294_967_295)
        #expect(SMCDecoding.decode(type: "ui32", bytes: [0x12, 0x34, 0x56, 0x78]) == 305_419_896)
    }

    @Test func fixedPointFormats() {
        #expect(SMCDecoding.decode(type: "sp78", bytes: [0x28, 0x80]) == 40.5)
        #expect(SMCDecoding.decode(type: "sp78", bytes: [0xFF, 0x00]) == -1)         // signed
        #expect(SMCDecoding.decode(type: "sp78", bytes: [0x80, 0x00]) == -128)
        #expect(SMCDecoding.decode(type: "fpe2", bytes: [0x1F, 0x40]) == 2_000)      // 8000 / 4 (fan rpm)
        #expect(SMCDecoding.decode(type: "fpe2", bytes: [0x00, 0x03]) == 0.75)
        #expect(SMCDecoding.decode(type: "fp88", bytes: [0x01, 0x80]) == 1.5)
        #expect(SMCDecoding.decode(type: "fp88", bytes: [0xFF, 0xFF]) == 65_535.0 / 256)
    }

    @Test(arguments: ["flt ", "ui8 ", "ui16", "ui32", "sp78", "fpe2", "fp88"])
    func truncatedDataIsRejected(type: String) {
        let needed = type == "ui8 " ? 1 : (type == "flt " || type == "ui32" ? 4 : 2)
        #expect(SMCDecoding.decode(type: type, bytes: Array(repeating: 0x01, count: needed - 1)) == nil)
        #expect(SMCDecoding.decode(type: type, bytes: Array(repeating: 0x01, count: needed)) != nil)
    }

    @Test(arguments: ["flag", "ch8*", "{fds", "hex_", "si8 ", "si16", "sp87", "FLT ", "flt", "", "ui8"])
    func unknownTypesReturnNilRatherThanAGuess(type: String) {
        #expect(SMCDecoding.decode(type: type, bytes: [0x01, 0x02, 0x03, 0x04]) == nil)
    }

    @Test func fourCharacterCodes() {
        #expect(SMCReader.fourCC("TC0P") == 0x5443_3050)
        #expect(SMCReader.fourCC("PSTR") == 0x5053_5452)
        #expect(SMCReader.string(0x4630_4163) == "F0Ac")
        for key in ["PSTR", "PDTR", "TB0T", "F1Mx", "flt "] {
            #expect(SMCReader.string(SMCReader.fourCC(key)) == key)
        }
        // Keys longer than four characters use only the first four.
        #expect(SMCReader.fourCC("TC0PX") == SMCReader.fourCC("TC0P"))
    }
}
