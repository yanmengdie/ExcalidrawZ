#if os(macOS)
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

    func testTranscriptPreservesExternalEdits() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let workspace = HarnessAssets(drawing: root.appendingPathComponent("main.excalidraw"), root: root)
        var thread = HarnessCard(kind: .anchor, title: "Methods", body: "", turns: [
            HarnessTurn(prompt: "Write a draft", answer: "First response", sources: [], runner: .codex)
        ])
        try workspace.writeThread(thread, replacing: nil)
        let transcript = root.appendingPathComponent("threads/\(thread.id).md")
        XCTAssertTrue(try String(contentsOf: transcript, encoding: .utf8).contains("First response"))
        let previous = thread
        thread.turns?.append(HarnessTurn(prompt: "Continue", answer: "Follow-up", sources: []))
        try workspace.writeThread(thread, replacing: previous)
        XCTAssertTrue(try String(contentsOf: transcript, encoding: .utf8).contains("Follow-up"))
        let external = Data("External edit".utf8)
        try external.write(to: transcript)
        XCTAssertThrowsError(try workspace.writeThread(thread, replacing: previous))
        XCTAssertEqual(try Data(contentsOf: transcript), external)
    }
}
#endif
