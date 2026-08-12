import AppKit
import Combine

// MARK: - StatusBarController

/// Owns the NSStatusItem and builds the dropdown NSMenu.
/// Observes AppState to keep the icon and menu items in sync.
final class StatusBarController {

    private var statusItem: NSStatusItem
    private var cancellables = Set<AnyCancellable>()
    private let log = logger(category: .ui)

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        buildMenu()
        observeAppState()
        updateIcon(for: AppState.shared.hiveStatus)
    }

    // MARK: - Menu

    private func buildMenu() {
        let menu = NSMenu()

        // App title — non-clickable header
        let header = NSMenuItem(title: "BeeBridge", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Hive status / peer list (tag 100 = header label, 101+ = peer rows)
        let peersHeader = NSMenuItem(title: "Not connected", action: nil, keyEquivalent: "")
        peersHeader.isEnabled = false
        peersHeader.tag = 100
        menu.addItem(peersHeader)

        menu.addItem(.separator())

        // Settings
        let settingsItem = NSMenuItem(title: "Settings…",
                                       action: #selector(openSettings),
                                       keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        // Separator + Quit
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit BeeBridge",
                                   action: #selector(NSApplication.terminate(_:)),
                                   keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Peer section refresh

    func updatePeersSection(_ peers: [PeerState]) {
        guard let menu = statusItem.menu,
              let headerIndex = menu.items.firstIndex(where: { $0.tag == 100 }) else { return }

        // Remove stale peer rows (tag 101+)
        for item in menu.items.filter({ $0.tag >= 101 }) {
            menu.removeItem(item)
        }

        if peers.isEmpty {
            menu.items[headerIndex].title = "Not connected"
        } else {
            menu.items[headerIndex].title = "Hive members:"
            for (i, peer) in peers.enumerated() {
                let dot = peer.statusColor == .green  ? "🟢" :
                          peer.statusColor == .yellow ? "🟡" : "🔴"
                let ms  = peer.latencyMs.map { String(format: " %.0fms", $0) } ?? ""
                let item = NSMenuItem(title: "\(dot) \(peer.name)\(ms)",
                                       action: nil, keyEquivalent: "")
                item.isEnabled = false
                item.tag = 101 + i
                menu.insertItem(item, at: headerIndex + 1 + i)
            }
        }
    }

    // MARK: - Observation

    private func observeAppState() {
        AppState.shared.$hiveStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.updateIcon(for: status) }
            .store(in: &cancellables)

        AppState.shared.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] peers in self?.updatePeersSection(peers) }
            .store(in: &cancellables)
    }

    func updateIcon(for status: HiveStatus) {
        statusItem.button?.image = StatusIconRenderer.makeIcon(for: status.iconColor)
    }

    // MARK: - Actions

    @objc func openSettings() {
        SettingsWindowController.shared.show()
    }
}
