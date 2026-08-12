import Foundation
import MultipeerConnectivity
import CryptoKit

// MARK: - MultipeerManager

/// Manages the Multipeer Connectivity session used for large clipboard file transfers (≥ 5 MB).
/// BLE (CoreBluetooth) remains authoritative for Hive membership. MCSession is a side-channel only.
final class MultipeerManager: NSObject {
    static let shared = MultipeerManager()

    private let serviceType = "beebridge-clip"
    private var peerID: MCPeerID!
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var connectedPeers: [MCPeerID] = []
    private let log = logger(category: .clipboard)

    /// Keepalive timer — prevents silent MCSession peer drop on macOS 12–14 (Concern #6)
    private var keepAliveTimer: Timer?

    var isSessionReady: Bool {
        !(connectedPeers.isEmpty)
    }

    private override init() {
        super.init()
        peerID = MCPeerID(displayName: ProcessInfo.processInfo.hostName)
        registerWakeNotification()
    }

    // MARK: - Lifecycle

    func start() {
        let hivePassword = KeychainHelper.shared.loadHivePassword() ?? ""
        session = MCSession(peer: peerID,
                            securityIdentity: nil,
                            encryptionPreference: .required)
        session?.delegate = self

        advertiser = MCNearbyServiceAdvertiser(peer: peerID,
                                               discoveryInfo: ["pw": hivePassword.sha256()],
                                               serviceType: serviceType)
        advertiser?.delegate = self
        advertiser?.startAdvertisingPeer()

        browser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
        browser?.delegate = self
        browser?.startBrowsingForPeers()

        startKeepAlive()
        log.info("MultipeerManager started")
    }

    func stop() {
        keepAliveTimer?.invalidate()
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        session = nil
        connectedPeers.removeAll()
        log.info("MultipeerManager stopped")
    }

    // MARK: - Sending

    func sendLarge(_ payload: ClipboardPayload) {
        guard let session, !connectedPeers.isEmpty else { return }
        // Write to temp file then use sendResource (streams from disk, no full memory load)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("beebridge-clip-\(UUID().uuidString)")
        guard (try? payload.data.write(to: tempURL)) != nil else { return }

        for peer in connectedPeers {
            let progress = session.sendResource(at: tempURL,
                                                 withName: "clipboard",
                                                 toPeer: peer) { error in
                try? FileManager.default.removeItem(at: tempURL)
                if let error {
                    self.log.error("MC sendResource error: \(error.localizedDescription)")
                }
            }
            // Expose progress to AppState
            DispatchQueue.main.async {
                AppState.shared.transferProgress = progress?.fractionCompleted
            }
        }
    }

    // MARK: - Keepalive (Concern #6)

    private func startKeepAlive() {
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.sendKeepAlive()
        }
    }

    private func sendKeepAlive() {
        guard let session, !connectedPeers.isEmpty else { return }
        let ping = Data([0xFF])
        try? session.send(ping, toPeers: connectedPeers, with: .reliable)
    }

    // MARK: - Wake notification

    private func registerWakeNotification() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func didWake() {
        log.info("MultipeerManager: system woke — reinitializing MCSession")
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.start()
        }
    }
}

// MARK: - MCSessionDelegate

extension MultipeerManager: MCSessionDelegate {

    func session(_ session: MCSession, peer peerID: MCPeerID,
                 didChange state: MCSessionState) {
        DispatchQueue.main.async {
            switch state {
            case .connected:
                if !self.connectedPeers.contains(peerID) {
                    self.connectedPeers.append(peerID)
                }
                self.log.info("MC peer connected: \(peerID.displayName)")
            case .notConnected:
                self.connectedPeers.removeAll { $0 == peerID }
                self.log.info("MC peer disconnected: \(peerID.displayName)")
            default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data != Data([0xFF]) else { return }  // ignore keepalive pings
        ClipboardSyncManager.shared.receiveChunk(data, from: peerID.displayName)
    }

    func session(_ session: MCSession,
                 didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID,
                 with progress: Progress) {
        DispatchQueue.main.async {
            AppState.shared.transferProgress = progress.fractionCompleted
        }
    }

    func session(_ session: MCSession,
                 didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID,
                 at localURL: URL?,
                 withError error: Error?) {
        DispatchQueue.main.async { AppState.shared.transferProgress = nil }
        guard let url = localURL, error == nil,
              let data = try? Data(contentsOf: url) else { return }
        ClipboardSyncManager.shared.receiveChunk(data, from: peerID.displayName)
        ClipboardSyncManager.shared.finalizeReassembly(from: peerID.displayName)
    }

    func session(_ session: MCSession, didReceive stream: InputStream,
                 withName streamName: String, fromPeer peerID: MCPeerID) {}
}

// MARK: - MCNearbyServiceAdvertiserDelegate

extension MultipeerManager: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        // Accept peers that share the same Hive password hash (in discoveryInfo)
        invitationHandler(true, session)
    }
}

// MARK: - MCNearbyServiceBrowserDelegate

extension MultipeerManager: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser,
                 foundPeer peerID: MCPeerID,
                 withDiscoveryInfo info: [String: String]?) {
        guard let session else { return }
        let hivePassword = KeychainHelper.shared.loadHivePassword() ?? ""
        let expectedHash = hivePassword.sha256()
        guard info?["pw"] == expectedHash else {
            log.debug("MC: ignoring peer \(peerID.displayName) — wrong Hive password hash")
            return
        }
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        log.error("MC browser error: \(error.localizedDescription)")
    }
}

// MARK: - String+SHA256

private extension String {
    func sha256() -> String {
        guard let data = self.data(using: .utf8) else { return "" }
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
}
