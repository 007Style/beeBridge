import Foundation
import CoreGraphics
import AppKit

// MARK: - InputInjector

/// Injects decoded HID events into the local system via CGEventPost.
/// All injections are bracketed by SyntheticEventGuard to prevent the
/// inject→capture→inject infinite loop (Concern #2).
///
/// Phase 2: DriverKitEventDispatcher will replace CGEventPost calls here.
final class InputInjector {
    static let shared = InputInjector()
    private let log = logger(category: .input)

    private init() {}

    // MARK: - Entry point

    /// Receive a raw BLE HID packet, decode it, and inject.
    func receive(_ data: Data) {
        guard let event = InputDeserializer.deserialize(data) else {
            log.warning("InputInjector: unrecognized packet (\(data.count) bytes)")
            return
        }
        switch event {
        case let e as MouseAbsoluteEvent: injectMouseAbsolute(normalizedX: e.normalizedX,
                                                               normalizedY: e.normalizedY)
        case let e as MouseButtonEvent:   injectMouseButton(button: e.button, isDown: e.isDown)
        case let e as KeyEvent:           injectKeyEvent(keyCode: e.keyCode,
                                                         flags: e.flags,
                                                         isDown: e.isDown)
        case let e as ScrollEvent:        injectScrollEvent(dx: e.dx, dy: e.dy)
        default: break
        }
    }

    // MARK: - Injection methods

    func injectMouseAbsolute(normalizedX: Float32, normalizedY: Float32) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.frame
        let x = CGFloat(normalizedX) * frame.width
        let y = CGFloat(normalizedY) * frame.height
        let point = CGPoint(x: max(0, min(x, frame.maxX)),
                            y: max(0, min(y, frame.maxY)))

        SyntheticEventGuard.begin()
        defer { SyntheticEventGuard.end() }
        if let event = CGEvent(mouseEventSource: nil,
                               mouseType: .mouseMoved,
                               mouseCursorPosition: point,
                               mouseButton: .left) {
            event.post(tap: .cghidEventTap)
        }
    }

    func injectMouseButton(button: UInt8, isDown: Bool, position: CGPoint? = nil) {
        let pos = position ?? CGEvent(source: nil)?.location ?? .zero
        let type_: CGEventType = button == 0
            ? (isDown ? .leftMouseDown  : .leftMouseUp)
            : (isDown ? .rightMouseDown : .rightMouseUp)
        let btn: CGMouseButton = button == 0 ? .left : .right

        SyntheticEventGuard.begin()
        defer { SyntheticEventGuard.end() }
        if let event = CGEvent(mouseEventSource: nil,
                               mouseType: type_,
                               mouseCursorPosition: pos,
                               mouseButton: btn) {
            event.post(tap: .cghidEventTap)
        }
    }

    func injectKeyEvent(keyCode: UInt16, flags: CGEventFlags, isDown: Bool) {
        SyntheticEventGuard.begin()
        defer { SyntheticEventGuard.end() }
        if let event = CGEvent(keyboardEventSource: nil,
                               virtualKey: CGKeyCode(keyCode),
                               keyDown: isDown) {
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    func injectScrollEvent(dx: Int16, dy: Int16) {
        SyntheticEventGuard.begin()
        defer { SyntheticEventGuard.end() }
        if let event = CGEvent(scrollWheelEvent2Source: nil,
                               units: .pixel,
                               wheelCount: 2,
                               wheel1: Int32(dy),
                               wheel2: Int32(dx),
                               wheel3: 0) {
            event.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - DriverKitBridge (Phase 2 seam)

/// Protocol stub. DriverKitEventDispatcher will conform to this in Phase 2,
/// allowing InputInjector to swap CGEventPost for DriverKit XPC calls.
protocol HIDEventDispatcher {
    func dispatchMouseAbsolute(normalizedX: Float32, normalizedY: Float32)
    func dispatchMouseButton(button: UInt8, isDown: Bool)
    func dispatchKeyEvent(keyCode: UInt16, flags: CGEventFlags, isDown: Bool)
    func dispatchScrollEvent(dx: Int16, dy: Int16)
}
