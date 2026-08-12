import Foundation
import CoreBluetooth

// MARK: - PeerSession

/// Represents one authenticated peer Bee in the Hive.
/// Holds the CoreBluetooth peripheral reference, peer metadata, and RSSI history.
final class PeerSession: Identifiable {

    let id: BeeID
    let peripheral: CBPeripheral
    var name: String
    /// Screen dimensions in points (not pixels). Set from MetadataCharacteristic on connect.
    var screenSize: CGSize = .zero
    /// Discovered characteristics keyed by UUID.
    var characteristics: [CBUUID: CBCharacteristic] = [:]

    // RSSI tracking for proximity-based disconnect
    private(set) var rssiHistory: [Int] = []
    private let rssiWindowSize = 3
    private let rssiDisconnectThreshold = -80

    init(id: BeeID, peripheral: CBPeripheral, name: String) {
        self.id = id
        self.peripheral = peripheral
        self.name = name
    }

    // MARK: RSSI

    /// Record a new RSSI reading. Returns true if the peer should be considered out of range.
    @discardableResult
    func recordRSSI(_ rssi: Int) -> Bool {
        rssiHistory.append(rssi)
        if rssiHistory.count > rssiWindowSize {
            rssiHistory.removeFirst()
        }
        return shouldDisconnectDueToRSSI
    }

    var shouldDisconnectDueToRSSI: Bool {
        guard rssiHistory.count >= rssiWindowSize else { return false }
        return rssiHistory.allSatisfy { $0 < rssiDisconnectThreshold }
    }
}

extension PeerSession: Equatable {
    static func == (lhs: PeerSession, rhs: PeerSession) -> Bool { lhs.id == rhs.id }
}

extension PeerSession: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
