//
//  PDFViewerSheet.swift
//  ExcalidrawZ
//
//  Created by Claude on 2026/01/04.
//

import SwiftUI
import ChocofordUI
import PDFKit


struct PDFExcerptSelection {
    let text: String
    let page: Int
}

struct PDFViewerSheet: View {
    let pdfData: Data?
    let fileId: String
    let title: String?
    let onExcerpt: ((PDFExcerptSelection) async throws -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var pdfDocument: PDFDocument?
    @State private var currentPage: Int = 0
    @State private var totalPages: Int = 0
#if os(macOS)
    @State private var excerpt: PDFExcerptSelection?
    @State private var isSavingExcerpt = false
    @State private var excerptError: String?
#endif

    init(pdfData: Data?, fileId: String, initialPage: Int = 0, title: String? = nil,
         onExcerpt: ((PDFExcerptSelection) async throws -> Void)? = nil) {
        self.pdfData = pdfData
        self.fileId = fileId
        self.title = title
        self.onExcerpt = onExcerpt
        _currentPage = State(initialValue: initialPage)
    }

    var body: some View {
        navigationView {
            VStack(spacing: 0) {
#if os(macOS)
                if let title, onExcerpt != nil {
                    HStack {
                        Text(title).font(.headline).lineLimit(1)
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Label(.localizable(.generalButtonClose), systemSymbol: .xmark)
                        }
                        .disabled(isSavingExcerpt)
                    }
                    .padding(12)
                    Divider()
                }
#endif
                if pdfData == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let pdfDocument = pdfDocument {
#if os(macOS)
                    PDFViewRepresentable(document: pdfDocument, currentPage: $currentPage,
                        onSelectionChange: onExcerpt == nil ? nil : { selection in
                            excerpt = selection
                            excerptError = nil
                        })
#else
                    PDFViewRepresentable(document: pdfDocument, currentPage: $currentPage)
                        .ignoresSafeArea()
#endif
                } else {
                    if #available(iOS 18.0, macOS 15.0, *) {
                        ContentUnavailableView(
                            .localizable(.pdfViewerSheetFailTitle),
                            systemSymbol: .richtextPageFill,
                            description: Text(localizable: .pdfViewerSheetFailMessage)
                        )
                    } else if #available(iOS 17.0, macOS 14.0, *) {
                        ContentUnavailableView(
                            .localizable(.pdfViewerSheetFailTitle),
                            systemSymbol: .docRichtextFill,
                            description: Text(localizable: .pdfViewerSheetFailMessage)
                        )
                    } else {
                        VStack {
                            Text(localizable: .pdfViewerSheetFailTitle)
                        }
                    }
                }
                
#if os(macOS)
                if let excerptError {
                    Text(excerptError).foregroundStyle(.red).padding(.horizontal, 12)
                }
                HStack {
                    pageControls()
                    if let onExcerpt {
                        Spacer()
                        Button("Send selection to canvas") {
                            guard let excerpt else { return }
                            isSavingExcerpt = true
                            Task { @MainActor in
                                defer { isSavingExcerpt = false }
                                do {
                                    try await onExcerpt(excerpt)
                                    dismiss()
                                } catch {
                                    excerptError = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(excerpt?.page != currentPage + 1)
                    }
                }
                .padding(12)
                .disabled(isSavingExcerpt)
#endif
            }
            .toolbar {
                if onExcerpt == nil {
                    ToolbarItem(placement: .navigation) {
                        ToolbarCloseButton()
                    }

                    ToolbarItem(placement: .principal) {
                        (title.map { Text($0) } ?? Text(localizable: .pdfViewerSheetTitle))
                            .font(.headline)
                    }
                }
#if os(iOS)
                ToolbarItemGroup(placement: .bottomBar) {
                    pageControls()
                }
#endif
            }
        }
        .onAppear {
            loadPDF()
        }
        .watch(value: pdfData) { newValue in
            loadPDF(data: newValue)
        }
    }

    @ViewBuilder
    private func navigationView<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if #available(macOS 13.0, *) {
            NavigationStack {
                content()
            }
        } else {
            NavigationView {
                content()
            }
        }
    }
    
    @ViewBuilder
    private func pageControls() -> some View {
        if totalPages > 0 {
            // Previous page button
            Button {
                goToPreviousPage()
            } label: {
                Image(systemSymbol: .chevronLeft)
            }
            .disabled(currentPage <= 0)
            
            // Page indicator
            if #available(iOS 17.0, macOS 14.0, *) {
                Text(localizable: .pdfViewerSheetPageIndicator(currentPage + 1, totalPages))
                    .contentTransition(.numericText(value: Double(currentPage + 1)))
                    .contentTransition(.numericText(value: Double(totalPages)))
                    .animation(.smooth, value: currentPage)
                    .animation(.smooth, value: totalPages)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 140)
            } else {
                Text(localizable: .pdfViewerSheetPageIndicator(currentPage + 1, totalPages))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 140)
            }
            
            // Next page button
            Button {
                goToNextPage()
            } label: {
                Image(systemSymbol: .chevronRight)
            }
            .disabled(currentPage >= totalPages - 1)
        }
    }

    private func loadPDF(data: Data? = nil) {
        let pdfData = data ?? pdfData
        pdfDocument = pdfData.flatMap { PDFDocument(data: $0) }
        totalPages = pdfDocument?.pageCount ?? 0
    }

    private func goToPreviousPage() {
        guard currentPage > 0 else { return }
        currentPage -= 1
    }

    private func goToNextPage() {
        guard currentPage < totalPages - 1 else { return }
        currentPage += 1
    }
}

// MARK: - PDF View Representable

#if os(macOS)
struct PDFViewRepresentable: NSViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    var onSelectionChange: ((PDFExcerptSelection?) -> Void)? = nil

    final class Coordinator {
        var observers: [NSObjectProtocol] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        if currentPage != 0, let page = document.page(at: currentPage) {
            pdfView.go(to: page)
        }

        let center = NotificationCenter.default
        context.coordinator.observers.append(center.addObserver(
            forName: .PDFViewPageChanged, object: pdfView, queue: .main
        ) { [weak pdfView] _ in
            guard let pdfView, let page = pdfView.currentPage,
                  let document = pdfView.document else { return }
            let index = document.index(for: page)
            if index != currentPage {
                currentPage = index
            }
        })
        if let onSelectionChange {
            context.coordinator.observers.append(center.addObserver(
                forName: .PDFViewSelectionChanged, object: pdfView, queue: .main
            ) { [weak pdfView] _ in
                guard let pdfView, let selection = pdfView.currentSelection,
                      selection.pages.count == 1, let page = selection.pages.first,
                      let document = pdfView.document,
                      let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else {
                    onSelectionChange(nil)
                    return
                }
                onSelectionChange(PDFExcerptSelection(text: text, page: document.index(for: page) + 1))
            })
        }

        return pdfView
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        for observer in coordinator.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        // Update current page when binding changes
        guard let page = document.page(at: currentPage),
              nsView.currentPage != page else { return }
        nsView.go(to: page)
    }
}
#elseif os(iOS)
struct PDFViewRepresentable: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical

        // Add page change notification
        NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: pdfView,
            queue: .main
        ) { [weak pdfView] _ in
            guard let pdfView = pdfView,
                  let currentPDFPage = pdfView.currentPage else { return }
            let index = document.index(for: currentPDFPage)
            if index != currentPage {
                currentPage = index
            }
        }

        return pdfView
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        // Update current page when binding changes
        guard let page = document.page(at: currentPage),
              uiView.currentPage != page else { return }
        uiView.go(to: page)
    }
}
#endif

@available(iOS 17.0, macOS 14.0, *)
#Preview {
    // Create a sample PDF for preview
    let samplePDFData = {
        let pdfDocument = PDFDocument()
        return pdfDocument.dataRepresentation() ?? Data()
    }()

    PDFViewerSheet(
        pdfData: samplePDFData,
        fileId: "preview-pdf"
    )
}
    
