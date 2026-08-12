# BeeBridge

> **Status: Alpha — v0.2.0 — Not yet tested on real hardware. Work in progress.**

BeeBridge is a macOS Bluetooth KVM (keyboard and mouse sharing) application. Up to **5 Macs** (called **Bees**) can join a named, password-protected group (called a **Hive**) and share keyboard and mouse across their screens. When the cursor moves past the edge of one display it seamlessly continues on the next Mac — keyboard input follows the mouse focus.

BeeBridge runs as a **menu bar agent** with no Dock icon, launches at login, and works with **no internet connection, no router, and no cloud service** — pure proximity-based peer-to-peer over Bluetooth and local Wi-Fi.

---

## Features

- **Wireless KVM over BLE** — keyboard and mouse packets sent over Bluetooth Low Energy (CoreBluetooth), targeting ~35–50ms round-trip latency at typical Hive sizes
- **Rich clipboard sharing** — text, images, and files synced across all Bees
  - Payloads < 5 MB: chunked GATT writes over BLE
  - Payloads ≥ 5 MB: Multipeer Connectivity (Wi-Fi Direct / AWDL) at 50–200 Mbps when the Wi-Fi radio is on; graceful BLE fallback when it isn't
- **Full-mesh BLE topology** — every Bee connects directly to every other Bee, zero relay hops (up to 5 Macs)
- **Password-protected Hives** — AES-GCM challenge/response auth (PBKDF2, 100k SHA-256 iterations), Hive password stored in Keychain
- **Proportional edge mapping** — cursor position is normalized so mismatched display resolutions still align naturally
- **Drag-and-drop screen layout** — arrange your Macs' displays in any configuration from Settings
- **Status bar icon** — colored bee dot: 🟢 green (< 50ms), 🟡 yellow (≥ 50ms), 🔴 red (disconnected)
- **macOS 13 Ventura+ only** — no sandbox, no App Store; direct-download `.dmg`

---

## Requirements

| Requirement | Detail |
|---|---|
| macOS | 13.0 Ventura or later (all Macs in the Hive) |
| Bluetooth | Required on all Macs |
| Wi-Fi radio | Optional — only needed for clipboard files ≥ 5 MB |
| Accessibility permission | Required for `CGEventTap` (keyboard/mouse capture) |
| App Sandbox | **Off** — required for `CGEventPost` and future DriverKit support |

> **Lock screen support is Phase 2 only** — it requires a DriverKit `.dext` extension and a paid Apple Developer Program account. Phase 1 (this release) uses `CGEventPost` and therefore cannot inject input at the lock screen.

---

## Architecture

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

BLE = keyboard/mouse events + clipboard payloads < 5 MB
MC  = Multipeer Connectivity for clipboard files ≥ 5 MB
```

### Transport Layer

| Transport | Technology | Use Case | Throughput |
|---|---|---|---|
| BLE GATT | CoreBluetooth | All HID events; clipboard < 5 MB | ~35–50ms RTT |
| Multipeer Connectivity | MultipeerConnectivity | Clipboard files ≥ 5 MB | 50–200 Mbps |
| BLE Fallback | Chunked GATT writes | Large clipboard when Wi-Fi radio off | ~5–10 KB/s |

- BLE link layer: AES-CCM (Bluetooth spec)
- App layer: AES-GCM (Hive password-derived, PBKDF2 100k iterations SHA-256)
- MCSession: TLS (`.required` encryption preference)

---

## Project Structure

```
BeeBridge/
├── App/
│   ├── BeeBridgeApp.swift          — @main entry, NSApplicationDelegate
│   ├── AppDelegate.swift           — activation policy, invisible NSWindow, atexit handler
│   ├── AppState.swift              — ObservableObject, single source of truth
│   └── AppVersion.swift            — version constant
│
├── Bluetooth/
│   ├── BluetoothManager.swift      — CBCentralManager + CBPeripheralManager, dual-role
│   ├── GATTConstants.swift         — all UUID constants
│   ├── HiveAuthenticator.swift     — AES-GCM challenge/response
│   ├── PeerSession.swift           — one authenticated peer connection
│   ├── PeerConnectionStrategy.swift— protocol + FullMeshStrategy + HubSpokeStrategy (stub)
│   ├── BeeIdentity.swift           — stable IOPlatformUUID-based machine ID
│   └── LatencyTracker.swift        — rolling 5-sample RTT window per peer
│
├── HID/
│   ├── InputCaptureManager.swift   — CGEventTap, dedicated GCD queue
│   ├── EventTapWatchdog.swift      — 200ms watchdog, reinstalls tap
│   ├── InputSerializer.swift       — events → Data packets
│   ├── InputInjector.swift         — Data packets → CGEventPost
│   ├── InputDeserializer.swift     — inverse of InputSerializer
│   ├── SyntheticEventGuard.swift   — thread-local flag prevents inject→capture loop
│   ├── ScreenZoneEngine.swift      — cursor zone detection + proportional edge mapping
│   └── DriverKitBridge.swift       — HIDEventDispatcher protocol stub (Phase 2 seam)
│
├── Clipboard/
│   ├── ClipboardMonitor.swift      — NSPasteboard change-count polling (200ms)
│   ├── ClipboardSerializer.swift   — pasteboard → ClipboardPayload + transport hint
│   ├── ClipboardSyncManager.swift  — routes payloads to BLE or Multipeer path
│   └── MultipeerManager.swift      — MCSession, MCNearbyServiceAdvertiser/Browser
│
├── Hive/
│   ├── HiveManager.swift           — Hive state machine, peer lifecycle
│   └── KeychainHelper.swift        — Hive password storage in Keychain
│
├── UI/
│   ├── StatusBarController.swift   — NSStatusItem, NSMenu
│   ├── StatusIconRenderer.swift    — bee icon + colored status dot
│   ├── SettingsView.swift          — tabbed settings panel (SwiftUI)
│   ├── ScreenLayoutView.swift      — drag-and-drop screen arrangement canvas
│   ├── LogViewerView.swift         — log viewer with category filter chips
│   └── InstructionsView.swift      — usage guide, permissions, known limitations
│
└── Logging/
    ├── Logger.swift                — OSLog wrapper, subsystem com.beebridge.app
    └── LogStore.swift              — persists last 10,000 lines to ~/Library/Logs/BeeBridge/
```

**Xcode Targets:**

| Target | Type | Phase |
|---|---|---|
| `BeeBridge` | macOS App | Phase 1 |
| `BeeBridgeDriverKit` | DriverKit Extension (.dext) | Phase 2 (stub present) |
| `BeeBridgeTests` | Unit Test Bundle | Phase 1 |

---

## Building

1. Clone the repo.
2. Open `BeeBridge.xcodeproj` in Xcode 15 or later.
3. Select the `BeeBridge` scheme and build for **My Mac**.

No Swift Package Manager dependencies — pure Apple frameworks only (`CoreBluetooth`, `MultipeerConnectivity`, `IOKit`, `Security`, `OSLog`).

> **Note:** The app requires Accessibility permission to capture keyboard and mouse events. Grant it in **System Settings → Privacy & Security → Accessibility** after first launch.

---

## Alpha Limitations

This is a pre-release alpha. Specifically:

- **Not tested on real hardware** — the codebase compiles but has not been validated on two physical Macs
- **No lock screen support** — Phase 2 feature, requires DriverKit and paid Apple Developer Program
- **No Mac App Store distribution** — direct-download `.dmg` only; notarization deferred until Developer Program purchase
- **Phase 1 beta gate not passed** — see [`design.md`](design.md#17-phase-gates) for the full checklist before Phase 2 begins
- `HubSpokeStrategy` is compiled but never selected — reserved for a future 6+ Bee release

---

## Roadmap

### Phase 1 (current — alpha)
- [x] Full project architecture and module skeleton
- [ ] Unit tests passing on all modules
- [ ] Manual hardware validation (2+ Macs, 30+ minute stability run)
- [ ] Memory leak verification in Instruments
- [ ] Clean log output

### Phase 2 (gated on Phase 1 passing)
- [ ] Apple Developer Program purchase
- [ ] DriverKit `.dext` HID extension (lock screen input injection)
- [ ] `com.apple.developer.driverkit.family.hid` entitlement approval
- [ ] Developer ID code signing + notarization

---

## Technical Reference

The full technical design document — including GATT service layout, authentication protocol, packet format, state machines, and known constraints — is in [`design.md`](design.md).

---

## License

Not yet licensed. All rights reserved until a license is chosen.
