//
//  ExcalidrawGroupBrowser.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/19/25.
//

import SwiftUI
import CoreData

struct ExcalidrawGroupBrowser: View {
#if os(iOS)
    @EnvironmentObject private var fileState: FileState

    @FetchRequest(
        sortDescriptors: [
            SortDescriptor(\.type, order: .forward),
            SortDescriptor(\.createdAt, order: .forward),
        ],
        predicate: NSPredicate(format: "parent = nil AND type != 'trash'")
    )
    var groups: FetchedResults<Group>
#endif
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                let spacing: CGFloat = 4

#if os(iOS)
                VStack(alignment: .leading, spacing: spacing) {
                    Text(.localizable(.sidebarGroupListSectionHeaderMyFiles))
                        .font(.headline)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            GroupsView(group: group, sortField: .updatedAt, showFiles: false, fileState: fileState)
                        }
                    }
                }
                
#endif

                VStack(alignment: .leading, spacing: spacing) {
#if os(macOS)
                    Text(.localizable(.sidebarGroupListSectionHeaderMyFiles))
                        .font(.headline)
#else
                    Text(.localizable(.sidebarGroupListSectionHeaderLocal))
                        .font(.headline)
#endif
                    LocalFoldersListView(showFiles: false)
                }
            }
            .padding()
        }
    }
}

#Preview {
    ExcalidrawGroupBrowser()
}
