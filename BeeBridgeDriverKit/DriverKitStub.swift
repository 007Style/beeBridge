import Foundation

// MARK: - BeeBridgeDriverKit Stub
//
// ⛔ PHASE 2 — DO NOT IMPLEMENT until Phase 1 beta gate is passed.
//
// Prerequisites before any implementation work here:
//   1. All Sub-Tasks 1–7 and 10 complete and passing
//   2. Phase 1 beta validated on real hardware (TESTING.md checklist)
//   3. Apple Developer Program ($99/yr) purchased
//   4. com.apple.developer.driverkit entitlement APPROVED by Apple
//
// For local development (no entitlement):
//   Disable SIP in Recovery Mode: csrutil disable
//   The .dext will load without the entitlement on your own Mac only.
//
// When ready, implement:
//   - BeeBridgeHIDKeyboard : IOHIDEventService (keyboard dispatch)
//   - BeeBridgeHIDMouse : IOHIDEventService (mouse/scroll dispatch)
//   - XPC layer: BeeBridgeHIDXPCProtocol
//   - DriverKitEventDispatcher.swift in main app (conforms to HIDEventDispatcher)

struct DriverKitStub {
    static let phaseGateMessage = """
    Phase 2 (DriverKit HID Extension) has not started.
    Complete the Phase 1 beta gate checklist before proceeding.
    See design.md §17 for the full prerequisite list.
    """
}
