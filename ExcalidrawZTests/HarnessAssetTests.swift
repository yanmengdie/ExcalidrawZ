#if os(macOS)
import AppKit
import CryptoKit
import PDFKit
import XCTest
@testable import ExcalidrawZ

final class HarnessAssetTests: XCTestCase {
    func testArchivePreservesOriginalBytesAndKeepsTextOutOfTheCanvas() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let source = folder.appendingPathComponent("style.md")
        let root = folder.appendingPathComponent("paper")
        let drawing = root.appendingPathComponent("canvases/main.excalidraw")
        let bytes = Data("Line one\n\nLine two\n".utf8)
        try bytes.write(to: source)

        let workspace = HarnessAssets(drawing: drawing, root: root)
        let card = try workspace.archive(source)
        let file = try XCTUnwrap(card.attachment)
        let archived = root.appendingPathComponent(file.path)
        XCTAssertEqual(try Data(contentsOf: archived), bytes)
        XCTAssertEqual(card.body, "")
        XCTAssertNil(card.pages)
        XCTAssertEqual(try workspace.archive(source).attachment, file)
        XCTAssertEqual(try workspace.open(file).card.body, String(decoding: bytes, as: UTF8.self))
        try Data("changed".utf8).write(to: archived)
        XCTAssertThrowsError(try workspace.open(file))
    }

    func testArchiveRejectsAnAssetsFolderSymlinkBeforeCreatingChildren() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = folder.appendingPathComponent("paper")
        let outside = folder.appendingPathComponent("outside")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("assets"), withDestinationURL: outside)
        let source = folder.appendingPathComponent("paper.md")
        try Data("Original".utf8).write(to: source)

        let workspace = HarnessAssets(drawing: root.appendingPathComponent("main.excalidraw"), root: root)
        XCTAssertThrowsError(try workspace.archive(source))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])
    }

    func testWorkspaceCSVSyncKeepsHistoricalVersionsAndHandlesMissingSource() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("results.csv")
        let before = Data("run,f1\nsparse,88.1%\n".utf8)
        let after = Data("run,f1\nsparse,91.4%\n".utf8)
        try before.write(to: source)
        let workspace = HarnessAssets(drawing: root.appendingPathComponent("main.excalidraw"), root: root)
        var card = try workspace.archive(source)
        card.signature = "original"
        let oldAttachment = try XCTUnwrap(card.attachment)
        XCTAssertEqual(card.sourcePath, "results.csv")
        XCTAssertTrue(workspace.updateCSVs([card]).isEmpty)
        XCTAssertNil(workspace.liveCSVPath(root.appendingPathComponent(oldAttachment.path)))

        try after.write(to: source, options: .atomic)
        let update = try XCTUnwrap(workspace.updateCSVs([card]).first)
        XCTAssertEqual(update.expectedSignature, "original")
        XCTAssertFalse(update.unavailable)
        XCTAssertNotEqual(update.attachment, oldAttachment)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(oldAttachment.path)), before)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(update.attachment.path)), after)

        try fm.removeItem(at: source)
        let missing = try XCTUnwrap(workspace.updateCSVs([card]).first)
        XCTAssertTrue(missing.unavailable)
        XCTAssertEqual(missing.attachment, oldAttachment)
        card.sourceUnavailable = true
        XCTAssertTrue(workspace.updateCSVs([card]).isEmpty)
    }

    func testPDFCitationsMatchOnlyUnambiguousAttachmentsFromTheTurn() {
        let pdf = HarnessAttachment(path: "assets/one/Review notes.pdf", digest: "one")
        let another = HarnessAttachment(path: "assets/two/Review notes.pdf", digest: "two")
        let text = HarnessAttachment(path: "assets/three/Review notes.txt", digest: "three")
        let answer = """
            [Review notes.pdf p.3] [Review notes.pdf p.3] [Review notes.pdf p.1]
            [Review notes.pdf p.0] [Review notes.txt p.1] [Different.pdf p.3]
            """
        XCTAssertEqual(HarnessPDFCitation.inAnswer(answer, attachments: [text, pdf, pdf]), [
            HarnessPDFCitation(attachment: pdf, page: 3),
            HarnessPDFCitation(attachment: pdf, page: 1)
        ])
        XCTAssertTrue(HarnessPDFCitation.inAnswer(answer, attachments: [pdf, another]).isEmpty)
    }

    func testOpenPDFCitationReadsVerifiedAssetAndRejectsMissingPage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let document = PDFDocument()
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
        for index in 0..<3 {
            try document.insert(XCTUnwrap(PDFPage(image: image)), at: index)
        }
        let data = try XCTUnwrap(document.dataRepresentation())
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let attachment = HarnessAttachment(path: "assets/\(digest)/Notes.pdf", digest: digest)
        let asset = root.appendingPathComponent(attachment.path)
        try fm.createDirectory(at: asset.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: asset)
        let workspace = HarnessAssets(drawing: root.appendingPathComponent("main.excalidraw"), root: root)
        let citation = HarnessPDFCitation(attachment: attachment, page: 3)
        XCTAssertEqual(try workspace.openPDF(citation), data)
        XCTAssertThrowsError(try workspace.openPDF(HarnessPDFCitation(attachment: attachment, page: 4)))
        try Data("changed".utf8).write(to: asset)
        XCTAssertThrowsError(try workspace.openPDF(citation))
    }

    func testTranscriptPreservesExternalEdits() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let workspace = HarnessAssets(drawing: root.appendingPathComponent("main.excalidraw"), root: root)
        let legacy = try JSONDecoder().decode(HarnessTurn.self, from: Data("""
            {"prompt":"Write a draft","answer":"First response","sources":[],"runner":"ollama","model":"local"}
            """.utf8))
        var thread = HarnessCard(kind: .anchor, title: "Methods", body: "", turns: [legacy])
        let transcript = root.appendingPathComponent("threads/\(thread.id).md")
        try fm.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Methods\n\n## User\n\nWrite a draft\n\n## Assistant · Ollama\n\nFirst response\n".utf8)
            .write(to: transcript)

        let previous = thread
        thread.turns?.append(HarnessTurn(prompt: "Continue", answer: "Follow-up", sources: [],
            runner: HarnessRunner.codex.rawValue, model: "gpt-example", effort: .high))
        try workspace.writeThread(thread, replacing: previous)
        let written = try String(contentsOf: transcript, encoding: .utf8)
        XCTAssertTrue(written.contains("## Assistant · Ollama\n\nFirst response"))
        XCTAssertTrue(written.contains("## Assistant · Codex · gpt-example · High\n\nFollow-up"))
        let external = Data("External edit".utf8)
        try external.write(to: transcript)
        XCTAssertThrowsError(try workspace.writeThread(thread, replacing: previous))
        XCTAssertEqual(try Data(contentsOf: transcript), external)
    }
}
#endif
