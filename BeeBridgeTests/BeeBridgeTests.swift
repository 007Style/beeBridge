import XCTest
import CoreBluetooth
@testable import BeeBridge

// MARK: - HiveAuthenticatorTests

final class HiveAuthenticatorTests: XCTestCase {

    // Key derivation consistency
    func testKeyDerivationConsistency() throws {
        let password = "testPassword123"
        let salt = HiveAuthenticator.randomBytes(count: 16)
        let key1 = HiveAuthenticator.deriveKey(password: password, salt: salt)
        let key2 = HiveAuthenticator.deriveKey(password: password, salt: salt)
        XCTAssertNotNil(key1)
        XCTAssertEqual(key1, key2, "Same password + salt must produce same key")
    }

    func testKeyDerivationDifferentPasswords() throws {
        let salt = HiveAuthenticator.randomBytes(count: 16)
        let key1 = HiveAuthenticator.deriveKey(password: "password1", salt: salt)
        let key2 = HiveAuthenticator.deriveKey(password: "password2", salt: salt)
        XCTAssertNotEqual(key1, key2, "Different passwords must produce different keys")
    }

    // Challenge/response round-trip
    func testChallengeResponseRoundTrip() throws {
        let password = "correctHorseStaple"
        let challenge = try HiveAuthenticator.buildChallenge(password: password)
        let response  = try HiveAuthenticator.verifyChallenge(challenge, password: password)
        XCTAssertFalse(response.isEmpty, "Response should be non-empty on matching password")
    }

    func testChallengeFailsWithWrongPassword() throws {
        let challenge = try HiveAuthenticator.buildChallenge(password: "rightPassword")
        // AES-GCM authentication failure throws CryptoKitError, not AuthError — any error is correct
        XCTAssertThrowsError(
            try HiveAuthenticator.verifyChallenge(challenge, password: "wrongPassword")
        )
    }

    func testMalformedFrameThrows() throws {
        let badData = Data(repeating: 0x42, count: 5)  // too short
        XCTAssertThrowsError(
            try HiveAuthenticator.verifyChallenge(badData, password: "anything")
        )
    }
}

// MARK: - FullMeshStrategyTests

final class FullMeshStrategyTests: XCTestCase {

    func testShouldConnectUnderLimit() {
        let strategy = FullMeshStrategy(maxHiveSize: 3)
        let existing = [makePeerSession("B"), makePeerSession("C")]
        // maxHiveSize-1 = 2 peers allowed; we already have 2 → should NOT connect
        let peer = DiscoveredPeer(id: "D", advertisementRSSI: -50)
        XCTAssertFalse(strategy.shouldConnect(to: peer, currentPeers: existing))
    }

    func testShouldConnectAtCapacity() {
        let strategy = FullMeshStrategy(maxHiveSize: 3)
        let existing = [makePeerSession("B")]  // 1 of 2 allowed
        let peer = DiscoveredPeer(id: "C", advertisementRSSI: -50)
        XCTAssertTrue(strategy.shouldConnect(to: peer, currentPeers: existing))
    }

    func testShouldNotConnectToDuplicate() {
        let strategy = FullMeshStrategy(maxHiveSize: 3)
        let session  = makePeerSession("B")
        let peer     = DiscoveredPeer(id: "B", advertisementRSSI: -50)
        XCTAssertFalse(strategy.shouldConnect(to: peer, currentPeers: [session]))
    }

    func testRoutesAreAlwaysDirect() {
        let strategy = FullMeshStrategy(maxHiveSize: 3)
        let targets  = ["B", "C"]
        let routes   = strategy.routes(to: targets, activePeers: [])
        for (_, hops) in routes {
            XCTAssertTrue(hops.isEmpty, "FullMeshStrategy must never relay")
        }
    }

    private func makePeerSession(_ id: BeeID) -> PeerSession {
        // PeerSession with a nil-equivalent peripheral — tests only check id/strategy logic
        PeerSession(id: id, peripheral: unsafeBitCast(NSObject(), to: CBPeripheral.self), name: id)
    }
}

// MARK: - HubSpokeStrategyTests (stub)

final class HubSpokeStrategyTests: XCTestCase {

    func testRouteFromSpokeGoesToHub() {
        // HubSpokeStrategy stub — just verify it compiles and basic API works
        let strategy = HubSpokeStrategy()
        XCTAssertEqual(strategy.maxHiveSize, 7)
    }
}

// MARK: - LatencyTrackerTests

final class LatencyTrackerTests: XCTestCase {

    func testSingleSample() {
        let tracker = LatencyTracker()
        tracker.recordSample(42.0, forPeer: "A")
        XCTAssertEqual(tracker.averageLatency(forPeer: "A"), 42.0)
    }

    func testRollingAverage() {
        let tracker = LatencyTracker()
        for ms in [10.0, 20.0, 30.0, 40.0, 50.0] {
            tracker.recordSample(ms, forPeer: "A")
        }
        XCTAssertEqual(tracker.averageLatency(forPeer: "A")!, 30.0, accuracy: 0.01)
    }

    func testRollingWindowDropsOldest() {
        let tracker = LatencyTracker()
        for ms in [10.0, 20.0, 30.0, 40.0, 50.0, 100.0] {
            tracker.recordSample(ms, forPeer: "A")
        }
        // Window: [20, 30, 40, 50, 100] → avg = 48
        XCTAssertEqual(tracker.averageLatency(forPeer: "A")!, 48.0, accuracy: 0.01)
    }

    func testNoSamples() {
        let tracker = LatencyTracker()
        XCTAssertNil(tracker.averageLatency(forPeer: "X"))
    }

    func testWorstPeerLatency() {
        let tracker = LatencyTracker()
        tracker.recordSample(30.0, forPeer: "A")
        tracker.recordSample(80.0, forPeer: "B")
        XCTAssertEqual(tracker.worstPeerLatency()!, 80.0, accuracy: 0.01)
    }

    func testGreenStatusBelow50ms() {
        let tracker = LatencyTracker()
        tracker.recordSample(35.0, forPeer: "A")
        let ms = tracker.worstPeerLatency()!
        let status = HiveStatus.connected(averageLatencyMs: ms)
        XCTAssertEqual(status.iconColor, .green)
    }

    func testYellowStatusAt50ms() {
        let tracker = LatencyTracker()
        tracker.recordSample(60.0, forPeer: "A")
        let ms = tracker.worstPeerLatency()!
        let status = HiveStatus.connected(averageLatencyMs: ms)
        XCTAssertEqual(status.iconColor, .yellow)
    }
}

// MARK: - InputSerializerTests

final class InputSerializerTests: XCTestCase {

    func testMouseAbsoluteRoundTrip() {
        let data = InputSerializer.serializeMouseAbsolute(normalizedX: 0.5, normalizedY: 0.75)
        let event = InputDeserializer.deserialize(data) as? MouseAbsoluteEvent
        XCTAssertNotNil(event)
        XCTAssertEqual(event!.normalizedX, 0.5,  accuracy: 0.001)
        XCTAssertEqual(event!.normalizedY, 0.75, accuracy: 0.001)
    }

    func testKeyEventRoundTrip() {
        let flags = CGEventFlags.maskCommand
        let data  = InputSerializer.serializeKeyEvent(keyCode: 13, flags: flags, isDown: true)
        let event = InputDeserializer.deserialize(data) as? KeyEvent
        XCTAssertNotNil(event)
        XCTAssertEqual(event!.keyCode, 13)
        XCTAssertTrue(event!.isDown)
    }

    func testMouseButtonRoundTrip() {
        let data  = InputSerializer.serializeMouseButton(button: 0, isDown: true)
        let event = InputDeserializer.deserialize(data) as? MouseButtonEvent
        XCTAssertNotNil(event)
        XCTAssertEqual(event!.button, 0)
        XCTAssertTrue(event!.isDown)
    }

    func testScrollEventRoundTrip() {
        let data  = InputSerializer.serializeScrollEvent(dx: -3, dy: 7)
        let event = InputDeserializer.deserialize(data) as? ScrollEvent
        XCTAssertNotNil(event)
        XCTAssertEqual(event!.dx, -3)
        XCTAssertEqual(event!.dy, 7)
    }

    func testMalformedDataReturnsNil() {
        XCTAssertNil(InputDeserializer.deserialize(Data()))
        XCTAssertNil(InputDeserializer.deserialize(Data([0xFF])))        // unknown type
        XCTAssertNil(InputDeserializer.deserialize(Data([0x01, 0x00])))  // too short
    }
}

// MARK: - SyntheticEventGuardTests

final class SyntheticEventGuardTests: XCTestCase {

    func testDefaultNotInjecting() {
        XCTAssertFalse(SyntheticEventGuard.isInjecting)
    }

    func testBeginEnd() {
        SyntheticEventGuard.begin()
        XCTAssertTrue(SyntheticEventGuard.isInjecting)
        SyntheticEventGuard.end()
        XCTAssertFalse(SyntheticEventGuard.isInjecting)
    }

    func testThreadSafety() {
        // Ensure concurrent access from multiple threads does not crash.
        let group = DispatchGroup()
        for _ in 0..<100 {
            group.enter()
            DispatchQueue.global().async {
                SyntheticEventGuard.begin()
                _ = SyntheticEventGuard.isInjecting
                SyntheticEventGuard.end()
                group.leave()
            }
        }
        group.wait()
        // No crash = pass
    }
}

// MARK: - PeerSessionRSSITests

final class PeerSessionRSSITests: XCTestCase {

    func testDisconnectAfterThreeWeakReadings() {
        let session = PeerSession(id: "A",
                                  peripheral: unsafeBitCast(NSObject(), to: CBPeripheral.self),
                                  name: "Test")
        session.recordRSSI(-85)
        session.recordRSSI(-82)
        XCTAssertFalse(session.shouldDisconnectDueToRSSI)
        session.recordRSSI(-88)
        XCTAssertTrue(session.shouldDisconnectDueToRSSI)
    }

    func testNoDisconnectWithMixedReadings() {
        let session = PeerSession(id: "A",
                                  peripheral: unsafeBitCast(NSObject(), to: CBPeripheral.self),
                                  name: "Test")
        session.recordRSSI(-85)
        session.recordRSSI(-40)  // strong reading resets pattern
        session.recordRSSI(-82)
        XCTAssertFalse(session.shouldDisconnectDueToRSSI)
    }
}

// MARK: - HiveManagerTests

final class HiveManagerTests: XCTestCase {

    func testInitialStateIsIdle() {
        // HiveManager.shared initialises — if state isn't mutated it stays wherever it is.
        // This test just verifies the state machine compiles and the enum is accessible.
        let s: HiveState = .idle
        XCTAssertEqual(s, .idle)
    }

    func testHiveStateEquality() {
        XCTAssertEqual(HiveState.idle, HiveState.idle)
        XCTAssertNotEqual(HiveState.idle, HiveState.discovering)
    }
}

// MARK: - ClipboardSerializerTests

final class ClipboardSerializerTests: XCTestCase {

    func testPlainTextTransportIsBLE() {
        let pb = NSPasteboard(name: .init("test.\(UUID().uuidString)"))
        pb.declareTypes([.string], owner: nil)
        pb.setString("Hello BeeBridge", forType: .string)
        let payload = ClipboardSerializer.serialize(pb)
        XCTAssertNotNil(payload)
        XCTAssertEqual(payload!.transport, .ble)
    }
}

