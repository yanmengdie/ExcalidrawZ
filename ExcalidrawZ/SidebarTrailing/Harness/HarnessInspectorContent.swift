#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import ChocofordUI

struct HarnessInspectorContent: View {
    @Environment(\.managedObjectContext) private var context
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var layoutState: LayoutState
    @EnvironmentObject private var lockedContent: LockedContentStateStore
    @AppStorage("MyDrawHarnessCodexModel") private var codexModel = ""
    @AppStorage("MyDrawHarnessAntigravityModel") private var agyModel = ""
    @AppStorage("MyDrawHarnessCodexEffort") private var codexEffort = ""
    @AppStorage("MyDrawHarnessAntigravityEffort") private var agyEffort = ""
    @AppStorage("MyDrawHarnessRunner") private var savedRunner = ""
    @State private var showRunners = false
    @State private var pdfPreview: PDFPreview?
    @State private var linkedWorkspace: HarnessAssets?
    @State private var window: NSWindow?
    @StateObject private var model = HarnessInspectorModel()
    @State private var isTargeted = false
    @State private var operation: Task<Void, Never>?

    private struct PDFPreview: Identifiable {
        let citation: HarnessPDFCitation
        let data: Data
        let drawing: URL
        var id: HarnessPDFCitation { citation }
    }

    private let accent = Color(red: 0.37, green: 0.29, blue: 0.68)

    private var canvas: HarnessCanvas? {
        guard let document = fileState.currentActiveFile, document.supportsHarness,
              !fileState.currentActiveFileIsInTrash, lockedContent.activeFileLockState != .locked,
              let editor = fileState.excalidrawWebCoordinator else { return nil }
        return HarnessCanvas(editor: editor, documentID: document.id)
    }

    private var drawingURL: URL? {
        switch fileState.currentActiveFile {
        case .localFile(let url), .temporaryFile(let url): url
        default: nil
        }
    }

    private var workspace: HarnessAssets? {
        guard let drawing = drawingURL else { return nil }
        if let linkedWorkspace, linkedWorkspace.drawing == drawing { return linkedWorkspace }
        guard let folder = try? LocalFolder.rootFolder(containing: drawing, in: context),
              let path = folder.filePath else { return nil }
        return HarnessAssets(drawing: drawing, root: URL(fileURLWithPath: path, isDirectory: true))
    }

    private var runner: HarnessRunner {
        HarnessRunner(rawValue: savedRunner) ?? .codex
    }

    private var runnerModel: Binding<String> {
        switch runner {
        case .codex: $codexModel
        case .antigravity: $agyModel
        }
    }

    private var selectedInstallation: HarnessRunnerInstallation? {
        model.installations.first { $0.runner == runner }
    }

    private var reasoningEfforts: [HarnessReasoningEffort] {
        selectedInstallation?.models.first { $0.id == runnerModel.wrappedValue }?.efforts ?? []
    }

    private var runnerEffort: Binding<String> {
        let preference = runner == .codex ? $codexEffort : $agyEffort
        let choices = reasoningEfforts
        return Binding(
            get: { choices.contains { $0.rawValue == preference.wrappedValue } ? preference.wrappedValue : "" },
            set: { preference.wrappedValue = $0 }
        )
    }

    private var runnerSelectionLabel: String {
        let name = runnerModel.wrappedValue
        guard !name.isEmpty else { return runner.name }
        return selectedInstallation?.models.first(where: { $0.id == name })?.name ?? name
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
                        staleDrafts
                        composer
                        if let anchor = model.activeAnchor, let turns = anchor.turns, !turns.isEmpty {
                            thread(turns)
                            if turns.last?.review?.status == .pending {
                                Button("Review saved draft") { model.resumeReview(anchor) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(accent)
                            }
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
        .bindWindow($window)
        .sheet(item: $pdfPreview) { preview in
            let citation = preview.citation
            PDFViewerSheet(pdfData: preview.data, fileId: citation.attachment.path,
                           initialPage: citation.page - 1, title: citation.attachment.fileName) { selection in
                guard let canvas, drawingURL == preview.drawing else {
                    throw HarnessError.message("Reopen the drawing before sending an excerpt to the canvas.")
                }
                model.isBusy = true
                defer { model.isBusy = false }
                try await model.addExcerpt(selection.text, title: citation.attachment.fileName,
                                           source: citation.attachment, page: selection.page, canvas: canvas)
                model.showMaterials = false
            }
            .frame(minWidth: 580, minHeight: 620)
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
        .task(id: isPresented) {
            if isPresented && model.installations.isEmpty { await model.discoverRunners() }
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

    private var staleDrafts: some View {
        ForEach(model.scene.cards.filter { $0.kind == .output && $0.stale == true }) { card in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(card.title).lineLimit(1)
                    Spacer()
                    Label("Stale", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                recomputeButton(card)
            }
            .font(.subheadline)
            .padding(8)
            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func recomputeButton(_ card: HarnessCard) -> some View {
        Button("Sync & recompute") {
            let runner = self.runner
            let name = runnerModel.wrappedValue
            let effort = HarnessReasoningEffort(rawValue: runnerEffort.wrappedValue)
            let workspace = self.workspace
            run {
                try await model.generate(canvas: $0, workspace: workspace, runner: runner, model: name,
                                         effort: effort, recomputing: card)
                model.showMaterials = false
            }
        }
        .disabled(model.isBusy || !model.canRecompute(card))
        .accessibilityLabel("Sync & recompute \(card.title)")
        .help(model.canRecompute(card) ? "Generate a proposal from the latest sources" : "Update the upstream sources first")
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
                    if model.attachedIDs.contains(card.id) {
                        Image(systemName: "paperclip").foregroundStyle(.secondary)
                    }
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

            if runner.supportsImage && !model.scene.selectedDrawing.isEmpty {
                Toggle("Attach a PNG of the selection", isOn: $model.includeDrawing)
                    .font(.caption)
            }
            if model.scene.editableText != nil {
                Toggle("Propose a replacement for selected text", isOn: $model.rewrite)
                    .font(.caption)
            }

            TextField("What should the draft say?", text: $model.prompt, axis: .vertical)
                .lineLimit(3...7)
                .textFieldStyle(.plain)
                .padding(10)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(0.23))
                }

            Button {
                chooseAttachments(attach: true)
            } label: {
                Label("Attach files…", systemImage: "paperclip")
            }
            .disabled(model.isBusy)
            .help(workspace.map { "Archives original files in \($0.root.lastPathComponent)/assets" }
                ?? "Choose the folder containing this drawing, then select the files to attach.")

            HStack {
                Picker("Draft format", selection: $model.tex) {
                    Text("Markdown").tag(false)
                    Text("LaTeX").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Generate draft") {
                    let runner = self.runner
                    let name = runnerModel.wrappedValue
                    let effort = HarnessReasoningEffort(rawValue: runnerEffort.wrappedValue)
                    let workspace = self.workspace
                    run { try await model.generate(canvas: $0, workspace: workspace, runner: runner, model: name, effort: effort) }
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
                Button("Add files…") { chooseAttachments(attach: false) }
                    .disabled(model.isBusy)
            }

            Text(isTargeted ? "Release to import" : "Drop PDFs, images, text or data files here")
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
                    let workspace = self.workspace
                    run { try await model.importFiles(files, workspace: workspace, attach: false, canvas: $0) }
                    return true
                } isTargeted: { isTargeted = $0 }
            Text(workspace.map { "Original files are stored in \($0.root.lastPathComponent)/assets." }
                ?? "Link a workspace folder to archive original files.")
                .font(.caption).foregroundStyle(.secondary)

            ForEach(model.scene.cards.filter { $0.kind != .anchor }) { card in
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        let workspace = self.workspace
                        run { canvas in
                            try await model.showMaterial(card, workspace: workspace)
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
            if let card = model.material {
                materialDetail(card)
            }
        }
    }

    @ViewBuilder
    private func materialDetail(_ card: HarnessCard) -> some View {
        Divider()
        Text(card.sourceName).font(.headline)
        if let path = card.attachment?.path {
            Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        if let pages = card.pages, !pages.isEmpty {
            Picker("PDF page", selection: $model.pageNumber) {
                ForEach(pages) { page in Text("p.\(page.number)").tag(page.number) }
            }
            .onChange(of: model.pageNumber) { _, page in
                model.quote = pages.first(where: { $0.number == page })?.text ?? ""
            }
            if let source = card.attachment, source.isPDF {
                Button("Read PDF") { openCitation(HarnessPDFCitation(attachment: source, page: model.pageNumber)) }
                    .disabled(model.isBusy)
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
                if let current = model.scene.cards.first(where: { $0.id == card.id }), current.stale == true {
                    recomputeButton(current)
                }
            }
        }
    }

    private func proposalView(_ proposal: HarnessInspectorModel.Proposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(proposal.isRecompute ? "Review changes" : "Review draft", systemImage: "checkmark.bubble")
                .font(.system(size: 20, weight: .semibold))
            ForEach(proposal.sources) { source in
                Text(source.sourceName).font(.caption).foregroundStyle(.secondary)
            }
            if let before = proposal.before {
                draftBlock("Before", before.body, color: .red, strike: true)
            }
            if let turn = proposal.anchor.turns?.last {
                responseBlock(proposal.before == nil ? "Draft" : "Proposed", turn, color: .green)
            }
            Button(proposal.isRecompute ? "Apply changes" :
                proposal.before == nil ? "Add to canvas" : "Replace selected text") {
                let workspace = self.workspace
                run { try await model.finishReview(canvas: $0, workspace: workspace, accept: true, overwrite: proposal.before != nil) }
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(model.isBusy)

            HStack {
                if proposal.before != nil && !proposal.isRecompute {
                    Button("Add as new draft") {
                        let workspace = self.workspace
                        run { try await model.finishReview(canvas: $0, workspace: workspace, accept: true) }
                    }
                }
                Button("Discard") {
                    let workspace = self.workspace
                    run { try await model.finishReview(canvas: $0, workspace: workspace, accept: false) }
                }
            }
            .disabled(model.isBusy)
        }
    }

    private func responseBlock(_ label: String, _ turn: HarnessTurn, color: Color) -> some View {
        let citations = HarnessPDFCitation.inAnswer(turn.answer, attachments: turn.attachments ?? [])
        return draftBlock(label, turn.answer, color: color, citations: citations)
    }

    private func draftBlock(_ label: String, _ text: String, color: Color, strike: Bool = false,
                            citations: [HarnessPDFCitation] = []) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).strikethrough(strike).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            ForEach(citations, id: \.self) { citation in
                Button {
                    openCitation(citation)
                } label: {
                    Label("\(citation.attachment.fileName) · p. \(citation.page)", systemImage: "doc.richtext")
                }
                .buttonStyle(.link)
                .font(.caption)
                .help(citation.attachment.path)
                .disabled(model.isBusy)
            }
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
                let label = turn.review?.status == .pending ? "Draft to review" :
                    turn.review?.status == .discarded ? "Discarded draft" : "Accepted draft"
                responseBlock(label, turn, color: accent)
                if !turn.runnerDetails.isEmpty {
                    Text(turn.runnerDetails)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !turn.sources.isEmpty {
                    Text(turn.sources.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(turn.attachments ?? [], id: \.path) { item in
                    Label(item.fileName, systemImage: "paperclip")
                        .font(.caption).help(item.path)
                }
            }
        }
    }

    private func openCitation(_ citation: HarnessPDFCitation) {
        let workspace = self.workspace
        run { _ in
            guard let workspace else {
                throw HarnessError.message("Open this drawing from its linked workspace to read the archived PDF.")
            }
            let data = try await LocalFolder.withSecurityScopedAccessToContainingFolder(for: workspace.drawing) {
                try await Task.detached {
                    try workspace.openPDF(citation)
                }.value
            }
            guard drawingURL == workspace.drawing else { return }
            pdfPreview = PDFPreview(citation: citation, data: data, drawing: workspace.drawing)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button(model.showMaterials ? "Back to draft" : "Materials") {
                    model.showMaterials.toggle()
                    if model.showMaterials, let card = model.selectedMaterial {
                        let workspace = self.workspace
                        run { _ in try await model.showMaterial(card, workspace: workspace) }
                    }
                }
                Spacer()
                Label("\(model.scene.cards.filter { $0.pinned == true }.count) pinned", systemImage: "pin")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                showRunners.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: runner.icon).foregroundStyle(accent)
                    Text(runnerSelectionLabel).font(.subheadline.weight(.medium)).lineLimit(1)
                    if let effort = HarnessReasoningEffort(rawValue: runnerEffort.wrappedValue) {
                        Text(effort.name).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(5)
            }
            .disabled(model.isBusy)
            .accessibilityLabel("Choose runner and model")
            .popover(isPresented: $showRunners, arrowEdge: .bottom) { runnerPicker }
        }
        .padding(12)
    }

    private var runnerPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Runner and model").font(.headline)
                Spacer()
                Button {
                    Task { await model.discoverRunners() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.isDiscovering)
                .accessibilityLabel("Refresh local runners")
            }
            ForEach(HarnessRunner.allCases) { item in
                let installation = model.installations.first { $0.runner == item }
                Button {
                    savedRunner = item.rawValue
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).foregroundStyle(accent).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).fontWeight(.medium)
                            Text(installation?.version ?? installation?.status ??
                                        (model.isDiscovering ? "Checking this Mac…" : "Unavailable"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if runner == item {
                            Image(systemName: "checkmark").foregroundStyle(accent)
                        }
                    }
                    .padding(6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
            Picker("Model", selection: runnerModel) {
                Text("CLI default").tag("")
                if !runnerModel.wrappedValue.isEmpty,
                   selectedInstallation?.models.contains(where: { $0.id == runnerModel.wrappedValue }) != true {
                    Text(runnerModel.wrappedValue).tag(runnerModel.wrappedValue)
                }
                ForEach(selectedInstallation?.models ?? []) { item in
                    Text(item.name).tag(item.id)
                }
            }
            Picker("Reasoning effort", selection: runnerEffort) {
                Text("Model default").tag("")
                ForEach(reasoningEfforts) { effort in
                    Text(effort.name).tag(effort.rawValue)
                }
            }
            .disabled(reasoningEfforts.isEmpty)
            Text("Sending a draft request shares its selected context with the CLI’s configured service.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.discoveryError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func icon(for card: HarnessCard) -> String {
        switch card.kind {
        case .material: "doc.text"
        case .excerpt: "quote.opening"
        case .output: "square.and.pencil"
        case .anchor: "bubble.left"
        }
    }

    private func chooseAttachments(attach: Bool) {
        run { canvas in
            let targetWorkspace: HarnessAssets
            if let workspace {
                targetWorkspace = workspace
            } else {
                guard let drawing = drawingURL else {
                    throw HarnessError.message("Save or open a drawing in a local folder before attaching files.")
                }
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.prompt = "Link Workspace"
                panel.message = "Choose the folder containing this drawing. MyDraw stores originals in assets/ and conversations in threads/."
                panel.directoryURL = drawing.deletingLastPathComponent()
                let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
                guard response == .OK, let root = panel.url else { return }
                guard drawing.resolvingSymlinksInPath().isContained(in: root.resolvingSymlinksInPath()) else {
                    throw HarnessError.message("Choose a workspace that contains the current drawing.")
                }
                try await ImportLocalFolderModifier.linkFolders(at: [root])
                targetWorkspace = HarnessAssets(drawing: drawing, root: root)
                linkedWorkspace = targetWorkspace
            }

            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            panel.prompt = attach ? "Attach" : "Import"
            panel.directoryURL = targetWorkspace.root
            panel.allowedContentTypes = [
                .pdf, .png, .jpeg, .plainText, .commaSeparatedText, .tabSeparatedText,
                UTType(filenameExtension: "md") ?? .plainText,
                UTType(filenameExtension: "tex") ?? .plainText
            ]
            let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
            guard response == .OK else { return }
            try await model.importFiles(panel.urls, workspace: targetWorkspace, attach: attach, canvas: canvas)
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
