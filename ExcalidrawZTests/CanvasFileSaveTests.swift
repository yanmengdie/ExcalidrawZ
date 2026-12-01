import Foundation
import XCTest
@testable import ExcalidrawZ

final class CanvasFileSaveTests: XCTestCase {
    func testExternalEditSurvivesAutosaveAndCanBeReloaded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let file = folder.appendingPathComponent("test.excalidraw")
        let coordinator = FileCoordinator.shared
        let original = Data("original version".utf8)
        let external = Data("another Mac's version".utf8)
        let edited = Data("pending local version".utf8)
        try original.write(to: file)
        await coordinator.recordCanvasRead(at: file, data: original)

        try external.write(to: file, options: .atomic)
        do {
            try await coordinator.coordinatedWrite(url: file, data: edited, canvasSave: true)
            XCTFail("The save replaced an external edit")
        } catch {
            XCTAssertEqual(try Data(contentsOf: file), external)
        }

        await coordinator.recordCanvasRead(at: file, data: external)
        try await coordinator.coordinatedWrite(url: file, data: edited, canvasSave: true)
        XCTAssertEqual(try Data(contentsOf: file), edited)
    }

#if os(macOS)
    func testDrawingMovedToSystemTrashCanBeRestored() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }

        let file = folder.appendingPathComponent("MyDraw-\(UUID()).excalidraw")
        let drawing = Data("test drawing".utf8)
        try drawing.write(to: file)

        let destination = try await FileCoordinator.shared.coordinatedTrash(url: file)
        let trashedFile = try XCTUnwrap(destination)
        defer {
            if manager.fileExists(atPath: trashedFile.path) {
                try? manager.removeItem(at: trashedFile)
            }
        }
        XCTAssertFalse(manager.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: trashedFile), drawing)

        try manager.moveItem(at: trashedFile, to: file)
        XCTAssertEqual(try Data(contentsOf: file), drawing)
    }
#endif
}
