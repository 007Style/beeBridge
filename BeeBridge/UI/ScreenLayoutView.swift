import SwiftUI

// MARK: - ScreenLayoutView

/// Drag-and-drop canvas for arranging up to 5 Bee screen rectangles.
/// Stores layout positions in UserDefaults keyed by Hive name.
struct ScreenLayoutView: View {

    @AppStorage("hive.name") private var hiveName: String = "My Hive"
    @State private var positions: [BeeID: CGPoint] = [:]
    private let canvasSize = CGSize(width: 460, height: 280)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Arrange your Macs by dragging them into position")
                .font(.caption)
                .foregroundColor(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .frame(width: canvasSize.width, height: canvasSize.height)

                // Local Mac rectangle (fixed, labeled "This Mac")
                ScreenTile(label: "This Mac", isLocal: true)
                    .position(x: canvasSize.width / 2, y: canvasSize.height / 2)

                // Peer rectangles — draggable
                ForEach(AppState.shared.peers) { peer in
                    ScreenTile(label: peer.name, isLocal: false)
                        .position(positions[peer.id] ?? defaultPosition(for: peer))
                        .gesture(
                            DragGesture()
                                .onChanged { val in
                                    positions[peer.id] = val.location
                                }
                                .onEnded { _ in
                                    saveLayout()
                                }
                        )
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .clipped()

            Text("Drag peers to set which edge they're on relative to This Mac")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .onAppear { loadLayout() }
    }

    // MARK: - Persistence

    private func loadLayout() {
        if let data = UserDefaults.standard.data(forKey: "hive.layout.visual.\(hiveName)"),
           let saved = try? JSONDecoder().decode([BeeID: CGPoint].self, from: data) {
            positions = saved
        }
    }

    private func saveLayout() {
        if let data = try? JSONEncoder().encode(positions) {
            UserDefaults.standard.set(data, forKey: "hive.layout.visual.\(hiveName)")
        }
        // Update ScreenZoneEngine with edge relationships
        updateZoneEngine()
    }

    private func updateZoneEngine() {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        var edgeMap: [BeeID: ScreenPosition] = [:]
        for peer in AppState.shared.peers {
            guard let pos = positions[peer.id] else { continue }
            let dx = pos.x - center.x
            let dy = pos.y - center.y
            let edge: ScreenPosition.Edge
            if abs(dx) > abs(dy) {
                edge = dx > 0 ? .right : .left
            } else {
                edge = dy > 0 ? .below : .above
            }
            edgeMap[peer.id] = ScreenPosition(edge: edge)
        }
        ScreenZoneEngine.shared.updateLayout(edgeMap)
        ScreenZoneEngine.shared.saveLayout()
    }

    private func defaultPosition(for peer: PeerState) -> CGPoint {
        let idx = AppState.shared.peers.firstIndex { $0.id == peer.id } ?? 0
        return CGPoint(x: canvasSize.width - 80 - CGFloat(idx * 10),
                        y: canvasSize.height / 2)
    }
}

// MARK: - ScreenTile

private struct ScreenTile: View {
    let label: String
    let isLocal: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(6)
        .frame(width: 90, height: 54)
        .background(isLocal
                    ? Color.accentColor.opacity(0.15)
                    : Color(nsColor: .controlBackgroundColor))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(
            isLocal ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 1))
        .cornerRadius(4)
        .shadow(radius: 1)
    }
}

