import Foundation
import CoreGraphics
import AppKit

// MARK: - InputCaptureManager

/// Installs a CGEventTap at kCGHIDEventTap to intercept all keyboard and mouse events.
/// The tap callback runs on a dedicated GCD serial queue — NEVER the main thread —
/// to prevent the >100ms block that causes the OS to silently disable the tap (Concern #1).
final class InputCaptureManager {
    static let shared = InputCaptureManager()

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let tapQueue = DispatchQueue(label: "com.beebridge.hid.tap",
                                         qos: .userInteractive)
    private var watchdog: EventTapWatchdog?
    /// Unique marker embedded in synthetic events so we can skip our own injections.
    private let tapMarkerValue: UInt64 = UInt64.random(in: 1...UInt64.max)

    private let log = logger(category: .input)
    private(set) var isCapturing = false

    private init() {}

    // MARK: - Public

    func startCapture() {
        guard !isCapturing else { return }
        guard AXIsProcessTrusted() else {
            log.error("Accessibility permission not granted — cannot install CGEventTap")
            DispatchQueue.main.async {
                AppState.shared.accessibilityGranted = false
            }
            return
        }
        installTap()
        watchdog = EventTapWatchdog(captureManager: self)
        watchdog?.start()
        isCapturing = true
        log.info("Input capture started")
    }

    func stopCapture() {
        guard isCapturing else { return }
        watchdog?.stop()
        watchdog = nil
        removeTap()
        isCapturing = false
        log.info("Input capture stopped")
    }

    func reinstallTap() {
        removeTap()
        installTap()
        log.warning("CGEventTap reinstalled by watchdog")
    }

    // MARK: - Private: Tap lifecycle

    private func installTap() {
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.rightMouseUp.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)

        let selfPtr = Unmanaged.passRetained(self).toOpaque()
        guard let newTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passRetained(event) }
                let manager = Unmanaged<InputCaptureManager>.fromOpaque(refcon).takeUnretainedValue()
                return manager.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            log.error("CGEvent.tapCreate returned nil — Accessibility permission required")
            return
        }

        tap = newTap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    // MARK: - Event handling (called on tapQueue)

    private func handleEvent(proxy: CGEventTapProxy,
                              type: CGEventType,
                              event: CGEvent) -> Unmanaged<CGEvent>? {

        // Skip our own injected synthetic events (Concern #2)
        guard !SyntheticEventGuard.isInjecting else {
            return Unmanaged.passRetained(event)
        }

        watchdog?.recordEventTimestamp()

        let cursor = event.location
        let zone   = ScreenZoneEngine.shared.zone(for: cursor)

        switch zone {
        case .local:
            // Normal event — let it pass through to local apps
            return Unmanaged.passRetained(event)

        case .peer(let peerSession):
            // Forward the event over BLE and suppress it locally
            forwardEvent(type: type, event: event, toPeer: peerSession, cursor: cursor)
            return nil  // suppress locally
        }
    }

    private func forwardEvent(type: CGEventType, event: CGEvent,
                               toPeer peer: PeerSession, cursor: CGPoint) {
        var packet: Data?

        switch type {
        case .mouseMoved:
            let (nx, ny) = ScreenZoneEngine.shared.normalizedPosition(for: cursor, on: peer)
            packet = InputSerializer.serializeMouseAbsolute(normalizedX: nx, normalizedY: ny)

        case .leftMouseDown:  packet = InputSerializer.serializeMouseButton(button: 0, isDown: true)
        case .leftMouseUp:    packet = InputSerializer.serializeMouseButton(button: 0, isDown: false)
        case .rightMouseDown: packet = InputSerializer.serializeMouseButton(button: 1, isDown: true)
        case .rightMouseUp:   packet = InputSerializer.serializeMouseButton(button: 1, isDown: false)

        case .keyDown, .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let flags   = event.flags
            packet = InputSerializer.serializeKeyEvent(keyCode: keyCode,
                                                        flags: flags,
                                                        isDown: type == .keyDown)
        case .scrollWheel:
            let dx = Int16(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
            let dy = Int16(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            packet = InputSerializer.serializeScrollEvent(dx: dx, dy: dy)

        default:
            break
        }

        if let packet {
            BluetoothManager.shared.sendHIDPacket(to: [peer.id], data: packet)
        }
    }
}
