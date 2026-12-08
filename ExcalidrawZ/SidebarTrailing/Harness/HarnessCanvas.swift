#if os(macOS)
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
}

struct HarnessCard: Codable, Equatable, Identifiable {
    var id = "harness-" + UUID().uuidString.lowercased()
    var kind: Kind
    var title: String
    var body: String
    var preview: String? = nil
    var fileType: String? = nil
    var anchorID: String? = nil
    var page: Int? = nil
    var pages: [HarnessPage]? = nil
    var pinned: Bool? = nil
    var sample: Bool? = nil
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

    static func read(_ url: URL) throws -> HarnessCard {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard properties.isRegularFile == true, let size = properties.fileSize, size <= 25_000_000 else {
            throw HarnessError.message("Choose a regular file up to 25 MB.")
        }
        let ext = url.pathExtension.lowercased()
        let title = url.lastPathComponent
        let limit = 60_000
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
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
              let source = String(data: try Data(contentsOf: url), encoding: .utf8) else {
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
    var sample: Bool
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

enum HarnessOllama {
    struct Request: Encodable {
        var model: String
        var stream = false
        var messages: [Message]
    }

    struct Message: Codable {
        var role: String
        var content: String
        var images: [String]? = nil
    }

    struct Response: Decodable {
        var message: Message?
        var error: String?
    }

    private final class LocalConnection: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func generate(model: String, messages: [Message]) async throws -> String {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(model: model, messages: messages))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: LocalConnection(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let result = try? JSONDecoder().decode(Response.self, from: data)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let answer = result?.message?.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !answer.isEmpty else {
            throw HarnessError.message(result?.error ?? "Ollama did not return a draft. Check the model name and local server.")
        }
        return answer
    }
}
#endif
