import Foundation
import Combine

// MARK: - LatencyTracker

/// Maintains a rolling window of the last 5 round-trip latency samples per peer.
/// Publishes changes via Combine so the status icon updates reactively.
final class LatencyTracker: ObservableObject {

    private let windowSize = 5
    private var samples: [BeeID: [Double]] = [:]
    private let lock = NSLock()

    // MARK: - Recording

    /// Record a new RTT sample (milliseconds) for a peer.
    func recordSample(_ ms: Double, forPeer id: BeeID) {
        lock.lock()
        var window = samples[id, default: []]
        window.append(ms)
        if window.count > windowSize {
            window.removeFirst()
        }
        samples[id] = window
        lock.unlock()
        publishUpdate()
    }

    // MARK: - Querying

    func averageLatency(forPeer id: BeeID) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let window = samples[id], !window.isEmpty else { return nil }
        return window.reduce(0, +) / Double(window.count)
    }

    /// Worst (highest) average latency across all tracked peers.
    /// Used to determine the overall Hive status colour.
    func worstPeerLatency() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        let averages = samples.compactMapValues { window -> Double? in
            guard !window.isEmpty else { return nil }
            return window.reduce(0, +) / Double(window.count)
        }
        return averages.values.max()
    }

    /// Remove all samples for a peer (called on disconnect).
    func removePeer(_ id: BeeID) {
        lock.lock()
        samples[id] = nil
        lock.unlock()
        publishUpdate()
    }

    // MARK: - Private

    private func publishUpdate() {
        let worst = worstPeerLatency()
        DispatchQueue.main.async {
            if let ms = worst {
                AppState.shared.hiveStatus = .connected(averageLatencyMs: ms)
            }
            // Disconnected status is set by HiveManager, not here.
        }
    }
}
