import SwiftUI

// MARK: - LogViewerView

struct LogViewerView: View {
    @State private var lines: [String] = []
    @State private var filterCategory: LogCategory? = nil
    private let refreshInterval: TimeInterval = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Category filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    FilterChip(label: "All", selected: filterCategory == nil) {
                        filterCategory = nil
                    }
                    ForEach(LogCategory.allCases, id: \.self) { cat in
                        FilterChip(label: cat.rawValue.capitalized,
                                   selected: filterCategory == cat) {
                            filterCategory = cat
                        }
                    }
                }
                .padding(.horizontal)
            }

            Divider()

            // Log lines
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filteredLines.indices, id: \.self) { i in
                            Text(filteredLines[i])
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1)
                                .id(i)
                        }
                    }
                }
                .onChange(of: filteredLines.count) { _ in
                    if let last = filteredLines.indices.last {
                        proxy.scrollTo(last)
                    }
                }
            }
        }
        .onAppear { refresh() }
    }

    private var filteredLines: [String] {
        guard let cat = filterCategory else { return lines }
        return lines.filter { $0.contains("[\(cat.rawValue)]") }
    }

    private func refresh() {
        lines = LogStore.shared.lines
    }
}

// MARK: - FilterChip

private struct FilterChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                .foregroundColor(selected ? .white : .primary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - LogCategory + CaseIterable

extension LogCategory: CaseIterable {
    static var allCases: [LogCategory] {
        [.bluetooth, .input, .clipboard, .hive, .latency, .ui]
    }
}
