import Foundation

// MARK: - EventTapWatchdog

/// Monitors the CGEventTap health. If no events are received for 200ms while the Hive
/// is active, assumes the tap has been silently disabled by the OS (Concern #1) and
/// reinstalls it.
final class EventTapWatchdog {

    private weak var captureManager: InputCaptureManager?
    private var timer: Timer?
    private let interval: TimeInterval = 0.2
    private var lastEventTime: Date = Date()
    private let log = logger(category: .input)

    init(captureManager: InputCaptureManager) {
        self.captureManager = captureManager
    }

    func start() {
        lastEventTime = Date()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.check()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Called by InputCaptureManager from within the tap callback.
    func recordEventTimestamp() {
        lastEventTime = Date()
    }

    // MARK: - Private

    private func check() {
        guard HiveManager.shared.isHiveActive else { return }
        let gap = Date().timeIntervalSince(lastEventTime)
        if gap > interval {
            log.error("CGEventTap appears disabled (no events in \(String(format: "%.0f", gap*1000))ms) — reinstalling")
            captureManager?.reinstallTap()
            lastEventTime = Date()
        }
    }
}
