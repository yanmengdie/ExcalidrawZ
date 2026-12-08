#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import ChocofordUI

struct HarnessInspectorContent: View {
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var layoutState: LayoutState
    @EnvironmentObject private var lockedContent: LockedContentStateStore
    @AppStorage("MyDrawHarnessOllamaModel") private var modelName = ""
    @StateObject private var model = HarnessInspectorModel()
    @State private var isImporting = false
    @State private var isTargeted = false
    @State private var operation: Task<Void, Never>?

    private let accent = Color(red: 0.37, green: 0.29, blue: 0.68)

    private var canvas: HarnessCanvas? {
        guard let document = fileState.currentActiveFile, document.supportsHarness,
              !fileState.currentActiveFileIsInTrash, lockedContent.activeFileLockState != .locked,
              let editor = fileState.excalidrawWebCoordinator else { return nil }
        return HarnessCanvas(editor: editor, documentID: document.id)
    }

    private var isPresented: Bool {
        layoutState.isInspectorPresented && layoutState.activeInspectorTab == .harness
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    if let status = model.status {
                        Label(status, systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    if model.showMaterials {
                        materials
                    } else if let proposal = model.proposal {
                        proposalView(proposal)
                    } else {
                        composer
                        if let anchor = model.activeAnchor, let turns = anchor.turns, !turns.isEmpty {
                            thread(turns)
                        }
                        threads
                    }
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [
            .pdf, .plainText, .commaSeparatedText, .tabSeparatedText,
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "tex") ?? .plainText
        ], allowsMultipleSelection: true) { result in
            run { canvas in try await model.importFiles(result.get(), canvas: canvas) }
        }
        .task(id: isPresented) {
            guard isPresented else { return }
            while !Task.isCancelled {
                if let canvas, !model.isBusy {
                    try? await model.refresh(canvas)
                }
                do { try await Task.sleep(for: .milliseconds(550)) }
                catch { break }
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "sparkle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 32, height: 32)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text("Canvas AI").font(.headline)
                Text(fileState.currentActiveFile?.name ?? "Drawing")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                layoutState.isInspectorPresented = false
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Canvas AI")
        }
        .padding(16)
        .overlay(alignment: .bottomTrailing) {
            if model.isBusy {
                ProgressView().controlSize(.mini).padding(.bottom, 3).padding(.trailing, 16)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(model.activeAnchor?.title ?? "Draft from the canvas")
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }

            if model.scene.cards.isEmpty && model.scene.selected.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Add research materials, select a card, or try a sample with a writing guide, results and reviewer notes.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Load writing sample") { run { try await model.addSample(canvas: $0) } }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Text("Context").font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Upstream depth", selection: $model.depth) {
                    Text("All upstream").tag(5)
                    Text("1 hop").tag(1)
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: model.depth) { _, _ in
                    run { try await model.refresh($0) }
                }
            }

            if model.sources.isEmpty {
                Text("Select sources directly or draw arrows into a card and select that card.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(model.sources) { card in
                HStack(spacing: 7) {
                    Image(systemName: card.pinned == true ? "pin.fill" : "doc.text").foregroundStyle(accent)
                    Text(card.sourceName).lineLimit(1)
                    Spacer()
                    if card.stale == true {
                        Text("Stale").foregroundStyle(.orange)
                    }
                    Button {
                        if model.excluded.contains(card.id) {
                            model.excluded.remove(card.id)
                        } else {
                            model.excluded.insert(card.id)
                        }
                    } label: {
                        Image(systemName: model.excluded.contains(card.id) ? "plus.circle" : "xmark.circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.excluded.contains(card.id) ? "Include \(card.title)" : "Exclude \(card.title)")
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .opacity(model.excluded.contains(card.id) ? 0.55 : 1)
                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }

            if !model.scene.selectedDrawing.isEmpty {
                Toggle("Attach a PNG of the selection", isOn: $model.includeDrawing)
                    .font(.caption)
            }
            if model.scene.editableText != nil {
                Toggle("Propose a replacement for selected text", isOn: $model.rewrite)
                    .font(.caption)
            }

            if model.canUseSample && modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("The sample uses a built-in reply.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("What should the draft say?", text: $model.prompt, axis: .vertical)
                .lineLimit(3...7)
                .textFieldStyle(.plain)
                .padding(10)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(0.23))
                }

            HStack {
                Picker("Draft format", selection: $model.tex) {
                    Text("Markdown").tag(false)
                    Text("LaTeX").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button(model.canUseSample && modelName.isEmpty ? "Run sample" : "Generate draft") {
                    run { try await model.generate(canvas: $0, model: modelName) }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(model.isBusy || !model.canReadModel)
            }
        }
    }

    private var materials: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Materials").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("Add files…") { isImporting = true }
                    .disabled(model.isBusy)
            }

            Text(isTargeted ? "Release to import" : "Drop PDF, Markdown, LaTeX, text or data files here")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(accent.opacity(isTargeted ? 0.17 : 0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(0.35), style: StrokeStyle(dash: [3, 3]))
                }
                .dropDestination(for: URL.self) { urls, _ in
                    let files = urls.filter(\.isFileURL)
                    guard !model.isBusy, !files.isEmpty else { return false }
                    run { try await model.importFiles(files, canvas: $0) }
                    return true
                } isTargeted: { isTargeted = $0 }
            Text("Imported text is stored in this drawing.")
                .font(.caption).foregroundStyle(.secondary)

            ForEach(model.scene.cards.filter { $0.kind != .anchor }) { card in
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        model.showMaterial(card)
                        run { canvas in
                            let _: Bool = try await canvas.call("select", ["id": card.id])
                        }
                    } label: {
                        Label(card.sourceName, systemImage: icon(for: card))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if card.stale == true {
                        Label("Stale", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if card.kind == .material || card.kind == .excerpt {
                        Button {
                            run { canvas in
                                let _: Bool = try await canvas.call("pin", ["id": card.id], mutates: true)
                                try await model.refresh(canvas)
                            }
                        } label: {
                            Image(systemName: card.pinned == true ? "pin.fill" : "pin")
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(card.pinned == true ? "Unpin \(card.title)" : "Pin \(card.title)")
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
            if let card = model.scene.cards.first(where: { $0.id == model.material?.id }) {
                materialDetail(card)
            }
        }
    }

    @ViewBuilder
    private func materialDetail(_ card: HarnessCard) -> some View {
        Divider()
        Text(card.sourceName).font(.headline)
        if let pages = card.pages, !pages.isEmpty {
            Picker("PDF page", selection: $model.pageNumber) {
                ForEach(pages) { page in Text("p.\(page.number)").tag(page.number) }
            }
            .onChange(of: model.pageNumber) { _, page in
                model.quote = pages.first(where: { $0.number == page })?.text ?? ""
            }
            Text("Keep the passage you want to cite.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $model.quote)
                .font(.system(size: 13))
                .frame(minHeight: 145)
            Button("Add excerpt to canvas") { run { try await model.addExcerpt(canvas: $0) } }
                .disabled(model.isBusy)
        } else {
            Text(card.body).textSelection(.enabled)
            if card.kind == .output {
                Button("Save file…") { run { _ in try await model.save(text: card.body, name: card.title) } }
                if card.stale == true {
                    if let anchorID = card.anchorID,
                       let anchor = model.scene.cards.first(where: { $0.id == anchorID }),
                       let turn = anchor.turns?.last {
                        Button("Refresh from sources…") {
                            run { canvas in
                                let _: Bool = try await canvas.call("select", ["id": anchorID])
                                try await model.refresh(canvas)
                                model.prompt = turn.prompt
                                model.tex = card.title.hasSuffix(".tex")
                                model.showMaterials = false
                            }
                        }
                    } else {
                        Text("A source has changed. Select the updated sources to generate a new draft.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func proposalView(_ proposal: HarnessInspectorModel.Proposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(proposal.sample ? "Review sample draft" : "Review draft", systemImage: "checkmark.bubble")
                .font(.system(size: 20, weight: .semibold))
            ForEach(proposal.sources) { source in
                Text(source.sourceName).font(.caption).foregroundStyle(.secondary)
            }
            if let before = proposal.before {
                draftBlock("Before", before.body, color: .red, strike: true)
            }
            draftBlock(proposal.before == nil ? "Draft" : "Proposed", proposal.answer, color: .green)
            Button(proposal.before == nil ? "Add to canvas" : "Replace selected text") {
                run { try await model.accept(canvas: $0, overwrite: proposal.before != nil) }
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(model.isBusy)

            HStack {
                if proposal.before != nil {
                    Button("Add as new draft") { run { try await model.accept(canvas: $0, overwrite: false) } }
                }
                Button("Discard") { model.proposal = nil }
            }
            .disabled(model.isBusy)
        }
    }

    private func draftBlock(_ label: String, _ text: String, color: Color, strike: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).strikethrough(strike).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    private var threads: some View {
        let anchors = model.scene.cards.filter { $0.kind == .anchor }
        return VStack(alignment: .leading, spacing: 8) {
            if !anchors.isEmpty {
                Divider()
                Text("Threads").font(.subheadline.weight(.semibold))
                ForEach(anchors) { card in
                    Button {
                        run { canvas in
                            let _: Bool = try await canvas.call("select", ["id": card.id])
                            try await model.refresh(canvas)
                        }
                    } label: {
                        Label(card.title, systemImage: "bubble.left")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.activeAnchor?.id == card.id ? accent : .primary)
                }
            }
        }
    }

    private func thread(_ turns: [HarnessTurn]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(turns.indices, id: \.self) { index in
                let turn = turns[index]
                draftBlock("You", turn.prompt, color: .gray)
                draftBlock("Accepted draft", turn.answer, color: accent)
                if !turn.sources.isEmpty {
                    Text(turn.sources.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button(model.showMaterials ? "Back to draft" : "Materials") {
                    model.showMaterials.toggle()
                    if model.showMaterials, let card = model.selectedMaterial { model.showMaterial(card) }
                }
                Spacer()
                Label("\(model.scene.cards.filter { $0.pinned == true }.count) pinned", systemImage: "pin")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Image(systemName: "desktopcomputer").foregroundStyle(.secondary)
                TextField("Local Ollama model", text: $modelName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Local Ollama model")
            }
            .font(.caption)
        }
        .padding(12)
    }

    private func icon(for card: HarnessCard) -> String {
        switch card.kind {
        case .material: "doc.text"
        case .excerpt: "quote.opening"
        case .output: "square.and.pencil"
        case .anchor: "bubble.left"
        }
    }

    private func run(_ action: @escaping @MainActor (HarnessCanvas) async throws -> Void) {
        guard !model.isBusy, let canvas else { return }
        model.isBusy = true
        model.error = nil
        operation = Task {
            defer { model.isBusy = false }
            do { try await action(canvas) }
            catch is CancellationError {}
            catch { model.error = error.localizedDescription }
        }
    }
}

extension FileState.ActiveFile {
    var supportsHarness: Bool {
        switch self {
        case .file, .localFile, .temporaryFile: true
        case .collaborationFile, .cloudStorageFile: false
        }
    }
}
#endif
