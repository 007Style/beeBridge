import Foundation
import AppKit

// MARK: - ClipboardPayload

struct ClipboardPayload {
    enum Transport { case ble, multipeer }
    let type: NSPasteboard.PasteboardType
    let data: Data
    let sizeBytes: Int
    let transport: Transport
}

// MARK: - ClipboardMonitor

/// Polls `NSPasteboard.general.changeCount` every 200ms to detect clipboard changes.
final class ClipboardMonitor {
    static let shared = ClipboardMonitor()

    private var timer: Timer?
    private var lastChangeCount: Int = -1
    private let log = logger(category: .clipboard)

    private init() {}

    func start() {
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.poll()
        }
        log.info("ClipboardMonitor started")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let current = NSPasteboard.general.changeCount
        guard current != lastChangeCount else { return }
        lastChangeCount = current
        log.info("Pasteboard changed (changeCount=\(current))")
        if let payload = ClipboardSerializer.serialize(NSPasteboard.general) {
            ClipboardSyncManager.shared.send(payload)
        }
    }
}
