import Foundation
import OSLog

// MARK: - LogStore

/// Persists log lines to `~/Library/Logs/BeeBridge/beebridge.log`.
/// Keeps at most `maxLines` lines (10,000). Thread-safe via a dedicated serial queue.
final class LogStore {
    static let shared = LogStore()

    private let maxLines = 10_000
    private let queue = DispatchQueue(label: "com.beebridge.logstore", qos: .utility)
    private let logURL: URL

    /// In-memory ring buffer for the UI log viewer.
    private(set) var lines: [String] = []

    private init() {
        let logsDir = FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/BeeBridge", isDirectory: true)

        try? FileManager.default.createDirectory(at: logsDir,
                                                  withIntermediateDirectories: true)
        logURL = logsDir.appendingPathComponent("beebridge.log")
    }

    /// Append a line to the store. Call from any thread.
    func append(_ line: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let stamped = "[\(ISO8601DateFormatter().string(from: Date()))] \(line)\n"
            self.lines.append(stamped)
            if self.lines.count > self.maxLines {
                self.lines.removeFirst(self.lines.count - self.maxLines)
            }
            // Append to disk
            if let data = stamped.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: self.logURL.path) {
                    if let handle = try? FileHandle(forWritingTo: self.logURL) {
                        handle.seekToEndOfFile()
                        handle.write(data)
                        handle.closeFile()
                    }
                } else {
                    try? data.write(to: self.logURL, options: .atomic)
                }
            }
        }
    }

    /// Clear the in-memory buffer (does not truncate the file).
    func clearMemory() {
        queue.async { self.lines.removeAll() }
    }
}
