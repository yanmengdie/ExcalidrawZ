//
//  TemporaryGroupContextMenu.swift
//  ExcalidrawZ
//
//  Created by Chocoford on 8/21/25.
//

import SwiftUI
import SwiftyAlert
import CoreData


struct TemporaryGroupMenuItems: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    @EnvironmentObject var fileState: FileState
    @EnvironmentObject private var localFolderState: LocalFolderState
    
    @FetchRequest(
        sortDescriptors: [SortDescriptor(\.filePath, order: .forward)],
        predicate: NSPredicate(format: "parent = nil"),
        animation: .default
    )
    private var topLevelLocalFolders: FetchedResults<LocalFolder>
    
    var body: some View {
        Menu {
            ForEach(topLevelLocalFolders) { folder in
                MoveToGroupMenu(
                    destination: folder,
                    sourceGroup: nil,
                    childrenSortKey: \LocalFolder.filePath,
                    allowSubgroups: true
                ) { targetFolderID in
                     moveLocalFiles(to: targetFolderID)
                }
            }
        } label: {
            Label(.localizable(.generalMoveTo), systemSymbol: .trayAndArrowUp)
        }
        
        Divider()
        
        Button {
            let temporaryFiles = fileState.temporaryFiles
            fileState.setActiveFile(nil)
            fileState.temporaryFiles.removeAll()
            fileState.currentActiveGroup = nil
        } label: {
            Label(.localizable(.sidebarTemporaryGroupRowContextMenuCloseAll), systemSymbol: .xmarkCircle)
        }
    }

    
    private func moveLocalFiles(to targetFolderID: NSManagedObjectID) {
        let temporaryFiles = fileState.temporaryFiles
        let currentFileURL: URL? = if case .temporaryFile(let file) = fileState.currentActiveFile {
            file
        } else {
            nil
        }
        Task.detached {
            let context = PersistenceController.shared.container.newBackgroundContext()

            do {
                let mapping = try await LocalFileUtils.moveLocalFiles(
                    temporaryFiles,
                    to: targetFolderID,
                    context: context
                )
                await localFolderState.publishMovedItems(mapping)
                
                
                await MainActor.run {
                    fileState.temporaryFiles.removeAll()
                    fileState.expandToGroup(targetFolderID)
                    // ignore if current file is not temporary
                    guard fileState.currentActiveGroup == .temporary else {
                        return
                    }
                    
                    // in temprary but no destination folder.
                    guard let localFolder = viewContext.object(with: targetFolderID) as? LocalFolder else {
                        fileState.currentActiveGroup = nil
                        fileState.setActiveFile(nil)
                        return
                    }
                    fileState.currentActiveGroup = .localFolder(localFolder)

                    
                    guard let currentFileURL,
                          fileState.currentActiveFile == .temporaryFile(currentFileURL),
                          let currentFileNewURL = mapping[currentFileURL] else {
                        fileState.setActiveFile(nil)
                        return
                    }
                    
                    fileState.setActiveFile(.localFile(currentFileNewURL))
                }
            } catch {
                await alertToast(error)
            }
        }
    }
}
