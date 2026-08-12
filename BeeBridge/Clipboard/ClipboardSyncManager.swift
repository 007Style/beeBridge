import Foundation
import AppKit
import MultipeerConnectivity

// MARK: - ClipboardSyncManager

/// Orchestrates clipboard transfers over BLE (small) or Multipeer Connectivity (large).
final class ClipboardSyncManager {
    static let shared = ClipboardSyncManager()

    private let bleChunkSize = 182        // conservative MTU floor; updated at runtime
    private let log = logger(category: .clipboard)

    // Reassembly buffers keyed by peerID
    private var inboundBuffers: [String: Data] = [:]

    private init() {}

    // MARK: - Sending

    func send(_ payload: ClipboardPayload) {
        switch payload.transport {
        case .ble:
            sendOverBLE(payload)
        case .multipeer:
            if MultipeerManager.shared.isSessionReady {
                MultipeerManager.shared.sendLarge(payload)
            } else {
                log.warning("Wi-Fi unavailable — falling back to BLE for large clipboard payload (\(payload.sizeBytes) bytes)")
                sendOverBLE(payload)  // BLE fallback
            }
        }
    }

    // MARK: - BLE chunked send

    private func sendOverBLE(_ payload: ClipboardPayload) {
        // Prepend 1-byte type discriminator then chunk
        var frame = Data([payload.type == .string ? 0xA0 :
                          payload.type == .png    ? 0xA1 :
                          payload.type == .rtf    ? 0xA2 : 0xA3])
        frame.append(payload.data)

        let chunks = stride(from: 0, to: frame.count, by: bleChunkSize).map {
            frame[$0 ..< min($0 + bleChunkSize, frame.count)]
        }

        log.info("Sending clipboard over BLE: \(payload.sizeBytes) bytes in \(chunks.count) chunks")
        for chunk in chunks {
            BluetoothManager.shared.sendClipboardChunk(Data(chunk))
        }
    }

    // MARK: - Receiving (called from BluetoothManager)

    func receiveChunk(_ data: Data, from peerID: String) {
        var buffer = inboundBuffers[peerID, default: Data()]
        buffer.append(data)
        // Simple reassembly: accumulate until silence — production will add length-prefixing
        inboundBuffers[peerID] = buffer
        log.debug("Clipboard chunk received from \(peerID): +\(data.count) bytes (total \(buffer.count))")
    }

    func finalizeReassembly(from peerID: String) {
        guard let buffer = inboundBuffers[peerID], !buffer.isEmpty else { return }
        inboundBuffers.removeValue(forKey: peerID)
        placeOnPasteboard(buffer)
    }

    // MARK: - Pasteboard placement

    private func placeOnPasteboard(_ data: Data) {
        guard !data.isEmpty, let typeByte = data.first else { return }
        let payload = data.dropFirst()

        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            pb.clearContents()
            switch typeByte {
            case 0xA0:
                if let text = String(data: payload, encoding: .utf8) {
                    pb.setString(text, forType: .string)
                }
            case 0xA1:
                pb.setData(Data(payload), forType: .png)
            case 0xA2:
                pb.setData(Data(payload), forType: .rtf)
            default:
                // File: write to cache dir, put URL on pasteboard
                let cacheDir = FileManager.default
                    .urls(for: .cachesDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("BeeBridge/Clipboard", isDirectory: true)
                try? FileManager.default.createDirectory(at: cacheDir,
                                                          withIntermediateDirectories: true)
                let fileURL = cacheDir.appendingPathComponent(UUID().uuidString)
                try? Data(payload).write(to: fileURL)
                pb.writeObjects([fileURL as NSURL])
            }
        }
    }
}
