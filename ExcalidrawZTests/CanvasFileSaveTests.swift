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
}
