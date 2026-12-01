import Foundation
import CryptoKit

/// Keeps the two most recent plaintext canvas snapshots in local Application Support.
struct CanvasFileRecovery {
    private var pruneCounter = 0
    private let maxRecoveryDocuments = 20
    private let maxRecoveryBytes: Int64 = 1_000_000_000
    private let pruneInterval = 8

    nonisolated static func isValidPlainScene(_ data: Data) -> Bool {
        guard !data.isEmpty,
              !EncryptedContentService.isEncryptedEnvelope(data),
              let rawObject = try? JSONSerialization.jsonObject(with: data),
              let object = rawObject as? [String: Any],
              (object["type"] as? String) == "excalidraw",
              object["elements"] != nil else {
            return false
        }
        return true
    }

    // MARK: - Fingerprints / keys

    nonisolated private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    nonisolated private static func documentKey(for url: URL) -> String {
        String(fingerprint(Data(key(for: url).utf8)).prefix(24))
    }

    nonisolated static var recoveryRoot: URL? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        return appSupport.appendingPathComponent("MyDraw/AutosaveRecovery", isDirectory: true)
    }

    /// Writes a complete `current` copy (including embedded `files` data) and
    /// rotates the previous `current` into `previous`, both with atomic
    /// replacement. Invalid snapshots and encrypted content never overwrite a
    /// valid copy. Unchanged content is a no-op, which coalesces rapid saves.
    mutating func writeRecoveryCopies(
        url: URL,
        data: Data
    ) {
        guard Self.isValidPlainScene(data),
              let root = Self.recoveryRoot else { return }

        let fileManager = FileManager.default
        let directory = root.appendingPathComponent(Self.documentKey(for: url), isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return
        }

        let nameURL = directory.appendingPathComponent("filename.txt")
        if !fileManager.fileExists(atPath: nameURL.path) {
            try? Data(url.lastPathComponent.utf8).write(to: nameURL, options: .atomic)
        }
        let currentURL = directory.appendingPathComponent("current.excalidraw")
        let previousURL = directory.appendingPathComponent("previous.excalidraw")
        let existingCurrent = try? Data(contentsOf: currentURL)

        // Unchanged content: do not rotate `previous`. Coalesces bursts of
        // identical saves and protects a valid previous copy.
        if let existingCurrent, existingCurrent == data { return }

        // Only a valid existing `current` may become `previous`.
        if let existingCurrent, Self.isValidPlainScene(existingCurrent) {
            try? existingCurrent.write(to: previousURL, options: .atomic)
        }
        do {
            try data.write(to: currentURL, options: .atomic)
        } catch {
            return
        }

        pruneCounter += 1
        if pruneCounter % pruneInterval == 0 {
            pruneRecoveryCopies(
                root: root,
                protectedKeys: [Self.documentKey(for: url)]
            )
        }
    }

    /// Bounded by document count and approximate total size. The active
    /// document is always protected, so a very large active document may
    /// legitimately exceed the size cap (matching the reference design).
    private func pruneRecoveryCopies(root: URL, protectedKeys: Set<String>) {
        let fileManager = FileManager.default
        guard let directories = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else { return }

        struct Entry {
            let url: URL
            let modifiedAt: Date
            let bytes: Int64
        }

        var entries: [Entry] = []
        var totalBytes: Int64 = 0
        for directory in directories {
            let current = directory.appendingPathComponent("current.excalidraw")
            let previous = directory.appendingPathComponent("previous.excalidraw")
            let currentAttributes = try? fileManager.attributesOfItem(atPath: current.path)
            let previousAttributes = try? fileManager.attributesOfItem(atPath: previous.path)
            let modifiedAt = currentAttributes?[.modificationDate] as? Date ?? Date.distantPast
            let currentSize = currentAttributes?[.size] as? Int64 ?? 0
            let previousSize = previousAttributes?[.size] as? Int64 ?? 0
            let bytes = currentSize + previousSize
            totalBytes += bytes
            entries.append(Entry(url: directory, modifiedAt: modifiedAt, bytes: bytes))
        }

        var documentCount = entries.count
        let candidates = entries
            .filter { !protectedKeys.contains($0.url.lastPathComponent) }
            .sorted { $0.modifiedAt < $1.modifiedAt }

        var index = 0
        while index < candidates.count,
              documentCount > maxRecoveryDocuments || totalBytes > maxRecoveryBytes {
            let entry = candidates[index]
            index += 1
            if (try? fileManager.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.bytes
                documentCount -= 1
            }
        }
    }
}
