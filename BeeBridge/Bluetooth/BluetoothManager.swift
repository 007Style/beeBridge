import Foundation
import AppKit
import CoreBluetooth
import Combine

// MARK: - BluetoothManager

/// Owns both CBCentralManager (scanner) and CBPeripheralManager (advertiser) simultaneously.
/// All topology decisions are routed through the active PeerConnectionStrategy.
///
/// After Sub-Task 3 this class is fleshed out with full handshake logic, RSSI polling,
/// and latency pings. This file provides the complete structural skeleton.
final class BluetoothManager: NSObject {
    static let shared = BluetoothManager()

    // MARK: - Strategy (topology decisions)
    var strategy: PeerConnectionStrategy = FullMeshStrategy()

    // MARK: - CoreBluetooth
    private var central: CBCentralManager!
    private var peripheral: CBPeripheralManager!

    /// Authenticated, active peer sessions.
    private(set) var activePeers: [PeerSession] = []

    // MARK: - Peripheral-side GATT service
    private var hidService: CBMutableService?

    // MARK: - Delegates and internal queues
    private let bleQueue = DispatchQueue(label: "com.beebridge.ble", qos: .userInteractive)

    private let log = logger(category: .bluetooth)
    let latencyTracker = LatencyTracker()

    private override init() {
        super.init()
        central    = CBCentralManager(delegate: self, queue: bleQueue,
                                      options: [CBCentralManagerOptionShowPowerAlertKey: true])
        peripheral = CBPeripheralManager(delegate: self, queue: bleQueue)
        registerWakeNotification()
    }

    // MARK: - Public Interface

    func startAdvertising() {
        guard peripheral.state == .poweredOn else { return }
        setupGATTService()
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [GATTConstants.beeBridgeService]
        ])
        log.info("Started advertising BeeBridge GATT service")
    }

    func startScanning() {
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(
            withServices: [GATTConstants.beeBridgeService],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        log.info("Started scanning for Hive peers")
    }

    func stopScanning() {
        central.stopScan()
    }

    /// Send a HID packet to one or more targets, routing through the active strategy.
    func sendHIDPacket(to targets: [BeeID], data: Data) {
        let routes = strategy.routes(to: targets, activePeers: activePeers)
        for (targetID, hopList) in routes {
            if hopList.isEmpty {
                // Direct send
                sendDirect(data: data, to: targetID,
                           characteristic: GATTConstants.hidCharacteristic)
            } else {
                // Relay path — exists in V1 code but never fires (FullMeshStrategy always returns [])
                if let firstHop = hopList.first {
                    sendDirect(data: data, to: firstHop,
                               characteristic: GATTConstants.hidCharacteristic)
                }
            }
        }
    }

    /// Send a clipboard chunk to all active peers.
    func sendClipboardChunk(_ data: Data) {
        let targets = activePeers.map { $0.id }
        let routes  = strategy.routes(to: targets, activePeers: activePeers)
        for (targetID, hopList) in routes {
            let destination = hopList.isEmpty ? targetID : (hopList.first ?? targetID)
            sendDirect(data: data, to: destination,
                       characteristic: GATTConstants.clipboardCharacteristic)
        }
    }

    // MARK: - Private: Send

    private func sendDirect(data: Data, to peerID: BeeID, characteristic: CBUUID) {
        guard let session = activePeers.first(where: { $0.id == peerID }),
              let char = session.characteristics[characteristic] else { return }
        session.peripheral.writeValue(data, for: char, type: .withoutResponse)
    }

    // MARK: - Private: GATT Service Setup (Peripheral role)

    private func setupGATTService() {
        let service = CBMutableService(type: GATTConstants.beeBridgeService, primary: true)

        let authChar = CBMutableCharacteristic(
            type: GATTConstants.authCharacteristic,
            properties: [.write, .notify],
            value: nil, permissions: [.writeable, .readable])

        let hidChar = CBMutableCharacteristic(
            type: GATTConstants.hidCharacteristic,
            properties: [.notify],
            value: nil, permissions: [.readable])

        let clipChar = CBMutableCharacteristic(
            type: GATTConstants.clipboardCharacteristic,
            properties: [.writeWithoutResponse],
            value: nil, permissions: [.writeable])

        let metaChar = CBMutableCharacteristic(
            type: GATTConstants.metadataCharacteristic,
            properties: [.read],
            value: makeMetadataPayload(), permissions: [.readable])

        let pingChar = CBMutableCharacteristic(
            type: GATTConstants.latencyPingCharacteristic,
            properties: [.write, .notify],
            value: nil, permissions: [.writeable, .readable])

        service.characteristics = [authChar, hidChar, clipChar, metaChar, pingChar]
        hidService = service
        peripheral.add(service)
    }

    private func makeMetadataPayload() -> Data {
        // Format: [hostname (UTF-8, null-terminated)][Float32 width][Float32 height]
        var data = Data()
        let hostname = ProcessInfo.processInfo.hostName
        let hostnameData = hostname.data(using: .utf8)!
        data.append(hostnameData)
        data.append(0) // null terminator
        var w = Float32(NSScreen.main?.frame.width  ?? 0)
        var h = Float32(NSScreen.main?.frame.height ?? 0)
        withUnsafeBytes(of: &w) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &h) { data.append(contentsOf: $0) }
        return data
    }

    // MARK: - Sleep/Wake handling

    private func registerWakeNotification() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func didWake() {
        log.info("System woke — reinitializing BLE stack")
        // Fix: CBPeripheralManager fails to resume after sleep on Sonoma 14.0–14.1 (Concern #5)
        peripheral = CBPeripheralManager(delegate: self, queue: bleQueue)
        // Fix: BLE scan delayed 1–3s after unlock (Concern #14)
        bleQueue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.central.stopScan()
            self?.startScanning()
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            log.info("Central powered on — starting scan")
            startScanning()
        } else {
            log.warning("Central state changed: \(central.state.rawValue)")
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let peerID = peripheral.identifier.uuidString
        let discovered = DiscoveredPeer(id: peerID, advertisementRSSI: RSSI.intValue)
        guard strategy.shouldConnect(to: discovered, currentPeers: activePeers) else { return }
        log.debug("Discovered peer \(peerID) RSSI=\(RSSI) — initiating connection")
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager,
                        didConnect peripheral: CBPeripheral) {
        log.info("Connected to \(peripheral.identifier) — discovering services")
        peripheral.delegate = self
        peripheral.discoverServices([GATTConstants.beeBridgeService])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        log.error("Failed to connect to \(peripheral.identifier): \(error?.localizedDescription ?? "unknown")")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        let peerID = peripheral.identifier.uuidString
        log.info("Disconnected from \(peerID) — will rescan")
        removePeer(peerID)
        // Immediate rescan to reconnect (Concern #14 handled in didWake for post-sleep)
        startScanning()
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothManager: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(
            where: { $0.uuid == GATTConstants.beeBridgeService }) else { return }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        let peerID = peripheral.identifier.uuidString
        guard let chars = service.characteristics else { return }

        var charMap: [CBUUID: CBCharacteristic] = [:]
        for char in chars {
            charMap[char.uuid] = char
            // Subscribe to notifications where applicable
            if char.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: char)
            }
        }
        // Create or update peer session
        if activePeers.first(where: { $0.id == peerID }) == nil {
            let session = PeerSession(id: peerID, peripheral: peripheral,
                                      name: peripheral.name ?? "Unknown Bee")
            session.characteristics = charMap
            activePeers.append(session)
        }
        // Kick off authentication
        startAuth(for: peerID)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard let data = characteristic.value else { return }
        let peerID = peripheral.identifier.uuidString

        switch characteristic.uuid {
        case GATTConstants.hidCharacteristic:
            // Decode and inject input events (Sub-Task 5)
            InputInjector.shared.receive(data)

        case GATTConstants.latencyPingCharacteristic:
            // Echo back for RTT measurement
            handleLatencyPong(data: data, from: peerID)

        case GATTConstants.authCharacteristic:
            // Auth response from peripheral
            handleAuthResponse(data: data, from: peerID)

        case GATTConstants.clipboardCharacteristic:
            // Clipboard chunk received
            ClipboardSyncManager.shared.receiveChunk(data, from: peerID)

        default:
            break
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didReadRSSI RSSI: NSNumber,
                    error: Error?) {
        let peerID = peripheral.identifier.uuidString
        guard let session = activePeers.first(where: { $0.id == peerID }) else { return }
        if session.recordRSSI(RSSI.intValue) {
            log.warning("Peer \(peerID) RSSI consistently below threshold — disconnecting")
            central.cancelPeripheralConnection(peripheral)
        }
    }
}

// MARK: - CBPeripheralManagerDelegate

extension BluetoothManager: CBPeripheralManagerDelegate {

    func peripheralManagerDidUpdateState(_ manager: CBPeripheralManager) {
        if manager.state == .poweredOn {
            log.info("PeripheralManager powered on — starting advertising")
            startAdvertising()
        } else {
            log.warning("PeripheralManager state: \(manager.state.rawValue)")
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager,
                           didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            guard let data = request.value else { continue }
            switch request.characteristic.uuid {
            case GATTConstants.authCharacteristic:
                handleIncomingAuthChallenge(data: data, central: request.central)
            case GATTConstants.clipboardCharacteristic:
                ClipboardSyncManager.shared.receiveChunk(data, from: request.central.identifier.uuidString)
            case GATTConstants.latencyPingCharacteristic:
                // Echo back immediately for RTT measurement
                peripheral.respond(to: request, withResult: .success)
                sendLatencyEcho(data: data, toCentral: request.central)
                return
            default:
                break
            }
            peripheral.respond(to: request, withResult: .success)
        }
    }
}

// MARK: - Auth internals (stubs wired to HiveAuthenticator)

extension BluetoothManager {

    private func startAuth(for peerID: BeeID) {
        guard let session = activePeers.first(where: { $0.id == peerID }),
              let authChar = session.characteristics[GATTConstants.authCharacteristic] else { return }
        let password = KeychainHelper.shared.loadHivePassword() ?? ""
        do {
            let challenge = try HiveAuthenticator.buildChallenge(password: password)
            session.peripheral.writeValue(challenge, for: authChar, type: .withResponse)
        } catch {
            log.error("Auth challenge build failed: \(error.localizedDescription)")
            central.cancelPeripheralConnection(session.peripheral)
        }
    }

    private func handleAuthResponse(data: Data, from peerID: BeeID) {
        let password = KeychainHelper.shared.loadHivePassword() ?? ""
        do {
            let ok = try HiveAuthenticator.verifyResponse(data, originalNonce: Data(), password: password)
            if ok {
                log.info("Auth succeeded for peer \(peerID)")
                readMetadata(from: peerID)
                scheduleRSSIPolling(for: peerID)
                scheduleLatencyPings(for: peerID)
                HiveManager.shared.peerAuthenticated(peerID)
            } else {
                throw AuthError.badPassword
            }
        } catch {
            log.error("Auth failed for peer \(peerID): \(error.localizedDescription)")
            if let session = activePeers.first(where: { $0.id == peerID }) {
                central.cancelPeripheralConnection(session.peripheral)
            }
            removePeer(peerID)
        }
    }

    private func handleIncomingAuthChallenge(data: Data, central: CBCentral) {
        let password = KeychainHelper.shared.loadHivePassword() ?? ""
        do {
            let response = try HiveAuthenticator.verifyChallenge(data, password: password)
            // TODO: write response back via notify on authCharacteristic
            log.debug("Sending auth response to \(central.identifier)")
            _ = response // will be sent via notifyValue in full implementation
        } catch {
            log.error("Incoming auth challenge failed: \(error.localizedDescription)")
        }
    }

    private func readMetadata(from peerID: BeeID) {
        guard let session = activePeers.first(where: { $0.id == peerID }),
              let metaChar = session.characteristics[GATTConstants.metadataCharacteristic] else { return }
        session.peripheral.readValue(for: metaChar)
    }

    private func scheduleRSSIPolling(for peerID: BeeID) {
        bleQueue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self,
                  let session = self.activePeers.first(where: { $0.id == peerID }) else { return }
            session.peripheral.readRSSI()
            self.scheduleRSSIPolling(for: peerID)
        }
    }

    private func scheduleLatencyPings(for peerID: BeeID) {
        bleQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self,
                  let session = self.activePeers.first(where: { $0.id == peerID }),
                  let pingChar = session.characteristics[GATTConstants.latencyPingCharacteristic] else { return }
            var ts = DispatchTime.now().uptimeNanoseconds
            var data = Data(count: 9)
            data[0] = 0x05
            withUnsafeBytes(of: &ts) { data.replaceSubrange(1..<9, with: $0) }
            session.peripheral.writeValue(data, for: pingChar, type: .withoutResponse)
            self.scheduleLatencyPings(for: peerID)
        }
    }

    private func handleLatencyPong(data: Data, from peerID: BeeID) {
        guard data.count >= 9, data[0] == 0x05 else { return }
        let sentNs = data[1..<9].withUnsafeBytes { $0.load(as: UInt64.self) }
        let nowNs  = DispatchTime.now().uptimeNanoseconds
        let ms     = Double(nowNs - sentNs) / 1_000_000
        latencyTracker.recordSample(ms, forPeer: peerID)
        log.debug("Latency to \(peerID): \(String(format: "%.1f", ms))ms")
    }

    private func sendLatencyEcho(data: Data, toCentral central: CBCentral) {
        // In a full implementation: notify the latencyPingCharacteristic with the echoed data
        log.debug("Echoing latency ping back to \(central.identifier)")
    }

    private func removePeer(_ peerID: BeeID) {
        activePeers.removeAll { $0.id == peerID }
        latencyTracker.removePeer(peerID)
        HiveManager.shared.peerDisconnected(peerID)
    }
}
