import AppKit
import SwiftUI

// MARK: - SettingsWindowController
//
// Manages the settings NSWindow explicitly — required because menu bar agents
// (.accessory activation policy) are never "frontmost", so the SwiftUI Settings
// scene's built-in `showSettingsWindow:` selector never fires.
//
// Call `SettingsWindowController.shared.show()` from anywhere.

final class SettingsWindowController: NSWindowController {

    static let shared = SettingsWindowController()

    private init() {
        let view = SettingsView()
            .environmentObject(AppState.shared)

        let hosting = NSHostingController(rootView: view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false

        let window = NSWindow(contentViewController: hosting)
        window.title = "BeeBridge Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 580, height: 460))
        window.center()
        window.isReleasedWhenClosed = false   // keep window alive so we can re-show it

        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Show and bring the Settings window to front.
    func show() {
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
