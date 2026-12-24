import Foundation
import IOKit
import os

public enum DeckLog {
    public static let subsystem = "app.statdeck.StatDeck"
    public static let sampling = Logger(subsystem: subsystem, category: "sampling")
    public static let collectors = Logger(subsystem: subsystem, category: "collectors")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")
    public static let rules = Logger(subsystem: subsystem, category: "rules")
    public static let weather = Logger(subsystem: subsystem, category: "weather")
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    public static let app = Logger(subsystem: subsystem, category: "app")
}

/// The host port, fetched once: every `mach_host_self()` call adds a send-right reference
/// that is never given back.
enum HostPort {
    static let shared: host_t = mach_host_self()
}

/// Small, allocation-conscious helpers over the IOKit registry.
enum IORegistry {
    /// Calls `body` for each service matching `matching`. Objects are released afterwards.
    static func forEachService(matching: CFDictionary, _ body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            body(service)
            IOObjectRelease(service)
        }
    }

    static func forEachService(className: String, _ body: (io_service_t) -> Void) {
        guard let matching = IOServiceMatching(className) else { return }
        forEachService(matching: matching, body)
    }

    static func properties(of entry: io_registry_entry_t) -> [String: Any]? {
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = unmanaged?.takeRetainedValue() as? [String: Any] else { return nil }
        return dict
    }

    static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// Searches `entry` and its children (or parents) in the service plane.
    static func searchProperty(_ key: String, of entry: io_registry_entry_t, parents: Bool = false) -> Any? {
        let options = IOOptionBits(kIORegistryIterateRecursively | (parents ? kIORegistryIterateParents : 0))
        return IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }

    static func entryID(of entry: io_registry_entry_t) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &id)
        return id
    }

    static func name(of entry: io_registry_entry_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else { return nil }
        return String(cBuffer: buffer)
    }

    static func deviceTreeEntry(path: String) -> io_registry_entry_t? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:\(path)")
        return entry == 0 ? nil : entry
    }
}

extension Dictionary where Key == String, Value == Any {
    func double(_ key: String) -> Double? {
        switch self[key] {
        case let n as NSNumber: n.doubleValue
        default: nil
        }
    }
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func bool(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func string(_ key: String) -> String? { self[key] as? String }
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
}

extension String {
    /// Decodes a NUL-terminated C buffer without the deprecated array overload.
    init(cBuffer buffer: [CChar]) {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        self = String(decoding: bytes, as: UTF8.self)
    }
}

/// Owns a native handle and releases it exactly once. Only ever touched from the owning
/// actor, which is what makes the unchecked conformance sound.
final class NativeHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    private let release: @Sendable (OpaquePointer) -> Void

    init?(_ pointer: OpaquePointer?, release: @escaping @Sendable (OpaquePointer) -> Void) {
        guard let pointer else { return nil }
        self.pointer = pointer
        self.release = release
    }

    deinit { release(pointer) }
}
