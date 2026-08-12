import Foundation
import CoreGraphics

// MARK: - Decoded event types

struct MouseAbsoluteEvent {
    let normalizedX: Float32
    let normalizedY: Float32
}

struct MouseButtonEvent {
    let button: UInt8
    let isDown: Bool
}

struct KeyEvent {
    let keyCode: UInt16
    let flags: CGEventFlags
    let isDown: Bool
}

struct ScrollEvent {
    let dx: Int16
    let dy: Int16
}

// MARK: - InputDeserializer

/// Inverse of InputSerializer — decodes Data packets into typed event structs.
/// Returns nil for malformed or unknown packets (never crashes on bad input).
enum InputDeserializer {

    static func deserialize(_ data: Data) -> Any? {
        guard let typeByte = data.first,
              let type_ = InputPacketType(rawValue: typeByte) else { return nil }
        // Use contiguousBytes to guarantee alignment for load(as:)
        let bytes = Array(data)

        switch type_ {
        case .mouseAbsolute:
            guard data.count >= 9 else { return nil }
            let x: Float32 = bytes[1..<5].withUnsafeBytes   { $0.loadUnaligned(as: Float32.self) }
            let y: Float32 = bytes[5..<9].withUnsafeBytes   { $0.loadUnaligned(as: Float32.self) }
            return MouseAbsoluteEvent(normalizedX: x, normalizedY: y)

        case .mouseButton:
            guard data.count >= 3 else { return nil }
            return MouseButtonEvent(button: data[1], isDown: data[2] != 0)

        case .keyEvent:
            guard data.count >= 6 else { return nil }
            let kc: UInt16 = bytes[1..<3].withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
            let fl: UInt16 = bytes[3..<5].withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
            let flags = CGEventFlags(rawValue: UInt64(fl))
            return KeyEvent(keyCode: kc, flags: flags, isDown: data[5] != 0)

        case .scrollEvent:
            guard data.count >= 5 else { return nil }
            let dx: Int16 = bytes[1..<3].withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }
            let dy: Int16 = bytes[3..<5].withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }
            return ScrollEvent(dx: dx, dy: dy)

        case .latencyPing:
            return nil  // handled directly in BluetoothManager
        }
    }
}
