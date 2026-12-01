//
//  Content+ImportFiles.swift
//  ExcalidrawZ
//
//  Created by Codex on 8/10/25.
//

import SwiftUI
import SwiftyAlert

struct MenuBarImportHandlerModifier: ViewModifier {
    @Environment(\.alert) private var alert
    
    @EnvironmentObject private var fileState: FileState
    
#if canImport(AppKit)
    @State private var window: NSWindow?
#elseif canImport(UIKit)
    @State private var window: UIWindow?
#endif
    
    func body(content: Content) -> some View {
        content
            .bindWindow($window)
            .onReceive(NotificationCenter.default.publisher(for: .shouldHandleImport)) { notification in
                handleImport(notification)
            }
    }
    
    private func handleImport(_ notification: Notification) {
        guard let urls = notification.object as? [URL] else { return }
        guard window?.isKeyWindow == true else { return }
        
#if os(macOS)
        Task { @MainActor in
            var firstDrawing: URL?
            for url in urls {
                do {
                    if url.hasDirectoryPath {
                        try await ImportLocalFolderModifier.linkFolders(at: [url])
                    } else if url.pathExtension.lowercased() == "excalidraw" {
                        try await fileState.prepareOpenInPlaceAccess(to: url)
                        if firstDrawing == nil { firstDrawing = url }
                    } else {
                        let hasAccess = url.startAccessingSecurityScopedResource()
                        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                        let drawing = try await Task.detached {
                            try ExcalidrawFile(contentsOf: url)
                        }.value
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.excalidrawFile]
                        panel.canCreateDirectories = true
                        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent
                        guard panel.runModal() == .OK, let destination = panel.url else { continue }
                        guard let content = drawing.content else { throw CocoaError(.fileReadCorruptFile) }
                        try await FileCoordinator.shared.coordinatedWrite(url: destination, data: content)
                        try await fileState.prepareOpenInPlaceAccess(to: destination)
                        if firstDrawing == nil { firstDrawing = destination }
                    }
                } catch {
                    alert(error: error)
                }
            }
            if let firstDrawing {
                await fileState.requestActiveFileChange(.temporaryFile(firstDrawing))
            }
        }
#else
        Task.detached {
            do {
                try await fileState.importFiles(urls)
            } catch {
                await MainActor.run {
                    alert(error: error)
                }
            }
        }
#endif
    }
}
