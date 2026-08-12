import Foundation
import UserNotifications

// MARK: - HiveState

enum HiveState: Equatable {
    case idle
    case discovering
    case authenticating(peerID: BeeID)
    case hiveActive(peers: [BeeID])
    case degraded(peers: [BeeID])
}

// MARK: - HiveManager

/// Orchestrates Hive lifecycle: peer discovery, auth callbacks, state transitions,
/// and user notifications. Injects FullMeshStrategy into BluetoothManager.
final class HiveManager {
    static let shared = HiveManager()

    private(set) var state: HiveState = .idle {
        didSet { stateChanged(from: oldValue, to: state) }
    }

    var isHiveActive: Bool {
        if case .hiveActive = state { return true }
        if case .degraded   = state { return true }
        return false
    }

    private let log = logger(category: .hive)

    private init() {
        requestNotificationPermission()
    }

    // MARK: - Public

    func start() {
        let maxBees = UserDefaults.standard.integer(forKey: "hive.maxBees")
        let cap = maxBees > 1 ? maxBees : 3
        BluetoothManager.shared.strategy = selectStrategy(maxBees: cap)
        state = .discovering
        BluetoothManager.shared.startScanning()
        ClipboardMonitor.shared.start()
        MultipeerManager.shared.start()
        log.info("HiveManager started — maxBees=\(cap)")
    }

    // MARK: - Callbacks from BluetoothManager

    func peerAuthenticated(_ id: BeeID) {
        let activePeers: [BeeID]
        let existing = currentPeers()
        if existing.contains(id) {
            activePeers = existing
        } else {
            activePeers = existing + [id]
        }
        state = .hiveActive(peers: activePeers)
        ScreenZoneEngine.shared.reloadLayout()
        sendNotification(title: "Hive member joined",
                          body: peerName(for: id).map { "\($0) joined the Hive" } ?? "A new Bee joined the Hive")
        InputCaptureManager.shared.startCapture()
    }

    func peerDisconnected(_ id: BeeID) {
        let activePeers = currentPeers().filter { $0 != id }
        ScreenZoneEngine.shared.removePeer(id)
        latencyTracker().removePeer(id)
        sendNotification(title: "Hive member left",
                          body: peerName(for: id).map { "\($0) left the Hive" } ?? "A Bee left the Hive")

        if activePeers.isEmpty {
            state = .idle
            InputCaptureManager.shared.stopCapture()
            DispatchQueue.main.async { AppState.shared.hiveStatus = .disconnected }
        } else {
            state = .degraded(peers: activePeers)
        }

        // Update AppState peer list
        DispatchQueue.main.async {
            AppState.shared.peers.removeAll { $0.id == id }
        }
    }

    // MARK: - Private

    private func currentPeers() -> [BeeID] {
        switch state {
        case .hiveActive(let peers), .degraded(let peers): return peers
        default: return []
        }
    }

    private func latencyTracker() -> LatencyTracker {
        BluetoothManager.shared.latencyTracker
    }

    private func peerName(for id: BeeID) -> String? {
        BluetoothManager.shared.activePeers.first { $0.id == id }?.name
    }

    private func stateChanged(from old: HiveState, to new: HiveState) {
        log.info("HiveState: \(String(describing: old)) → \(String(describing: new))")

        DispatchQueue.main.async {
            switch new {
            case .idle, .discovering, .authenticating:
                AppState.shared.hiveStatus = .disconnected
            case .hiveActive(let peers), .degraded(let peers):
                let worst = BluetoothManager.shared.latencyTracker.worstPeerLatency() ?? 0
                AppState.shared.hiveStatus = .connected(averageLatencyMs: worst)
                AppState.shared.peers = BluetoothManager.shared.activePeers.map {
                    PeerState(id: $0.id, name: $0.name,
                              latencyMs: BluetoothManager.shared.latencyTracker.averageLatency(forPeer: $0.id),
                              isConnected: peers.contains($0.id))
                }
            }
        }
    }

    // MARK: - Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body  = body
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                             content: content,
                                             trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
