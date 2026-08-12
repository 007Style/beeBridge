import SwiftUI

// MARK: - InstructionsView

struct InstructionsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    heading("What is BeeBridge?")
                    body_("""
                    BeeBridge connects up to 5 Macs in a named group called a **Hive**. When your \
                    mouse cursor moves past the edge of one screen, it continues on the next Mac — \
                    keyboard input follows the mouse. Clipboard (text, images, files) is shared \
                    automatically.
                    """)

                    heading("Setup")
                    body_("""
                    1. Open Settings → General on every Mac you want to share.
                    2. Enter the same **Hive Name** and **Hive Password** on each Mac.
                    3. Toggle **Launch at Login** so BeeBridge starts automatically.
                    4. Grant Accessibility permission when prompted — this is required for \
                    keyboard and mouse capture.
                    5. Open Settings → Layout to drag your Macs into the correct arrangement.
                    6. Bring the Macs within Bluetooth range (≈10–20 ft). The status icon \
                    turns 🟢 green when connected.
                    """)

                    heading("Permissions Required")
                    body_("""
                    • **Accessibility** — required for keyboard and mouse capture/injection. \
                    If denied, BeeBridge cannot capture or inject input.
                    • **Bluetooth** — required for peer discovery and all input events.
                    • **Local Network** — required for large clipboard file transfers over \
                    Wi-Fi Direct. Clipboard still works over Bluetooth if Wi-Fi is unavailable.
                    """)

                    heading("Status Icon")
                    body_("""
                    🟢 Green — connected, latency < 50ms (all peers healthy)
                    🟡 Yellow — connected but at least one peer has latency ≥ 50ms
                    🔴 Red — not connected to any Hive peer

                    At 5 Bees, the status icon may show yellow on busy systems. Reduce to \
                    3 Bees in Settings → General if you see this.
                    """)

                    heading("Known Limitations")
                    body_("""
                    • **Lock screen**: Input does NOT work at the macOS login or lock screen \
                    in this version. This is a Phase 2 feature requiring a DriverKit HID \
                    extension. Use the Mac locally to unlock first.
                    • **Reconnect delay**: After a Mac wakes from sleep, Bluetooth reconnection \
                    takes 1–4 seconds before the Hive is active again.
                    • **Wi-Fi radio**: Large clipboard file transfers (> 5 MB) require the \
                    Wi-Fi radio to be on (the Mac does not need to be connected to a network). \
                    If Wi-Fi is off, the transfer falls back to Bluetooth.
                    """)
                }
            }
            .padding()
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.headline)
    }

    private func body_(_ text: String) -> some View {
        Text(LocalizedStringKey(text))
            .font(.body)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
