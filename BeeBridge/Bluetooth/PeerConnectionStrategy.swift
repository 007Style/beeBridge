import Foundation

// MARK: - BeeID

/// Stable machine identity derived from IOKit `IOPlatformUUID`.
/// Persists across reboots and app reinstalls. Unique per physical Mac.
typealias BeeID = String

// MARK: - PeerConnectionStrategy

/// Encapsulates all BLE connection topology decisions.
/// HID capture, injection, clipboard, and hive lifecycle code are topology-unaware —
/// they call through this protocol for every connect/route decision.
protocol PeerConnectionStrategy {

    /// Should this Bee initiate a connection to the discovered peer?
    func shouldConnect(to peer: DiscoveredPeer, currentPeers: [PeerSession]) -> Bool

    /// Return the send route for each target BeeID.
    /// Empty hop list = send direct. Non-empty = relay through listed Bee IDs in order.
    /// In V1 (FullMeshStrategy) this always returns empty hop lists.
    func routes(to targets: [BeeID], activePeers: [PeerSession]) -> [BeeID: [BeeID]]

    /// Hard cap on Hive size for this topology strategy.
    var maxHiveSize: Int { get }
}

// MARK: - DiscoveredPeer (lightweight struct for strategy decisions)

struct DiscoveredPeer {
    let id: BeeID
    let advertisementRSSI: Int
}

// MARK: - FullMeshStrategy

/// Active V1 strategy: every Bee connects directly to every other Bee.
/// Zero relay hops at any Hive size ≤ maxHiveSize.
final class FullMeshStrategy: PeerConnectionStrategy {

    let maxHiveSize: Int

    /// - Parameter maxHiveSize: User-configurable 2–5. Defaults to 3.
    init(maxHiveSize: Int = 3) {
        self.maxHiveSize = max(2, min(5, maxHiveSize))
    }

    func shouldConnect(to peer: DiscoveredPeer, currentPeers: [PeerSession]) -> Bool {
        // Allow connection if we haven't yet reached maxHiveSize - 1 outbound peers
        let alreadyConnected = currentPeers.contains { $0.id == peer.id }
        return !alreadyConnected && currentPeers.count < maxHiveSize - 1
    }

    func routes(to targets: [BeeID], activePeers: [PeerSession]) -> [BeeID: [BeeID]] {
        // Full mesh: every target is a direct connection — no relay ever
        var result: [BeeID: [BeeID]] = [:]
        for target in targets {
            result[target] = []   // empty hop list = direct
        }
        return result
    }
}

// MARK: - HubSpokeStrategy (stub — NEVER selected in V1)

/// Hub-and-Spoke topology stub.
/// Compiles and passes unit tests but is never returned by selectStrategy() in V1.
/// Reserved for a future 6+ Bee release. Hub = Bee with lexicographically lowest BeeID.
final class HubSpokeStrategy: PeerConnectionStrategy {

    let maxHiveSize: Int = 7

    func shouldConnect(to peer: DiscoveredPeer, currentPeers: [PeerSession]) -> Bool {
        let myID = BeeIdentity.current
        let isHub = currentPeers.allSatisfy { $0.id >= myID } && myID <= peer.id
        if isHub {
            return currentPeers.count < maxHiveSize - 1
        } else {
            // Spoke only connects to hub (lowest known BeeID)
            let hubID = ([peer.id] + currentPeers.map { $0.id }).min()!
            return peer.id == hubID && !currentPeers.contains { $0.id == hubID }
        }
    }

    func routes(to targets: [BeeID], activePeers: [PeerSession]) -> [BeeID: [BeeID]] {
        let myID = BeeIdentity.current
        let allIDs = activePeers.map { $0.id } + [myID]
        let hubID = allIDs.min()!
        let amHub = myID == hubID
        var result: [BeeID: [BeeID]] = [:]
        for target in targets {
            if amHub || target == hubID {
                result[target] = []        // hub sends direct; spoke→hub is direct
            } else {
                result[target] = [hubID]   // spoke routes non-hub targets through hub
            }
        }
        return result
    }
}

// MARK: - Strategy selector

/// Returns the correct strategy for V1: always FullMesh.
/// Future: add `if maxBees > 5 { return HubSpokeStrategy() }` here.
func selectStrategy(maxBees: Int) -> PeerConnectionStrategy {
    return FullMeshStrategy(maxHiveSize: maxBees)
}
