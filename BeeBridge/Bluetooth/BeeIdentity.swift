import Foundation
import IOKit

// MARK: - BeeIdentity

/// Provides the stable, hardware-bound BeeID for this Mac.
enum BeeIdentity {
    /// Derived from IOKit `IOPlatformUUID` — persists across reboots and reinstalls.
    static let current: BeeID = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service,
                                                   "IOPlatformUUID" as CFString,
                                                   kCFAllocatorDefault,
                                                   0)
        return (uuid?.takeRetainedValue() as? String) ?? UUID().uuidString
    }()
}
