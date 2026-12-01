//
//  LinkedStorageSidebarSection.swift
//  ExcalidrawZ
//

import SwiftUI

struct LinkedStorageSidebarSection: View {
    @Environment(\.sidebarHoverSuppressed) private var hoverSuppressed
    @Environment(\.sidebarHoverAnimationsEnabled) private var hoverAnimationsEnabled
    @State private var isImportPresented = false
    @State private var isHovered = false

    private var showsHover: Bool { !hoverSuppressed && isHovered }

    var body: some View {
        LocalFoldersProvider { folders in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(localizable: .sidebarGroupListSectionHeaderMyFiles)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        isImportPresented = true
                    } label: {
                        SidebarSectionAddIcon(
                            accessibilityLabel: Text(localizable: .sidebarGroupListButtonAddObservation)
                        )
                    }
                    .help(.localizable(.sidebarGroupListButtonAddObservation))
                    .buttonStyle(.borderless)
                    .opacity(showsHover ? 1 : 0.4)
                    .animation(
                        hoverAnimationsEnabled && !hoverSuppressed ? .smooth : nil,
                        value: showsHover
                    )
#if os(macOS)
                    .controlSize(.large)
                    .padding(.trailing, 2)
#endif
                }
                .font(.callout.bold())

                LocalFoldersListContent(
                    folders: folders,
                    showFiles: true,
                    showsEmptyPlaceholder: false
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .trackSidebarHover($isHovered)
        }
        .modifier(ImportLocalFolderModifier(isPresented: $isImportPresented))
    }
}
