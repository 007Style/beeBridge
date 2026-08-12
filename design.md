# BeeBridge — Technical Design Document

> **Status:** Phase 1 in development. Phase 2 (DriverKit) gated behind Phase 1 beta validation.

---

## Table of Contents

1. [Application Overview](#1-application-overview)
2. [Architecture Diagram](#2-architecture-diagram)
3. [BLE Topology](#3-ble-topology)
4. [Transport Layer](#4-transport-layer)
5. [Project Structure](#5-project-structure)
6. [Module Breakdown](#6-module-breakdown)
   - [App](#61-app)
   - [Bluetooth](#62-bluetooth)
   - [HID](#63-hid)
   - [Clipboard](#64-clipboard)
   - [Hive](#65-hive)
   - [UI](#66-ui)
   - [Logging](#67-logging)
7. [Key Data Types](#7-key-data-types)
8. [GATT Service & Characteristics](#8-gatt-service--characteristics)
9. [Authentication Protocol](#9-authentication-protocol)
10. [Input Packet Format](#10-input-packet-format)
11. [Screen Layout & Edge Mapping](#11-screen-layout--edge-mapping)
12. [Status Indicator Logic](#12-status-indicator-logic)
13. [Clipboard Transport Decision Tree](#13-clipboard-transport-decision-tree)
14. [Hive State Machine](#14-hive-state-machine)
15. [PeerConnectionStrategy Abstraction](#15-peerconnectionstrategy-abstraction)
16. [Known Constraints & Mitigations](#16-known-constraints--mitigations)
17. [Phase Gates](#17-phase-gates)
18. [Build & Distribution](#18-build--distribution)

---

## 1. Application Overview

**BeeBridge** is a macOS-only Bluetooth KVM (keyboard and mouse sharing) application. Up to **5 Macs** (called **Bees**) in a named, password-protected group (called a **Hive**) share keyboard and mouse input across their screens. When the cursor moves past the edge of one screen it continues on the next Mac — keyboard input follows mouse focus. Rich clipboard sharing (text, images, files) is included.

BeeBridge runs as a **menu bar agent** (no Dock icon), launches at login, and operates with **no internet connection, no router, and no cloud service** — entirely proximity-based peer-to-peer.

**Phase 1** ships with user-space input injection (`CGEventPost`). Lock screen support is **Phase 2** only, gated behind a working Phase 1 beta and Apple Developer Program purchase.

---

## 2. Architecture Diagram

```
Mac A (active control)                         Mac B (receives input)
┌──────────────────────────────────────┐       ┌──────────────────────────────────────┐
│ BeeBridge.app (menu bar agent)       │       │ BeeBridge.app (menu bar agent)       │
│  ├─ BLE Central + Peripheral         │◄─BLE─►│  ├─ BLE Central + Peripheral         │
│  ├─ MCSession (Wi-Fi Direct / AWDL)  │◄─MC──►│  ├─ MCSession (Wi-Fi Direct / AWDL)  │
│  ├─ CGEventTap (capture)             │       │  ├─ CGEventPost (inject, Phase 1)     │
│  ├─ ScreenZoneEngine                 │       │  ├─ DriverKit HID .dext (Phase 2)     │
│  └─ NSPasteboard sync                │       │  └─ NSPasteboard sync                 │
└──────────────────────────────────────┘       └──────────────────────────────────────┘
                                      ▲
                             (same topology for Mac C … Mac E)

BLE  = keyboard/mouse events + clipboard payloads < 5 MB
MC   = Multipeer Connectivity for clipboard files ≥ 5 MB (50–200 Mbps)
```

---

## 3. BLE Topology

**Full Mesh — the only active topology in V1.**

Every Bee is simultaneously a `CBCentralManager` (connects out) and a `CBPeripheralManager` (accepts connections in). Every Bee has a direct BLE link to every other Bee — zero relay hops at any Hive size.

```
N=3  (default — best latency)         N=5  (max — functional)

  Bee A ←──────→ Bee B                  Bee A ←──→ Bee B
    │                │                    │  ╲    ╱  │
    └──── Bee C ─────┘                  Bee E  ╲╱  Bee C
                                             ╲  Bee D  ╱
                                              └────────┘

  4 logical conns/Bee  (2C+2P)           8 logical conns/Bee  (4C+4P)
  ~40% BLE firmware budget               ~80% BLE firmware budget
  ~35–50ms latency  🟢 GREEN              ~50–80ms latency  🟡 MAY SHOW YELLOW
```

| Hive Size | Logical Conns/Bee | BLE Budget | Expected Latency | Status Colour |
|-----------|-------------------|------------|------------------|---------------|
| 2 | 2 | ~20% | ~35–50ms | 🟢 |
| 3 (default) | 4 | ~40% | ~35–50ms | 🟢 |
| 4 | 6 | ~60% | ~45–65ms | 🟢 likely |
| 5 (max) | 8 | ~80% | ~50–80ms | 🟡 may show |

`HubSpokeStrategy` is compiled and unit-tested but **never selected** in V1. It is reserved for a future 6+ Bee release.

---

## 4. Transport Layer

| Transport | Technology | Use Case | Throughput | Requirement |
|-----------|-----------|----------|-----------|-------------|
| **BLE GATT** | `CoreBluetooth` | All HID events; clipboard < 5 MB | ~35–50ms RTT | No Wi-Fi needed |
| **Multipeer Connectivity** | `MultipeerConnectivity` | Clipboard files ≥ 5 MB | 50–200 Mbps | Wi-Fi radio **on** (not connected) |
| **BLE Fallback** | Chunked GATT writes | Large clipboard when Wi-Fi radio off | ~5–10 KB/s | Capped at 100 MB w/ confirmation |

- BLE link layer: **AES-CCM** (Bluetooth spec)
- BeeBridge app layer: **AES-GCM** (Hive password-derived, PBKDF2 100k iterations SHA-256)
- MCSession: **TLS** (`.required` encryption preference)
- `MCSession` is a side-channel only — Hive membership is always derived from BLE state, never from MCSession.

---

## 5. Project Structure

```
BeeBridge/
├── App/
│   ├── BeeBridgeApp.swift        — @main entry, NSApplicationDelegate
│   ├── AppDelegate.swift         — activation policy, invisible NSWindow, atexit handler
│   └── AppState.swift            — ObservableObject, single source of truth
│
├── Bluetooth/
│   ├── BluetoothManager.swift    — CBCentralManager + CBPeripheralManager, dual-role
│   ├── GATTConstants.swift       — all UUID constants
│   ├── HiveAuthenticator.swift   — AES-GCM challenge/response
│   ├── PeerSession.swift         — one authenticated peer connection
│   ├── PeerConnectionStrategy.swift — protocol + FullMeshStrategy + HubSpokeStrategy (stub)
│   └── LatencyTracker.swift      — rolling 5-sample window per peer
│
├── HID/
│   ├── InputCaptureManager.swift — CGEventTap, dedicated GCD queue
│   ├── EventTapWatchdog.swift    — 200ms watchdog, reinstalls tap
│   ├── InputSerializer.swift     — events → Data packets
│   ├── InputInjector.swift       — Data packets → CGEventPost
│   ├── InputDeserializer.swift   — inverse of InputSerializer
│   ├── SyntheticEventGuard.swift — thread-local flag prevents inject→capture loop
│   ├── ScreenZoneEngine.swift    — cursor zone detection + proportional edge mapping
│   └── DriverKitBridge.swift     — HIDEventDispatcher protocol stub (Phase 2 seam)
│
├── Clipboard/
│   ├── ClipboardMonitor.swift    — NSPasteboard change-count polling (200ms)
│   ├── ClipboardSerializer.swift — pasteboard → ClipboardPayload + transport hint
│   ├── ClipboardSyncManager.swift— routes payloads to BLE or Multipeer path
│   └── MultipeerManager.swift    — MCSession, MCNearbyServiceAdvertiser/Browser
│
├── Hive/
│   ├── HiveManager.swift         — Hive state machine, peer lifecycle
│   └── KeychainHelper.swift      — Hive password storage in Keychain
│
├── UI/
│   ├── StatusBarController.swift — NSStatusItem, NSMenu
│   ├── StatusIconRenderer.swift  — bee icon + colored status dot
│   ├── SettingsView.swift        — tabbed settings panel (SwiftUI)
│   ├── ScreenLayoutView.swift    — drag-and-drop screen arrangement canvas
│   ├── LogViewerView.swift       — log viewer with category filter chips
│   └── InstructionsView.swift    — usage guide, permissions, known limitations
│
└── Logging/
    ├── Logger.swift              — OSLog wrapper, subsystem com.beebridge.app
    └── LogStore.swift            — persists last 10,000 lines to ~/Library/Logs/BeeBridge/
```

**Xcode Targets:**

| Target | Type | Phase |
|--------|------|-------|
| `BeeBridge` | macOS App | Phase 1 |
| `BeeBridgeDriverKit` | DriverKit Extension (.dext) | Phase 2 (stub present) |
| `BeeBridgeTests` | Unit Test Bundle | Phase 1 |

---

## 6. Module Breakdown

### 6.1 App

- **`AppState`** (`ObservableObject`) — central reactive store:
  ```swift
  var hiveStatus: HiveStatus          // drives status icon
  var peers: [PeerState]              // per-peer name, latency, connected flag
  var transferProgress: Double?       // 0.0–1.0, nil when idle
  ```
- **`AppDelegate`** — sets `NSApp.activationPolicy = .accessory`; registers `atexit { CGAssociateMouseAndMouseCursorPosition(true) }`; creates invisible 0×0 `NSWindow` to keep app "active" for Multipeer Connectivity discovery.

### 6.2 Bluetooth

- **`BluetoothManager`** — owns both `CBCentral` and `CBPeripheral` roles. All connect/route decisions flow through the active `PeerConnectionStrategy`. On `NSWorkspaceDidWakeNotification`: tears down and reinitializes `CBPeripheralManager` (Sonoma 14.0–14.1 fix); forces scan stop+restart after 200ms (macOS 12–14 rescan delay fix).
- **`HiveAuthenticator`** — PBKDF2(password, randomSalt, 100_000, SHA256) → 256-bit key → AES-GCM challenge/response. Failed auth = immediate disconnect.
- **`PeerSession`** — holds `CBPeripheral`, peer hostname, `screenSize: CGSize` (in points), RSSI history, and `characteristics` map.
- **`LatencyTracker`** — rolling window of last 5 RTT samples per peer; publishes `worstPeerLatency()` to drive `HiveStatus`.

### 6.3 HID

- **`InputCaptureManager`** — CGEventTap at `kCGHIDEventTap`; callback runs on dedicated `DispatchQueue(label: "com.beebridge.hid", qos: .userInteractive)`. Checks `SyntheticEventGuard.isInjecting` first — if true, pass event through unchanged.
- **`EventTapWatchdog`** — 200ms `Timer`; if `lastEventTimestamp` gap > 200ms while Hive is active, calls `reinstallTap()`.
- **`ScreenZoneEngine`** — loads layout from `AppState`; re-loads on `NSApplication.didChangeScreensNotification` (300ms debounce). Returns `ControlZone.local` or `ControlZone.peer(PeerSession)` for any cursor position.
- **`InputInjector`** — all `CGEventPost` calls wrapped in `SyntheticEventGuard`. Denormalizes Float32 x,y → local screen points. Clamps to screen bounds.
- **`SyntheticEventGuard`** — thread-local `Bool` via `pthread_getspecific` / `pthread_setspecific`.

### 6.4 Clipboard

- **`ClipboardMonitor`** — 200ms `Timer` polling `NSPasteboard.general.changeCount`.
- **`ClipboardSyncManager`** — BLE path: chunked GATT writes ≤ MTU (`maximumWriteValueLength(for: .withoutResponse)`). Multipeer path: `MCSession.send` (< 500KB) or `MCSession.sendResource` (≥ 500KB, streams from disk).
- **`MultipeerManager`** — service type `"beebridge-clip"`. `MCSession` encryption `.required`. Keep-alive 1-byte ping every 30 seconds (fixes silent peer drop on macOS 12–14). Reinitializes on `NSWorkspaceDidWakeNotification`.

### 6.5 Hive

- **`HiveManager`** — state machine (see §14). Injects `FullMeshStrategy(maxHiveSize:)` into `BluetoothManager` at Hive setup. Fires `UNUserNotificationCenter` notifications on peer join/leave.
- **`KeychainHelper`** — `Security.framework` read/write; no sandbox entitlement needed (non-sandboxed app).

### 6.6 UI

- **`StatusBarController`** — `NSStatusBar.system.statusItem`. Builds `NSMenu` programmatically. Menu shows per-peer name + colored dot + latency ms.
- **`StatusIconRenderer`** — draws bee icon + 8px filled circle at bottom-right in `systemRed` / `systemYellow` / `systemGreen`.
- **`SettingsView`** — SwiftUI `TabView` with four tabs: General, Layout, Logs, Instructions.
  - **General**: Hive Name, SecureField (Keychain-backed), Launch at Login (`SMAppService`), Accessibility status + "Grant Access" button (opens System Settings).
  - **Layout**: `ScreenLayoutView` drag canvas.
  - **Logs**: `LogViewerView` with category filter chips.
  - **Instructions**: permissions walkthrough, known limitations, lock screen caveat.

### 6.7 Logging

- **`Logger`** — `OSLog.Logger(subsystem: "com.beebridge.app", category:)` — categories: `bluetooth`, `input`, `clipboard`, `hive`, `ui`, `latency`.
- **`LogStore`** — appends to `~/Library/Logs/BeeBridge/beebridge.log`; rotates when > 10,000 lines.

---

## 7. Key Data Types

```swift
// Hive membership status — drives the status icon colour
enum HiveStatus {
    case disconnected                          // → red
    case connected(averageLatencyMs: Double)   // → green (<50ms) or yellow (≥50ms)
}

// Per-peer state published to UI
struct PeerState: Identifiable {
    let id: BeeID          // IOPlatformUUID-derived, stable across reboots
    var name: String       // Mac hostname
    var latencyMs: Double? // nil until first ping round-trip
    var isConnected: Bool
}

// Clipboard routing
struct ClipboardPayload {
    enum Transport { case ble, multipeer }
    let type: NSPasteboard.PasteboardType
    let data: Data
    let sizeBytes: Int
    let transport: Transport   // ble if < 5 MB, multipeer otherwise
}

// Screen zone — result of ScreenZoneEngine query
enum ControlZone {
    case local
    case peer(PeerSession)
}

// BeeID — stable machine identity
typealias BeeID = String   // IOKit IOPlatformUUID value
```

---

## 8. GATT Service & Characteristics

| Name | UUID (placeholder) | Properties | Direction | Purpose |
|------|--------------------|-----------|-----------|---------|
| `BeeBridgeServiceUUID` | `BB000000-…` | — | — | Primary service |
| `AuthCharacteristicUUID` | `BB000001-…` | Write, Notify | Both | AES-GCM challenge/response |
| `HIDCharacteristicUUID` | `BB000002-…` | Notify | Peripheral→Central | Mouse/keyboard packets |
| `ClipboardCharacteristicUUID` | `BB000003-…` | WriteWithoutResponse | Central→Peripheral | Clipboard chunks |
| `MetadataCharacteristicUUID` | `BB000004-…` | Read | Peripheral | Hostname + screen size |
| `LatencyPingCharacteristicUUID` | `BB000005-…` | Write, Notify | Both | RTT measurement |

All UUIDs are 128-bit custom UUIDs generated once and hardcoded as constants in `GATTConstants.swift`.

---

## 9. Authentication Protocol

```
Central (scanner)                      Peripheral (advertiser)
     │                                       │
     │  ── connect ──────────────────────→   │
     │  ← discover characteristics ────────  │
     │                                       │
     │  [Central initiates auth]             │
     │  nonce₁ = random 12 bytes             │
     │  challenge = AES-GCM(key, nonce₁,     │
     │              data: "HELLO")           │
     │  ── write AuthChar: nonce₁‖challenge → │
     │                                       │  verify AES-GCM
     │                                       │  nonce₂ = random 12 bytes
     │                                       │  response = AES-GCM(key, nonce₂,
     │                                       │             data: "OK"‖nonce₁)
     │  ← notify AuthChar: nonce₂‖response ──│
     │                                       │
     │  verify response                      │
     │  ── read MetadataChar ───────────────→ │
     │  ← hostname‖screenWidth‖screenHeight ─│
     │                                       │
     │  [Hive connection active]             │

Key derivation: PBKDF2(password=HivePassword, salt=random16B, iterations=100_000, hmac=SHA256) → 32 bytes
Salt is transmitted in plaintext as part of the initial challenge frame.
Failed auth at any step → immediate disconnect, no retry for 5 seconds.
```

---

## 10. Input Packet Format

All packets are prefixed with a 1-byte type discriminator.

| Type | Byte 0 | Payload | Total |
|------|--------|---------|-------|
| Mouse absolute | `0x01` | `Float32 x` (LE) + `Float32 y` (LE) | 9 bytes |
| Mouse button | `0x02` | `button: UInt8` + `isDown: UInt8` | 3 bytes |
| Key event | `0x03` | `keyCode: UInt16` (LE) + `flags: UInt16` (LE) + `isDown: UInt8` | 6 bytes |
| Scroll event | `0x04` | `dx: Int16` (LE) + `dy: Int16` (LE) | 5 bytes |
| Latency ping | `0x05` | `timestamp: UInt64` (LE, nanoseconds) | 9 bytes |

Mouse coordinates are **normalized** (0.0–1.0) relative to the target peer's screen dimensions. The receiver denormalizes using its own `NSScreen.main?.frame`.

---

## 11. Screen Layout & Edge Mapping

The `ScreenLayoutView` drag canvas stores a `[PeerID: ScreenPosition]` dictionary in `UserDefaults` keyed by Hive name. Layout is restored on reconnect.

**Proportional Y-mapping at mismatched-height edges:**

```
Local screen: 2560×1440 pt      Peer screen: 1920×1080 pt
              (right edge)       (left edge)

 Cursor at y=720 on local (50% of 1440)
   → peer y = 0.50 × 1080 = 540

 Cursor at y=1400 on local (97.2% of 1440)
   → peer y = 0.972 × 1080 = 1050, clamped to 1080
```

When a peer disconnects, `ScreenZoneEngine` marks that peer's edges as **local boundaries** — the cursor will not cross them. When the peer reconnects, the edges become live again automatically.

Clamshell mode: the built-in display's absence from `NSScreen.screens` is detected by matching against the previously known local display list — it is **not** treated as a peer departure.

---

## 12. Status Indicator Logic

```
worstPeerLatency() from LatencyTracker
        │
        ├── nil or no peers connected
        │       → HiveStatus.disconnected  →  🔴 red dot
        │
        ├── < 50ms
        │       → HiveStatus.connected(avg)  →  🟢 green dot
        │
        └── ≥ 50ms
                → HiveStatus.connected(avg)  →  🟡 yellow dot

Rolling window: last 5 RTT samples per peer.
Latency ping: every 2 seconds via LatencyPingCharacteristicUUID.
RSSI threshold: -80 dBm for 3 consecutive reads → treat as disconnected.
```

---

## 13. Clipboard Transport Decision Tree

```
User copies something
        │
        ▼
ClipboardMonitor detects changeCount change
        │
        ▼
ClipboardSerializer reads NSPasteboard.general
        │
        ├── sizeBytes < 5,000,000
        │       → transport = .ble
        │       → chunk into ≤ MTU frames over ClipboardCharacteristicUUID
        │
        └── sizeBytes ≥ 5,000,000
                │
                ├── MCSession available (Wi-Fi radio on)
                │       → transport = .multipeer
                │       → MCSession.sendResource(at:withName:toPeer:)
                │       → progress shown in menu bar
                │
                └── MCSession unavailable (Wi-Fi radio off)
                        → show notification with estimated time
                        → BLE chunked fallback (cap: 100 MB, user confirmation required)
```

Receiver writes files to `~/Library/Caches/BeeBridge/Clipboard/`. File URL placed on `NSPasteboard` — user can paste in Finder.

---

## 14. Hive State Machine

```
          startDiscovery()
idle ──────────────────────→ discovering
                                  │
                          peer found + auth starts
                                  │
                                  ▼
                           authenticating(peer)
                                  │
                     ┌────────────┴────────────┐
                 auth fails                auth OK
                     │                         │
                     ▼                         ▼
                 discovering             hiveActive([peer])
                                              │
                              second peer joins/leaves
                                              │
                              ┌───────────────┴───────────────┐
                        peer disconnects               all peers gone
                              │                               │
                              ▼                               ▼
                       degraded([remaining])               idle
                              │
                        peer reconnects
                              │
                              ▼
                        hiveActive([peers])
```

Every state transition updates `AppState.hiveStatus` → triggers `StatusIconRenderer` → redraws menu bar icon.

---

## 15. PeerConnectionStrategy Abstraction

```swift
protocol PeerConnectionStrategy {
    /// Should this Bee initiate a connection to the discovered peer?
    func shouldConnect(to peer: DiscoveredPeer, currentPeers: [PeerSession]) -> Bool
    /// Return the send route for each target. Empty hop list = direct send.
    func routes(to targets: [BeeID], activePeers: [PeerSession]) -> [BeeID: [BeeID]]
    /// Hard cap on Hive size for this strategy.
    var maxHiveSize: Int { get }
}
```

| Strategy | shouldConnect | routes | maxHiveSize | Active in V1 |
|----------|--------------|--------|-------------|--------------|
| `FullMeshStrategy` | true for all authenticated peers up to limit | `[:]` (always direct) | 2–5 (user-configurable, default 3) | ✅ YES |
| `HubSpokeStrategy` | hub→all; spoke→hub only | spoke routes through hub | 7 | ❌ stub only |

`BluetoothManager` holds `var strategy: PeerConnectionStrategy = FullMeshStrategy()`. Every topology decision goes through it. Zero topology logic anywhere else in the codebase.

---

## 16. Known Constraints & Mitigations

| # | Concern | Severity | Mitigation |
|---|---------|----------|-----------|
| 1 | CGEventTap silently disabled after >100ms callback | 🔴 High | Dedicated GCD serial queue + `EventTapWatchdog` 200ms reinstall |
| 2 | CGEventTap infinite loop on inject→capture→inject | 🔴 High | `SyntheticEventGuard` thread-local flag in tap callback |
| 3 | Multipeer discovery stalls when app backgrounded | 🔴 High | Invisible `NSWindow` + wake notification reinitializes `MCSession` |
| 4 | Delta mouse coords → cumulative drift on packet loss | 🔴 High | Absolute normalized Float32 x,y coordinates only |
| 5 | `CBPeripheralManager` fails to resume after sleep (Sonoma 14.0–14.1) | 🟡 Medium | Reinitialize on `NSWorkspaceDidWakeNotification` |
| 6 | `MCSession` silently drops peers after inactivity (macOS 12–14) | 🟡 Medium | 30-second keep-alive ping |
| 7 | Display connect/disconnect needs debounce | 🟡 Medium | 300ms debounce on `didChangeScreensNotification` |
| 8 | Accessibility permission resets after major macOS upgrade | 🟡 Medium | `AXIsProcessTrustedWithOptions()` checked every launch |
| 9 | Missing `NSLocalNetworkUsageDescription` → silent MC failure | 🟡 Medium | Both plist keys present from Sub-Task 1 |
| 10 | Peer screen resolution needed for absolute coord math | 🟠 Design | Exchanged in auth metadata; stored in `PeerSession.screenSize` |
| 11 | Mismatched screen heights at shared edges | 🟠 Design | Proportional Y-mapping in `ScreenZoneEngine` |
| 12 | DriverKit requires paid Developer Program + Apple approval | 🟠 Design | Phase 2 gated; Phase 1 ships without DriverKit |
| 13 | `CGAssociateMouseAndMouseCursorPosition(false)` not restored on crash | 🟢 Low | `atexit` + signal handler registered at startup |
| 14 | BLE rescan delayed 1–3s after screen unlock | 🟢 Low | Force stop+restart scan 200ms after wake notification |
| 15 | Both BT plist keys required | 🟢 Low | Both in Info.plist from day one |
| 16 | Clamshell mode removes built-in display | 🟢 Low | `reloadLayout()` does not treat missing built-in as peer departure |

---

## 17. Phase Gates

### Phase 1 Beta Gate

All of the following must pass before purchasing the Apple Developer Program and starting Phase 2:

- [ ] All unit tests pass with zero failures
- [ ] Manual `TESTING.md` checklist passes on real hardware (2+ Macs)
- [ ] App runs stably for 30+ minutes with active Hive
- [ ] No memory leaks in Instruments
- [ ] Log output is clean and useful

### Phase 2 Prerequisites

In addition to the above:
- [ ] Apple Developer Program ($99/yr) purchased
- [ ] `com.apple.developer.driverkit` + `com.apple.developer.driverkit.family.hid` entitlement **approved** by Apple
- [ ] DriverKit code can be developed and tested locally with SIP disabled before approval arrives

---

## 18. Build & Distribution

| Setting | Value |
|---------|-------|
| Minimum deployment target | macOS 13.0 (Ventura) |
| App sandbox | `false` (required for `CGEventPost` + DriverKit) |
| Distribution | Developer ID (direct download, not Mac App Store) |
| Notarization | Required for public distribution — deferred until Developer Program purchase |
| Launch at login | `SMAppService.mainApp.register()` (macOS 13+) |
| Logging | `OSLog` / `Logger`, subsystem `com.beebridge.app` |
| Password storage | Keychain (Security framework) |
| Preferences | `UserDefaults` (non-sensitive settings) |

**Required Info.plist keys** (all four mandatory — any missing causes silent failure):

```xml
<key>LSUIElement</key><true/>
<key>NSBluetoothPeripheralUsageDescription</key>
<string>BeeBridge uses Bluetooth to share keyboard and mouse with other Macs in your Hive.</string>
<key>NSBluetoothCentralUsageDescription</key>
<string>BeeBridge scans for nearby Macs to join your Hive.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>BeeBridge uses local network discovery for large file clipboard transfers.</string>
<key>NSBonjourServices</key>
<array><string>_beebridge-clip._tcp</string></array>
```

**Required entitlements** (`BeeBridge.entitlements`):

```xml
<key>com.apple.security.app-sandbox</key><false/>
```

---

*This document is the authoritative technical reference for BeeBridge. Sub-tasks in the plan map 1-to-1 to the modules described here. Update this document as implementation decisions are finalized.*
