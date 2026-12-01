//
//  GroupSidebarView.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 2023/1/4.
//

import SwiftUI
import SwiftyAlert
import CoreData

import ChocofordEssentials
import ChocofordUI

struct GroupListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass
    @Environment(\.searchExcalidrawAction) private var searchExcalidraw

    @EnvironmentObject var fileState: FileState
    
    var body: some View {
        content
    }
    
    @State private var scrollViewHeight: CGFloat = .zero
    @State private var scrollViewContentHeight: CGFloat = .zero
    
    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(spacing: 8) {
                            VStack(spacing: 0) {
                                Button {
                                    fileState.setActiveFile(nil)
                                    fileState.setActiveGroupIfNeeded(nil)
                                } label: {
                                    HStack {
                                        Image(systemSymbol: .house)
                                            .frame(width: 30, alignment: .leading)
                                        Text(localizable: .sidebarRowHomeTitle)
                                    }
                                }
                                .buttonStyle(
                                    .excalidrawSidebarRow(
                                        isSelected: fileState.currentActiveFile == nil && fileState.currentActiveGroup == nil,
                                        isMultiSelected: false
                                    )
                                )
                                .id("home")
                                
                                Button {
                                    fileState.setActiveFile(nil)
                                    fileState.setActiveGroupIfNeeded(.collaboration)
                                } label: {
                                    HStack {
                                        Image(systemSymbol: .person3)
                                            .frame(width: 30, alignment: .leading)
                                        Text(.localizable(.sidebarGroupRowCollaborationTitle))
                                        
                                        Spacer()
                                        
                                        if !fileState.collaboratingFilesState.values.filter({$0 == .loaded}).isEmpty {
                                            Text(
                                                fileState.collaboratingFilesState.values.filter({$0 == .loaded}).count.formatted()
                                            )
                                            .foregroundStyle(.secondary)
                                            .padding(.trailing, 4)
                                        }
                                    }
                                }
                                .buttonStyle(
                                    .excalidrawSidebarRow(
                                        isSelected: fileState.currentActiveGroup == .collaboration,
                                        isMultiSelected: false
                                    )
                                )
                                
                                // Temporary
                                if !fileState.temporaryFiles.isEmpty {
                                    TemporaryGroupRowView()
                                }
                            }
                            
                            
                            Divider()
                            
                            LinkedStorageSidebarSection()
                        }
                        .padding(8)
                        .readHeight($scrollViewContentHeight)
                        
                        Color.clear
                            .frame(height: max(0, scrollViewHeight - scrollViewContentHeight))
                    }
                    .background {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
#if os(macOS)
                                if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                                    return
                                }
#endif
                                fileState.resetSelections()
                            }
                    }
                }
                .suppressSidebarHoverWhileScrolling()
                .readHeight($scrollViewHeight)
                .onReceive(NotificationCenter.default.publisher(for: .shouldExpandGroup)) { output in
                    guard let targetGroupID = output.object as? NSManagedObjectID else { return }
#if os(iOS)
                    if fileState.currentActiveFile != nil,
                       isCurrentActiveGroupExpansionTarget(targetGroupID) {
                        scrollToCurrentActiveFileIfNeeded(using: proxy, delay: 0.45)
                    } else {
                        scrollToGroupLabel(targetGroupID, using: proxy, delay: 0.7)
                    }
#else
                    withAnimation(.smooth(duration: 0.2).delay(0.7)) {
                        proxy.scrollTo(targetGroupID)
                        if let group = viewContext.object(with: targetGroupID) as? Group {
                            proxy.scrollTo(group)
                        }
                        if let folder = viewContext.object(with: targetGroupID) as? LocalFolder {
                            proxy.scrollTo(folder)
                        }
                    }
#endif
                }
#if os(iOS)
                .watch(value: fileState.currentActiveFile?.id) { _ in
                    scrollToCurrentActiveFileIfNeeded(using: proxy, delay: 1.0)
                }
#endif
                .watch(value: fileState.currentActiveGroup) { newValue in
                    if newValue == nil {
                        withAnimation(.smooth(duration: 0.2)) {
                            proxy.scrollTo("home")
                        }
                    }
#if os(iOS)
                    if newValue != nil {
                        scrollToCurrentActiveFileIfNeeded(using: proxy, delay: 0.35)
                    }
#endif
                }
            }
            Divider()
            
            contentToolbar()
                .buttonStyle(.borderless)
                .padding(8)
        }
    }
    
    @ViewBuilder
    private func contentToolbar() -> some View {
        HStack {
            SettingsViewButton()

            Spacer()
            
            if #available(macOS 13.0, *) {
                sortMenuButton()
            } else {
                sortMenuButton()
                    .menuStyle(.borderlessButton)
                    // .buttonStyle(.text(size: .small, square: true))
            }
        }
        .padding(4)
        .controlSize(.regular)
        // .background(.ultraThickMaterial)
    }
    
    @ViewBuilder
    private func sortMenuButton() -> some View {
        Menu {
            Picker(
                selection: Binding {
                    fileState.sortField
                } set: { val in
                    withAnimation {
                        fileState.sortField = val
                    }
                }
            ) {
                SwiftUI.Group {
                    Label(.localizable(.sortFileKeyName), systemSymbol: .textformat).tag(ExcalidrawFileSortField.name)
                    Label(.localizable(.sortFileKeyUpdatedAt), systemSymbol: .clock).tag(ExcalidrawFileSortField.updatedAt)
                }
                .labelStyle(.titleAndIcon)
            } label: { }
                .pickerStyle(.inline)
        } label: {
            if #available(macOS 13.0, *) {
                Label(.localizable(.sortFileButtonLabelTitle), systemSymbol: .arrowUpAndDownTextHorizontal)
                    .labelStyle(.iconOnly)
            } else {
                Label(.localizable(.sortFileButtonLabelTitle), systemSymbol: .arrowUpAndDownCircle)
                    .labelStyle(.iconOnly)
            }
        }
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func scrollToGroupLabel(
        _ groupID: NSManagedObjectID,
        using proxy: ScrollViewProxy,
        delay: TimeInterval
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation(.smooth(duration: 0.2)) {
                if viewContext.object(with: groupID) is Group {
                    proxy.scrollTo(
                        SidebarGroupScrollTarget.group(groupID),
                        anchor: .center
                    )
                } else if viewContext.object(with: groupID) is LocalFolder {
                    proxy.scrollTo(
                        SidebarGroupScrollTarget.localFolder(groupID),
                        anchor: .center
                    )
                } else {
                    proxy.scrollTo(groupID, anchor: .center)
                }
            }
        }
    }

#if os(iOS)
    private func isCurrentActiveGroupExpansionTarget(_ groupID: NSManagedObjectID) -> Bool {
        guard let activeGroup = fileState.currentActiveGroup else {
            return false
        }

        switch activeGroup {
            case .group(let group):
                return group.containsInAncestorChain(groupID)
            case .localFolder(let folder):
                return folder.containsInAncestorChain(groupID)
            case .cloudStorageFolder, .temporary, .collaboration:
                return false
        }
    }

    private func scrollToCurrentActiveFileIfNeeded(
        using proxy: ScrollViewProxy,
        delay: TimeInterval
    ) {
        guard let target = SidebarActiveFileScrollTarget(activeFile: fileState.currentActiveFile),
              let activeFileID = fileState.currentActiveFile?.id else {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard fileState.currentActiveFile?.id == activeFileID else { return }
            withAnimation(.smooth(duration: 0.2)) {
                proxy.scrollTo(target, anchor: .center)
            }
        }
    }
#endif
    
}

#if os(iOS)
private extension Group {
    func containsInAncestorChain(_ objectID: NSManagedObjectID) -> Bool {
        var currentGroup: Group? = self
        while let group = currentGroup {
            if group.objectID == objectID {
                return true
            }
            currentGroup = group.parent
        }
        return false
    }
}

private extension LocalFolder {
    func containsInAncestorChain(_ objectID: NSManagedObjectID) -> Bool {
        var currentFolder: LocalFolder? = self
        while let folder = currentFolder {
            if folder.objectID == objectID {
                return true
            }
            currentFolder = folder.parent
        }
        return false
    }
}
#endif

struct ImportLocalFolderModifier: ViewModifier {
    @Environment(\.alertToast) private var alertToast
    
    @Binding var isImportLocalFolderDialogPresented: Bool
    
    init(isPresented: Binding<Bool>) {
        self._isImportLocalFolderDialogPresented = isPresented
    }
    
    func body(content: Content) -> some View {
        content
            .fileImporterWithAlert(
                isPresented: $isImportLocalFolderDialogPresented,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { urls in
                Task {
                    do {
                        try await Self.linkFolders(at: urls)
                    } catch {
                        alertToast(error)
                    }
                }
            }
    }

    static func linkFolders(at urls: [URL]) async throws {
        let context = PersistenceController.shared.container.newBackgroundContext()
        for url in urls {
            guard url.startAccessingSecurityScopedResource() else {
                throw AppError.urlError(.startAccessingSecurityScopedResourceFailed)
            }
            defer { url.stopAccessingSecurityScopedResource() }

            try await context.perform {
                let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
                request.predicate = NSPredicate(
                    format: "parent == nil AND filePath == %@",
                    url.standardizedFileURL.filePath
                )
                request.fetchLimit = 1
                if let existing = try context.fetch(request).first {
                    // Re-linking refreshes a stale or invalidated bookmark.
                    existing.url = url.standardizedFileURL
                    existing.filePath = url.standardizedFileURL.filePath
                    existing.bookmarkData = try url.bookmarkData(
                        options: existing.bookmarkCreationOptions,
                        includingResourceValuesForKeys: [.nameKey],
                        relativeTo: nil
                    )
                } else {
                    _ = try LocalFolder(url: url, context: context)
                }
                try context.save()
            }
        }
    }
}

struct ImportLocalFolderButton: View {
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass

    @State private var isImportLocalFolderDialogPresented = false
    
    var body: some View {
        Button {
            isImportLocalFolderDialogPresented.toggle()
        } label: {
            if containerHorizontalSizeClass == .compact {
                HStack(spacing: 4) {
                    Image(systemSymbol: .squareAndArrowDown)
                    Text(localizable: .sidebarGroupListButtonAddObservation)
                }
            } else {
                Label(.localizable(.sidebarGroupListButtonAddObservation), systemSymbol: .squareAndArrowDown)
            }
        }
        .modifier(ImportLocalFolderModifier(isPresented: $isImportLocalFolderDialogPresented))
    }
}
