import Foundation
import AppKit

// MARK: - ClipboardSerializer

/// Reads the current NSPasteboard and produces a ClipboardPayload with transport hint.
enum ClipboardSerializer {

    private static let bleSizeThreshold = 5_000_000  // 5 MB

    static func serialize(_ pasteboard: NSPasteboard) -> ClipboardPayload? {
        // Priority: file URLs → PNG → RTF → plain text
        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self],
                                                  options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let firstURL = fileURLs.first {
            guard let data = try? Data(contentsOf: firstURL) else { return nil }
            let transport: ClipboardPayload.Transport = data.count >= bleSizeThreshold ? .multipeer : .ble
            return ClipboardPayload(type: .fileURL, data: data,
                                     sizeBytes: data.count, transport: transport)
        }

        if let imageData = pasteboard.data(forType: .png) {
            let transport: ClipboardPayload.Transport = imageData.count >= bleSizeThreshold ? .multipeer : .ble
            return ClipboardPayload(type: .png, data: imageData,
                                     sizeBytes: imageData.count, transport: transport)
        }

        if let rtfData = pasteboard.data(forType: .rtf) {
            return ClipboardPayload(type: .rtf, data: rtfData,
                                     sizeBytes: rtfData.count, transport: .ble)
        }

        if let text = pasteboard.string(forType: .string),
           let textData = text.data(using: .utf8) {
            return ClipboardPayload(type: .string, data: textData,
                                     sizeBytes: textData.count, transport: .ble)
        }

        return nil
    }
}
