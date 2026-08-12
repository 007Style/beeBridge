import Foundation
import CoreBluetooth

// MARK: - GATT UUID Constants
// All 128-bit custom UUIDs for BeeBridge's GATT service.
// Generated once; hardcoded for stability across versions.

enum GATTConstants {
    static let beeBridgeService        = CBUUID(string: "BB000000-BEE0-BEE0-BEE0-BEE000000001")
    static let authCharacteristic      = CBUUID(string: "BB000001-BEE0-BEE0-BEE0-BEE000000001")
    static let hidCharacteristic       = CBUUID(string: "BB000002-BEE0-BEE0-BEE0-BEE000000001")
    static let clipboardCharacteristic = CBUUID(string: "BB000003-BEE0-BEE0-BEE0-BEE000000001")
    static let metadataCharacteristic  = CBUUID(string: "BB000004-BEE0-BEE0-BEE0-BEE000000001")
    static let latencyPingCharacteristic = CBUUID(string: "BB000005-BEE0-BEE0-BEE0-BEE000000001")
}
