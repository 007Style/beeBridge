import Foundation
import Combine

// MARK: - HiveStatus

/// Drives the status bar icon colour.
enum HiveStatus: Equatable {
    case disconnected                           // → red
    case connected(averageLatencyMs: Double)    // → green (<50ms) or yellow (≥50ms)

    var iconColor: StatusColor {
        switch self {
        case .disconnected:
            return .red
        case .connected(let ms) where ms < 50:
            return .green
        case .connected:
            return .yellow
        }
    }
}

enum StatusColor { case red, yellow, green }

// MARK: - PeerState

struct PeerState: Identifiable, Equatable {
    let id: BeeID
    var name: String
    var latencyMs: Double?
    var isConnected: Bool

    var statusColor: StatusColor {
        guard isConnected else { return .red }
        guard let ms = latencyMs else { return .green }
        return ms < 50 ? .green : .yellow
    }
}

// MARK: - AppState

/// Single source of truth for observable UI state.
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var hiveStatus: HiveStatus = .disconnected
    @Published var peers: [PeerState] = []
    @Published var transferProgress: Double? = nil
    @Published var accessibilityGranted: Bool = false

    private init() {}
}
