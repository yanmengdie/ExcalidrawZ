//
//  TemporaryFileMenu.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 8/7/25.
//

import SwiftUI
import SwiftyAlert
import CoreData

import ChocofordUI


struct TemporaryFileContextMenuModifier: ViewModifier {
    var file: URL

    func body(content: Content) -> some View {
        content
            .contextMenu {
                TemporaryFileMenuItems(file: file)
                    .labelStyle(.titleAndIcon)
            }
    }
}

enum TemporaryFileActions {
    @MainActor
    static func close(_ files: Set<URL>, fileState: FileState) {
        let filesToClose = Array(files)
        guard !filesToClose.isEmpty else { return }

        let currentActiveFile: URL? = if case .temporaryFile(let file) = fileState.currentActiveFile {
            file
        } else {
            nil
        }
        let didCloseCurrent = currentActiveFile.map { filesToClose.contains($0) } ?? false

        fileState.temporaryFiles.removeAll { files.contains($0) }

        if didCloseCurrent {
            if fileState.temporaryFiles.isEmpty {
                fileState.currentActiveGroup = nil
                fileState.setActiveFile(nil)
            } else if let nextFile = fileState.temporaryFiles.first {
                fileState.setActiveFile(.temporaryFile(nextFile))
            }
        }
    }

}


struct TemporaryFileMenuItems: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var localFolderState: LocalFolderState
    
    var file: URL?
    
    @FetchRequest(
        sortDescriptors: [SortDescriptor(\.filePath, order: .forward)],
        predicate: NSPredicate(format: "parent = nil"),
        animation: .default
    )
    private var topLevelLocalFolders: FetchedResults<LocalFolder>
    
    private var files: Set<URL> {
        if let file {
            if fileState.selectedTemporaryFiles.contains(file) {
                return fileState.selectedTemporaryFiles
            }
            return [file]
        }
        return fileState.selectedTemporaryFiles
    }
    
    private var isSingleFile: Bool {
        !files.isEmpty && files.count == 1
    }

    private var firstFile: URL? {
        files.first
    }
    
    var body: some View {
        // Open - only for single file
        Button {
            if let file = firstFile {
                fileState.setActiveFile(.temporaryFile(file))
            }
        } label: {
            Label(
                .localizable(.generalButtonOpen),
                systemSymbol: .arrowUpRightSquare
            )
        }
        .disabled(!isSingleFile)
        
        Menu {
            ForEach(topLevelLocalFolders) { folder in
                MoveToGroupMenu(
                    destination: folder,
                    sourceGroup: nil,
                    childrenSortKey: \LocalFolder.filePath,
                    allowSubgroups: true
                ) { targetFolderID in
                     moveLocalFile(to: targetFolderID)
                }
            }
        } label: {
            Label(
                .localizable(
                    files.count > 1
                    ? .generalMoveFilesTo(files.count)
                    : .generalMoveTo
                ),
                systemSymbol: .trayAndArrowUp
            )
        }
        
#if os(macOS)
        Button {
            NSWorkspace.shared.activateFileViewerSelecting(Array(files))
        } label: {
            Label(.localizable(.generalButtonRevealInFinder), systemSymbol: .docViewfinder)
        }

        Button(role: .destructive) {
            moveFilesToTrash()
        } label: {
            Label(.localizable(.generalButtonMoveToTrash), systemSymbol: .trash)
        }
#endif

        Divider()
        
        Button {
            TemporaryFileActions.close(files, fileState: fileState)
        } label: {
            Label {
                if #available(macOS 13.0, iOS 16.0, *), files.count > 1 {
                    Text(localizable: .sidebarTemporaryFileRowContextMenuCloseFiles(
                        files.count
                    ))
                } else {
                    Text(localizable: .sidebarTemporaryFileRowContextMenuCloseFile)
                }
            } icon: {
                Image(systemSymbol: .xmarkCircle)
            }
        }
    }
    
#if os(macOS)
    private func moveFilesToTrash() {
        let filesToTrash = files
        Task { @MainActor in
            for url in filesToTrash {
                do {
                    let target = FileState.ActiveFile.temporaryFile(url)
                    guard await fileState.flushPendingCanvasSnapshotBeforeExternalMutation(
                        fileID: target.id
                    ) else { return }

                    try await fileState.prepareOpenInPlaceAccess(to: url)
                    _ = try await FileCoordinator.shared.coordinatedTrash(url: url)
                    if fileState.currentActiveFile == target {
                        fileState.discardAndCloseActiveFile()
                    }
                    fileState.temporaryFiles.removeAll { $0 == url }
                    if fileState.temporaryFiles.isEmpty, fileState.currentActiveGroup == .temporary {
                        fileState.setActiveGroupIfNeeded(nil)
                    }
                } catch {
                    alertToast(error)
                }
            }
        }
    }
#endif

    private func moveLocalFile(to targetFolderID: NSManagedObjectID) {
        let context = PersistenceController.shared.container.newBackgroundContext()
        let filesToMove = Array(files)
        let currentActiveFile: URL? = if case .temporaryFile(let file) = fileState.currentActiveFile {
            file
        } else {
            nil
        }
        let didMoveCurrent = currentActiveFile.map { filesToMove.contains($0) } ?? false
        guard !filesToMove.isEmpty else { return }
        Task.detached {
            do {
                let mapping = try await LocalFileUtils.moveLocalFiles(
                    filesToMove,
                    to: targetFolderID,
                    context: context
                )
                await localFolderState.publishMovedItems(mapping)
                await MainActor.run {
                    fileState.expandToGroup(targetFolderID)
                    fileState.temporaryFiles.removeAll(where: {filesToMove.contains($0)})
                    
                    
                    guard fileState.currentActiveGroup == .temporary else { return }
                    
                    // in temporary group, but no destination folder.
                    guard let folder = viewContext.object(with: targetFolderID) as? LocalFolder else {
                        if fileState.temporaryFiles.isEmpty {
                            fileState.currentActiveGroup = nil
                            if didMoveCurrent {
                                fileState.setActiveFile(nil)
                            }
                        }
                        return
                    }
                    
                    if fileState.temporaryFiles.isEmpty {
                        fileState.currentActiveGroup = .localFolder(folder)
                    }

                    if didMoveCurrent,
                       let currentActiveFile,
                       case .temporaryFile(let localFile) = fileState.currentActiveFile,
                       localFile == currentActiveFile,
                       let newURL = mapping[localFile] {
                        fileState.setActiveFile(.localFile(newURL))
                    } else if didMoveCurrent, fileState.temporaryFiles.isEmpty {
                        fileState.setActiveFile(nil)
                    }
                }
                
            } catch {
                await alertToast(error)
            }
        }
    }
}
