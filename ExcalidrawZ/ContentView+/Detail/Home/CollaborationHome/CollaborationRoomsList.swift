//
//  CollaborationRoomsList.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 8/20/25.
//

import SwiftUI
import CoreData

struct CollaborationRoomsList: View {
    @EnvironmentObject private var fileState: FileState
    
    @FetchRequest
    private var collaborationFiles: FetchedResults<CollaborationFile>
    @Binding var selections: Set<NSManagedObjectID>
    
    init(sortField: ExcalidrawFileSortField, selections: Binding<Set<NSManagedObjectID>>) {
        self._collaborationFiles = FetchRequest<CollaborationFile>(
            sortDescriptors: ExcalidrawFileSortProvider.collaborationFileSortDescriptors(
                for: sortField,
                prioritizesVisitedAt: true
            ),
            animation: .smooth
        )
        self._selections = selections
    }
    
    var body: some View {
        LazyVGrid(
            columns: [
                .init(
                    .adaptive(minimum: 240, maximum: 240 * 2 - 0.1),
                    spacing: 20
                )
            ],
            spacing: 20
        ) {
            content()
        }
    }
    
    
    @ViewBuilder
    private func content() -> some View {
        ForEach(collaborationFiles) { room in
            CollaborationRoomItemView(
                room: room
            )
        }
    }
}


struct CollaborationRoomItemView: View {
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var collaborationState: CollaborationState
    
    var room: CollaborationFile

    var collaboratingState: ExcalidrawCanvasView.LoadingState? {
        fileState.collaboratingFilesState[room]
    }
    var stateIndicatorColor: Color {
        switch collaboratingState {
            case .none, .idle:
                return .gray
            case .loaded:
                return .green
            case .loading:
                return .yellow
            case .error:
                return .red
        }
    }
    
    var body: some View {
#if os(macOS)
        CollaborationFileMenuProvider(file: room) { triggers in
            VStack(alignment: .leading, spacing: 6) {
                roomPreview

                HStack(spacing: 6) {
                    CollaborationFileMenuItems(
                        file: room,
                        showsJoinAction: false,
                        onArchiveFile: triggers.onArchiveFile,
                        onDelete: triggers.onToggleDelete
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.horizontal, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(room.name ?? String(localizable: .generalUntitled))
            }
        }
#else
        roomPreview
#endif
    }

    private var roomPreview: some View {
        FileHomeItemView(file: .collaborationFile(room)) {
            HStack {
                Text(room.name ?? String(localizable: .generalUntitled))
                    .lineLimit(1)
                    .font(.headline)

                Spacer()

                Circle()
                    .fill(stateIndicatorColor)
                    .shadow(color: stateIndicatorColor, radius: 2)
                    .frame(width: 6, height: 6)
            }
        }
        .disabled(collaborationState.userCollaborationInfo.username.isEmpty)
    }
}
