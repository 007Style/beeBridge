import Foundation
import AppKit
import CoreGraphics

// MARK: - ControlZone

/// The result of a ScreenZoneEngine cursor lookup.
enum ControlZone {
    case local
    case peer(PeerSession)
}

// MARK: - ScreenPosition

/// Layout position of a peer screen relative to local, stored in UserDefaults.
struct ScreenPosition: Codable {
    enum Edge: String, Codable { case left, right, above, below }
    let edge: Edge
}

// MARK: - ScreenZoneEngine

/// Determines which Bee "owns" the cursor at any given moment.
/// Loads screen layout from AppState and reloads on display configuration changes.
/// Handles clamshell mode and proportional Y-mapping at mismatched-height edges.
final class ScreenZoneEngine {
    static let shared = ScreenZoneEngine()

    private var peerPositions: [BeeID: ScreenPosition] = [:]
    private let log = logger(category: .input)
    private var debounceTimer: Timer?

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        loadLayout()
    }

    // MARK: - Zone Determination

    /// Returns the ControlZone for the given cursor position in global coordinates.
    func zone(for cursorPosition: CGPoint) -> ControlZone {
        guard let localScreen = NSScreen.main else { return .local }
        let localFrame = localScreen.frame

        for peer in BluetoothManager.shared.activePeers {
            guard let position = peerPositions[peer.id] else { continue }
            if isCursorCrossingEdge(cursorPosition,
                                    localFrame: localFrame,
                                    edge: position.edge) {
                return .peer(peer)
            }
        }
        return .local
    }

    /// Maps a local cursor position to normalized coordinates in a peer's screen space.
    /// Applies proportional Y-mapping for mismatched screen heights (Concern #11).
    func normalizedPosition(for cursorPosition: CGPoint,
                             on peer: PeerSession) -> (x: Float32, y: Float32) {
        guard let localScreen = NSScreen.main else { return (0, 0) }
        let lf = localScreen.frame

        guard let position = peerPositions[peer.id] else { return (0, 0) }
        switch position.edge {
        case .right, .left:
            let normY = Float32((cursorPosition.y - lf.minY) / lf.height)
            let normX: Float32 = position.edge == .right ? 0.0 : 1.0
            return (normX, max(0, min(1, normY)))
        case .above, .below:
            let normX = Float32((cursorPosition.x - lf.minX) / lf.width)
            let normY: Float32 = position.edge == .below ? 0.0 : 1.0
            return (max(0, min(1, normX)), normY)
        }
    }

    // MARK: - Layout Management

    func updateLayout(_ positions: [BeeID: ScreenPosition]) {
        peerPositions = positions
    }

    func removePeer(_ id: BeeID) {
        peerPositions.removeValue(forKey: id)
    }

    func reloadLayout() {
        loadLayout()
        log.info("ScreenZoneEngine: layout reloaded after display change")
    }

    // MARK: - Private

    private func isCursorCrossingEdge(_ cursor: CGPoint,
                                       localFrame: CGRect,
                                       edge: ScreenPosition.Edge) -> Bool {
        let threshold: CGFloat = 2
        switch edge {
        case .right:  return cursor.x >= localFrame.maxX - threshold
        case .left:   return cursor.x <= localFrame.minX + threshold
        case .above:  return cursor.y <= localFrame.minY + threshold
        case .below:  return cursor.y >= localFrame.maxY - threshold
        }
    }

    private func loadLayout() {
        let hiveName = UserDefaults.standard.string(forKey: "hive.name") ?? "default"
        if let data = UserDefaults.standard.data(forKey: "hive.layout.\(hiveName)"),
           let saved = try? JSONDecoder().decode([BeeID: ScreenPosition].self, from: data) {
            peerPositions = saved
        }
    }

    func saveLayout() {
        let hiveName = UserDefaults.standard.string(forKey: "hive.name") ?? "default"
        if let data = try? JSONEncoder().encode(peerPositions) {
            UserDefaults.standard.set(data, forKey: "hive.layout.\(hiveName)")
        }
    }

    @objc private func screensChanged() {
        debounceTimer?.invalidate()
        debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            self?.reloadLayout()
        }
    }
}
