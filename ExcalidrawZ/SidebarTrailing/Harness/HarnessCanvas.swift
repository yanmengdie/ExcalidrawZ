#if os(macOS)
import AppKit
import Foundation
import PDFKit
import WebKit

struct HarnessPage: Codable, Equatable, Identifiable {
    var number: Int
    var text: String
    var id: Int { number }
}

struct HarnessTurn: Codable, Equatable {
    var prompt: String
    var answer: String
    var sources: [String]
    var attachments: [HarnessAttachment]? = nil
    var runner: String? = nil
    var model: String? = nil
    var effort: HarnessReasoningEffort? = nil
    var review: HarnessReview? = nil

    var runnerName: String? {
        runner.map { HarnessRunner(rawValue: $0)?.name ?? ($0 == "sample" ? "Writing sample" : $0.capitalized) }
    }

    var runnerDetails: String {
        [runnerName, model, effort?.name].compactMap { $0 }.joined(separator: " · ")
    }
}

struct HarnessPDFCitation: Hashable, Sendable {
    let attachment: HarnessAttachment
    let page: Int

    private static let pattern = #/\[([^\[\]\r\n]+) p\.([1-9][0-9]*)\]/#

    static func inAnswer(_ answer: String, attachments: [HarnessAttachment]) -> [Self] {
        let pdfs = Dictionary(grouping: Set(attachments.filter(\.isPDF)), by: \.fileName)
        var seen = Set<Self>()
        return answer.matches(of: pattern).compactMap { match in
            guard let files = pdfs[String(match.output.1)], files.count == 1,
                  let file = files.first, let page = Int(match.output.2) else { return nil }
            let citation = Self(attachment: file, page: page)
            return seen.insert(citation).inserted ? citation : nil
        }
    }
}

struct HarnessReview: Codable, Equatable {
    enum Status: String, Codable {
        case pending, accepted, discarded
    }

    var status: Status = .pending
    let format: String
    let before: HarnessSelection?
    let signatures: [String: String]
    let staleSources: [String]
    var outputSignature: String? = nil
}

struct HarnessCard: Codable, Equatable, Identifiable {
    var id = "harness-" + UUID().uuidString.lowercased()
    var kind: Kind
    var title: String
    var body: String
    var preview: String? = nil
    var fileType: String? = nil
    var attachment: HarnessAttachment? = nil
    var sourcePath: String? = nil
    var sourceUnavailable: Bool? = nil
    var excerptSource: HarnessAttachment? = nil
    var anchorID: String? = nil
    var recipe: String? = nil
    var page: Int? = nil
    var pages: [HarnessPage]? = nil
    var pinned: Bool? = nil
    var signature: String? = nil
    var dependencies: [String: String]? = nil
    var stale: Bool? = nil
    var turns: [HarnessTurn]? = nil

    enum Kind: String, Codable {
        case material, excerpt, anchor, output
    }

    var sourceName: String {
        page.map { "\(title) · p.\($0)" } ?? title
    }

    var contextText: String {
        guard let pages, !pages.isEmpty else { return body }
        return pages.map { "[p.\($0.number)] \($0.text)" }.joined(separator: "\n\n")
    }

    static func read(_ url: URL, bytes: Data) throws -> HarnessCard {
        let ext = url.pathExtension.lowercased()
        let title = url.lastPathComponent
        let limit = 60_000
        if ["png", "jpg", "jpeg"].contains(ext) {
            guard bytes.count <= 5_000_000, NSImage(data: bytes) != nil else {
                throw HarnessError.message("Choose a valid PNG or JPEG image up to 5 MB.")
            }
            return HarnessCard(kind: .material, title: title, body: "", preview: "Image attachment", fileType: ext.uppercased())
        }
        if ext == "pdf" {
            guard let pdf = PDFDocument(data: bytes), !pdf.isLocked else {
                throw HarnessError.message("This PDF could not be opened. Unlock it before importing.")
            }
            var remaining = limit
            var pages: [HarnessPage] = []
            for index in 0..<pdf.pageCount {
                guard remaining > 0 else { break }
                guard let rawText = pdf.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawText.isEmpty else { continue }
                let text = String(rawText.prefix(remaining))
                pages.append(HarnessPage(number: index + 1, text: text))
                remaining -= text.count
            }
            guard !pages.isEmpty else { throw HarnessError.message("This PDF has no extractable text.") }
            let countLabel = remaining == 0 ? "Text import limited to 60,000 characters" : "\(pdf.pageCount) pages · text available"
            return HarnessCard(kind: .material, title: title, body: "", preview: countLabel, fileType: "PDF", pages: pages)
        }

        guard ["md", "txt", "tex", "csv", "tsv"].contains(ext),
              let source = String(data: bytes, encoding: .utf8) else {
            throw HarnessError.message("Choose a PDF or a UTF-8 Markdown, text, LaTeX, CSV or TSV file.")
        }
        let text = String(source.prefix(limit))
        let preview = excerptPreview(text, limit: 110) + (source.count > limit ? "\nImport truncated" : "")
        return HarnessCard(kind: .material, title: title, body: text, preview: preview, fileType: ext.uppercased())
    }

    static func excerptPreview(_ value: String, limit: Int = 150) -> String {
        let compact = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return compact.count > limit ? String(compact.prefix(limit)) + "…" : compact
    }
}

struct HarnessSelection: Codable, Equatable {
    var id: String
    var body: String
}

struct HarnessDrawingElement: Codable, Equatable, Identifiable {
    var id: String
    var type: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var text: String?
    var start: String?
    var end: String?
}

struct HarnessScene: Decodable, Equatable {
    var cards: [HarnessCard] = []
    var selected: [String] = []
    var context: [String] = []
    var editableText: HarnessSelection?
    var selectedDrawing: [HarnessDrawingElement] = []
}

enum HarnessError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        guard case .message(let text) = self else { return nil }
        return text
    }
}

@MainActor
struct HarnessCanvas {
    private struct Reply<Value: Decodable>: Decodable {
        var value: Value?
        var error: String?
    }
    let editor: ExcalidrawCore
    let documentID: String

    private static let bridge = Bundle.main.url(forResource: "MyDrawHarness", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    func syncCSVs(in workspace: HarnessAssets, changedPath: String? = nil) async throws {
        let scene: HarnessScene = try await call("read", ["depth": 1])
        let tracked = scene.cards.filter { card in
            card.sourcePath.map { changedPath == nil || $0 == changedPath } ?? false
        }
        let updates = try await LocalFolder.withSecurityScopedAccessToContainingFolder(for: workspace.drawing) {
            await Task.detached { workspace.updateCSVs(tracked) }.value
        }
        let changed: Bool = try await call("syncSources", updates)
        if changed {
            editor.documentSyncController.scheduleProgrammaticMutationCommit(reason: "canvasHarnessSourceSync")
        }
    }

    func call<Input: Encodable, Output: Decodable>(
        _ action: String, _ input: Input, mutates: Bool = false
    ) async throws -> Output {
        try Task.checkCancellation()
        guard editor.documentSyncController.currentLoadedFileID == documentID,
              !editor.documentSyncController.hasPendingFileLoad,
              let bridge = Self.bridge else {
            throw HarnessError.message("Wait for the current drawing to finish loading.")
        }
        let inputJSON = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        let result = try await editor.webView.callAsyncJavaScript(
            """
            try {
                return JSON.stringify({value: await (\(bridge))(command, JSON.parse(inputJSON))});
            } catch (error) {
                return JSON.stringify({error: error.message ?? String(error)});
            }
            """,
            arguments: ["command": action, "inputJSON": inputJSON],
            contentWorld: .page
        )
        guard editor.documentSyncController.currentLoadedFileID == documentID,
              !editor.documentSyncController.hasPendingFileLoad else {
            throw HarnessError.message("The active drawing changed.")
        }
        if mutates {
            editor.documentSyncController.scheduleProgrammaticMutationCommit(reason: "canvasHarness")
        }
        guard let json = result as? String else {
            throw HarnessError.message("The canvas did not return a result.")
        }
        let reply = try JSONDecoder().decode(Reply<Output>.self, from: Data(json.utf8))
        guard let value = reply.value else {
            throw HarnessError.message(reply.error ?? "The canvas did not return a result.")
        }
        return value
    }
}
#endif
