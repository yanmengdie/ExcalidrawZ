//
//  LinkedStorageAddMenu.swift
//  ExcalidrawZ
//

import SwiftUI
import SwiftyAlert
#if os(macOS)
import AppKit
#endif

struct LinkedStorageAddMenu<AdditionalContent: View, Label: View>: View {

    @State private var isImportLocalFolderDialogPresented = false

    private let additionalContent: () -> AdditionalContent
    private let label: (Bool) -> Label

    init(
        @ViewBuilder additionalContent: @escaping () -> AdditionalContent,
        @ViewBuilder label: @escaping (Bool) -> Label
    ) {
        self.additionalContent = additionalContent
        self.label = label
    }

    var body: some View {
        Menu {
            additionalContent()
            Button {
                isImportLocalFolderDialogPresented = true
            } label: {
                SwiftUI.Label("Link Local or iCloud Drive Folder", systemImage: "folder")
            }
        } label: {
            label(false)
        }
        .modifier(ImportLocalFolderModifier(isPresented: $isImportLocalFolderDialogPresented))
    }
}

struct LinkedStorageLocalFolderIcon: View {
    let size: CGFloat

    @ViewBuilder
    var body: some View {
#if os(macOS)
        if let finderURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.finder"
        ) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: finderURL.path))
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            fallbackIcon
        }
#else
        fallbackIcon
#endif
    }

    private var fallbackIcon: some View {
        Image(systemName: "folder.fill")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(.secondary)
    }
}

extension LinkedStorageAddMenu where AdditionalContent == EmptyView {
    init(@ViewBuilder label: @escaping (Bool) -> Label) {
        self.init(additionalContent: { EmptyView() }, label: label)
    }
}
