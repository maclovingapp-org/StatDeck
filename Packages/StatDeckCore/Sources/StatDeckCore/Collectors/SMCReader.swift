import Foundation
import CStatDeckNative

/// Read-only access to the System Management Controller. There is no write API anywhere in
/// the app; fan control would require a separately installed, signed privileged helper.
final class SMCReader: @unchecked Sendable {
    // Only used from the owning collector actor.
    private let handle: NativeHandle

    init?() {
        guard let handle = NativeHandle(sd_smc_open(), release: { sd_smc_close($0) }) else { return nil }
        self.handle = handle
    }

    static func fourCC(_ key: String) -> UInt32 {
        var result: UInt32 = 0
        for scalar in key.unicodeScalars.prefix(4) { result = (result << 8) | (scalar.value & 0xff) }
        return result
    }

    static func string(_ code: UInt32) -> String {
        let bytes = [UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff), UInt8((code >> 8) & 0xff), UInt8(code & 0xff)]
        return String(decoding: bytes, as: UTF8.self)
    }

    func read(_ key: String) -> Double? { read(code: Self.fourCC(key)) }

    /// Size and type per key, learned on first read. Keys don't change while the Mac runs, so
    /// later reads skip the key-info call: one kernel round trip instead of two.
    private var keyInfo: [UInt32: (size: UInt32, type: UInt32)] = [:]
    /// Keys this SMC doesn't have (key info returned an error); not asked for again.
    private var missing: Set<UInt32> = []

    func read(code: UInt32) -> Double? {
        guard !missing.contains(code) else { return nil }
        var value = SDSMCValue()
        if let info = keyInfo[code] {
            guard sd_smc_read_known(handle.pointer, code, info.size, info.type, &value) == 0 else {
                keyInfo[code] = nil   // re-learn next time
                return nil
            }
        } else {
            let status = sd_smc_read(handle.pointer, code, &value)
            if status == -3 { missing.insert(code) }
            guard status == 0 else { return nil }
            keyInfo[code] = (value.dataSize, value.dataType)
        }
        let size = Int(min(value.dataSize, 32))
        let bytes = withUnsafeBytes(of: value.bytes) { Array($0.prefix(size)) }
        return SMCDecoding.decode(type: Self.string(value.dataType), bytes: bytes)
    }

    func allKeys() -> [UInt32] {
        var count: UInt32 = 0
        guard sd_smc_key_count(handle.pointer, &count) == 0, count < 20_000 else { return [] }
        var keys: [UInt32] = []
        keys.reserveCapacity(Int(count))
        for index in 0..<count {
            var key: UInt32 = 0
            if sd_smc_key_at_index(handle.pointer, index, &key) == 0 { keys.append(key) }
        }
        return keys
    }

    func type(of code: UInt32) -> String? {
        var value = SDSMCValue()
        guard sd_smc_read(handle.pointer, code, &value) == 0 else { return nil }
        return Self.string(value.dataType)
    }
}

/// SMC data-type decoding. Unknown types return nil rather than a guessed value.
public enum SMCDecoding {
    public static func decode(type: String, bytes b: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case "ui8 ":
            return b.count >= 1 ? Double(b[0]) : nil
        case "ui16":
            return b.count >= 2 ? Double(UInt16(b[0]) << 8 | UInt16(b[1])) : nil
        case "ui32":
            guard b.count >= 4 else { return nil }
            return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "sp78":
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case "fpe2":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case "fp88":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 256
        default:
            return nil
        }
    }
}
