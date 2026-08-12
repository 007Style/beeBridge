import Foundation
import CoreGraphics

// MARK: - InputPacketType

enum InputPacketType: UInt8 {
    case mouseAbsolute = 0x01
    case mouseButton   = 0x02
    case keyEvent      = 0x03
    case scrollEvent   = 0x04
    case latencyPing   = 0x05
}

// MARK: - InputSerializer

/// Encodes typed input events into compact Data packets for BLE transmission.
enum InputSerializer {

    /// 9 bytes: [0x01][Float32 x LE][Float32 y LE]
    /// Coordinates are normalized 0.0–1.0 relative to peer's screen dimensions.
    static func serializeMouseAbsolute(normalizedX: Float32, normalizedY: Float32) -> Data {
        var data = Data([InputPacketType.mouseAbsolute.rawValue])
        var x = normalizedX, y = normalizedY
        withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &y) { data.append(contentsOf: $0) }
        return data
    }

    /// 3 bytes: [0x02][button: UInt8][isDown: UInt8]
    static func serializeMouseButton(button: UInt8, isDown: Bool) -> Data {
        Data([InputPacketType.mouseButton.rawValue, button, isDown ? 1 : 0])
    }

    /// 6 bytes: [0x03][keyCode: UInt16 LE][flags: UInt16 LE][isDown: UInt8]
    static func serializeKeyEvent(keyCode: UInt16, flags: CGEventFlags, isDown: Bool) -> Data {
        var data = Data([InputPacketType.keyEvent.rawValue])
        var kc: UInt16 = keyCode
        var fl: UInt16 = UInt16(flags.rawValue & 0xFFFF)
        withUnsafeBytes(of: &kc) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &fl) { data.append(contentsOf: $0) }
        data.append(isDown ? 1 : 0)
        return data
    }

    /// 5 bytes: [0x04][dx: Int16 LE][dy: Int16 LE]
    static func serializeScrollEvent(dx: Int16, dy: Int16) -> Data {
        var data = Data([InputPacketType.scrollEvent.rawValue])
        var dxv = dx, dyv = dy
        withUnsafeBytes(of: &dxv) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &dyv) { data.append(contentsOf: $0) }
        return data
    }
}
