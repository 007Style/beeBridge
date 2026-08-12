import AppKit
import ApplicationServices

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusBarController: StatusBarController?
    /// Invisible 1×1 window kept alive to prevent macOS from fully backgrounding the agent.
    /// Without this, Multipeer Connectivity discovery stalls (Concern #3).
    private var keepAliveWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar agent — no Dock icon (LSUIElement=YES in Info.plist also handles this)
        NSApp.setActivationPolicy(.accessory)

        // Safety net: always restore cursor coupling on any exit path (Concern #13)
        atexit { CGAssociateMouseAndMouseCursorPosition(1) }

        // Invisible keep-alive window (Concern #3)
        makeKeepAliveWindow()

        // Check Accessibility permission every launch (Concern #8)
        checkAccessibilityPermission()

        // Stand up the status bar icon + menu
        statusBarController = StatusBarController()

        // Open Settings automatically on first launch OR if hive isn't configured yet
        let isFirstLaunch = !UserDefaults.standard.bool(forKey: "app.hasLaunchedBefore")
        let hiveNotConfigured = (UserDefaults.standard.string(forKey: "hive.name") ?? "").isEmpty
            || (KeychainHelper.shared.loadHivePassword() ?? "").isEmpty

        let shouldMinimizeOnStart = UserDefaults.standard.bool(forKey: "app.minimizeOnStart")

        if isFirstLaunch || hiveNotConfigured {
            UserDefaults.standard.set(true, forKey: "app.hasLaunchedBefore")
            // Small delay so the status bar item is visible before the window pops
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                SettingsWindowController.shared.show()
            }
        } else if !shouldMinimizeOnStart {
            // Already configured and user hasn't asked to start minimized — just run silently
        }

        // Start the Hive engine (safe to start regardless of config state)
        HiveManager.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    // MARK: Private

    private func makeKeepAliveWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: -1, y: -1, width: 1, height: 1),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .floating
        win.orderFront(nil)
        keepAliveWindow = win
    }

    private func checkAccessibilityPermission() {
        let opts: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): false]
        let trusted = AXIsProcessTrustedWithOptions(opts)
        AppState.shared.accessibilityGranted = trusted
        if !trusted {
            logger(category: .ui).warning("Accessibility permission not granted — input capture will fail")
        }
    }
}
