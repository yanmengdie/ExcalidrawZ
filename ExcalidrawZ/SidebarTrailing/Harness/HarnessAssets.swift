#if os(macOS)
import CryptoKit
import Foundation
import PDFKit

struct HarnessAttachment: Codable, Hashable, Sendable {
    let path: String
    let digest: String

    var fileName: String { (path as NSString).lastPathComponent }
    var isPDF: Bool { (fileName as NSString).pathExtension.lowercased() == "pdf" }

    var isImage: Bool {
        ["png", "jpeg", "jpg"].contains((fileName as NSString).pathExtension.lowercased())
    }
}

struct HarnessCSVUpdate: Encodable, Sendable {
    let id: String
    let expectedSignature: String
    let attachment: HarnessAttachment
    let preview: String?
    let unavailable: Bool
}

struct HarnessAssets: Sendable {
    let drawing: URL
    let root: URL

    func archive(_ source: URL) throws -> HarnessCard {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var card = try archive(source, bytes: readSource(source))
        card.sourcePath = liveCSVPath(source)
        return card
    }

    func liveCSVPath(_ url: URL) -> String? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).standardizedFileURL.pathComponents
        guard url.pathExtension.lowercased() == "csv", path.starts(with: base),
              path.count > base.count, path[base.count] != "assets" else { return nil }
        return path.dropFirst(base.count).joined(separator: "/")
    }

    func updateCSVs(_ cards: [HarnessCard]) -> [HarnessCSVUpdate] {
        cards.compactMap { card in
            guard let path = card.sourcePath, let prior = card.attachment,
                  let signature = card.signature else { return nil }
            do {
                let components = path.split(separator: "/", omittingEmptySubsequences: false)
                guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      components.first != "assets" else { throw HarnessError.message("Invalid CSV path.") }
                let source = try workspaceURL(components.map(String.init))
                guard liveCSVPath(source) == path else { throw HarnessError.message("Invalid CSV path.") }
                let bytes = try readSource(source)
                guard Self.digest(bytes) != prior.digest || card.sourceUnavailable == true else { return nil }
                let archived = try archive(source, bytes: bytes)
                guard let attachment = archived.attachment else { return nil }
                return HarnessCSVUpdate(id: card.id, expectedSignature: signature, attachment: attachment,
                                        preview: archived.preview, unavailable: false)
            } catch {
                guard card.sourceUnavailable != true else { return nil }
                return HarnessCSVUpdate(id: card.id, expectedSignature: signature, attachment: prior,
                                        preview: card.preview, unavailable: true)
            }
        }
    }

    private func readSource(_ source: URL) throws -> Data {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 25_000_000 else {
            throw HarnessError.message("Choose a regular file up to 25 MB.")
        }
        let bytes = try Data(contentsOf: source)
        guard bytes.count <= 25_000_000 else {
            throw HarnessError.message("Choose a regular file up to 25 MB.")
        }
        return bytes
    }

    private func archive(_ source: URL, bytes: Data) throws -> HarnessCard {
        let digest = Self.digest(bytes)
        let reference = HarnessAttachment(path: "assets/\(digest)/\(source.lastPathComponent)", digest: digest)
        let target = try url(for: reference)
        var card = try HarnessCard.read(source, bytes: bytes)
        if FileManager.default.fileExists(atPath: target.path) {
            guard Self.digest(try Data(contentsOf: target)) == digest else {
                throw HarnessError.message("The archived copy has changed. Restore it before attaching this file.")
            }
        } else {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try bytes.write(to: target, options: .atomic)
        }
        card.attachment = reference
        card.body = ""
        card.pages = nil
        return card
    }

    func open(_ reference: HarnessAttachment) throws -> (card: HarnessCard, image: Data?) {
        let (target, bytes) = try read(reference)
        return (try HarnessCard.read(target, bytes: bytes), reference.isImage ? bytes : nil)
    }

    func openPDF(_ citation: HarnessPDFCitation) throws -> Data {
        guard citation.attachment.isPDF else {
            throw HarnessError.message("This citation does not refer to a PDF.")
        }
        let (_, bytes) = try read(citation.attachment)
        guard let document = PDFDocument(data: bytes), !document.isLocked else {
            throw HarnessError.message("The archived PDF could not be opened.")
        }
        guard citation.page > 0, citation.page <= document.pageCount else {
            throw HarnessError.message("Page \(citation.page) does not exist in \(citation.attachment.fileName).")
        }
        return bytes
    }

    private func read(_ reference: HarnessAttachment) throws -> (URL, Data) {
        let target = try url(for: reference)
        let values = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 25_000_000 else {
            throw HarnessError.message("The archived attachment is missing or no longer a supported file.")
        }
        let bytes = try Data(contentsOf: target)
        guard bytes.count <= 25_000_000, Self.digest(bytes) == reference.digest else {
            throw HarnessError.message("The archived attachment changed. Attach the new version explicitly.")
        }
        return (target, bytes)
    }

    func writeThread(_ thread: HarnessCard, replacing previous: HarnessCard?) throws {
        guard thread.id.range(of: #"^harness-[a-f0-9-]{32,36}$"#, options: .regularExpression) != nil else {
            throw HarnessError.message("Invalid thread identifier.")
        }
        let url = try workspaceURL(["threads", thread.id + ".md"])
        if FileManager.default.fileExists(atPath: url.path) {
            let current = try Data(contentsOf: url)
            guard let previous, current == threadText(previous) || current == threadText(thread) else {
                throw HarnessError.message("The transcript was edited outside MyDraw. The conversation is still saved in the drawing.")
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try threadText(thread).write(to: url, options: .atomic)
    }

    private func threadText(_ thread: HarnessCard) -> Data {
        var markdown = "# " + thread.title + "\n"
        for turn in thread.turns ?? [] {
            markdown += "\n## User\n\n" + turn.prompt + "\n"
            if !turn.sources.isEmpty {
                markdown += "\nSources: " + turn.sources.joined(separator: ", ") + "\n"
            }
            for file in turn.attachments ?? [] {
                markdown += "\n- `../" + file.path + "`\n"
            }
            let details = turn.effort == nil ? (turn.runnerName ?? "") : turn.runnerDetails
            let runner = details.isEmpty ? "" : " · " + details
            let status = turn.review.map { " · " + $0.status.rawValue } ?? ""
            markdown += "\n## Assistant" + runner + status + "\n\n" + turn.answer + "\n"
        }
        return Data(markdown.utf8)
    }

    private func url(for reference: HarnessAttachment) throws -> URL {
        let components = reference.path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 3, components[0] == "assets", components[1] == reference.digest,
              reference.digest.count == 64,
              reference.digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              !components[2].isEmpty, components[2] != ".", components[2] != ".." else {
            throw HarnessError.message("Invalid workspace attachment path.")
        }
        return try workspaceURL(components.map(String.init))
    }

    private func workspaceURL(_ components: [String]) throws -> URL {
        var target = root.resolvingSymlinksInPath().standardizedFileURL
        for component in components {
            target.appendPathComponent(component)
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) != nil {
                throw HarnessError.message("Workspace files cannot be stored through a symbolic link.")
            }
        }
        return target
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
