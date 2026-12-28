import Foundation
import IOKit

/// Looks for a console on USB. This only reads what macOS already knows and never talks to the device.
public enum Console: String {
    /// Waiting in the recovery mode for a payload.
    case rcm
    /// Running, for example with DBI.
    case running
    case none

    static let nintendo = 0x057E

    public static func connected() -> Console { state(ids()) }

    public static func state(_ ids: [(vendor: Int, product: Int)]) -> Console {
        if ids.contains(where: { $0 == (0x0955, 0x7321) }) { return .rcm }
        return ids.contains { $0.vendor == nintendo } ? .running : .none
    }

    private static func ids() -> [(vendor: Int, product: Int)] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [(vendor: Int, product: Int)] = []
        while case let s = IOIteratorNext(iterator), s != 0 {
            func int(_ k: String) -> Int { (IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? 0 }
            out.append((int("idVendor"), int("idProduct")))
            IOObjectRelease(s)
        }
        return out
    }
}
