import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import UniformTypeIdentifiers

struct ExportPanel: View {
    private let session: EditorSession?
    private let originalSourceURL: URL?
    private let isRAW: Bool
    @State private var original: OriginalPhotoExporter?
    @State private var originalFile: OriginalFileExporter
    init(session: EditorSession) {
        self.session = session
        self.originalSourceURL = nil
        isRAW = session.photo.sourceDescription?.isRAW == true
        _originalFile = State(initialValue: OriginalFileExporter(
            data: session.photo.data, filename: session.sourceFilename,
            type: session.photo.sourceType, width: session.photo.width, height: session.photo.height))
        _original = State(initialValue: nil)
    }
    init(originalURL: URL, sourceFilename: String? = nil) {
        session = nil
        originalSourceURL = originalURL
        isRAW = UTType(filenameExtension: originalURL.pathExtension)?.conforms(to: .rawImage) == true
        _originalFile = State(initialValue: OriginalFileExporter(
            source: originalURL, filename: sourceFilename))
        _original = State(initialValue: OriginalPhotoExporter(source: originalURL, sourceFilename: sourceFilename))
    }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PhotoExporter.formatStorageKey) private var format = PhotoExporter.Format.jpeg
    @State private var exportsOriginal = false
    /// The last size chosen is kept for the next export.
    @AppStorage(PhotoExporter.sizeStorageKey) private var storedSize = PhotoExporter.Size.original.rawValue
    private var size: PhotoExporter.Size {
        let chosen = PhotoExporter.Size(rawValue: storedSize) ?? .original
        if case .print = chosen, !hasPaper { return .original }
        return chosen
    }
    private var hasPaper: Bool {
        session?.recipe.printedLayout.map { $0.paper != .asImage } ?? false
    }
    @State private var expected = ""
    @AppStorage(PhotoExporter.qualityStorageKey) private var quality = PhotoExporter.QualityPreset.high.rawValue
    @AppStorage(PhotoExporter.hideLocationStorageKey) private var hideLocation = false
    @State private var detent = PresentationDetent.fraction(0.84)
    @State private var retry = 0
    @State private var url: URL?
    @State private var renderedWidth = 0
    @State private var renderedHeight = 0
    @State private var renderedBase: RenderBase?
    @State private var dimensions = ""
    @State private var failure: String?
    @State private var saving = false
    @State private var saved = false
    @State private var saveFailure: String?
    @State private var renderTask: Task<(URL, Int, Int), Error>?
    private struct RenderBase: Equatable {
        let format: String, size: String, quality: Double, retry: Int, original: Bool
    }
    private struct Request: Hashable {
        let format: String, size: String, quality: Double, retry: Int, original: Bool, hideLocation: Bool
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "export.file", defaultValue: "File"), selection: $exportsOriginal) {
                        Text(String(localized: "export.processed", defaultValue: "Processed photo")).tag(false)
                        Text(
                            isRAW
                                ? String(localized: "export.original_raw", defaultValue: "Original RAW")
                                : String(localized: "export.original_file", defaultValue: "Original file")
                        ).tag(true)
                    }
                    .pickerStyle(.segmented).accessibilityIdentifier("export.file")
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                }
                if exportsOriginal {
                    Section {
                        if url != nil, !dimensions.isEmpty {
                            LabeledContent(String(localized: "export.output", defaultValue: "Output"),
                                           value: dimensions)
                                .accessibilityIdentifier("export.output")
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        }
                        exportStatus
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                } else {
                    Section(String(localized: "export.size", defaultValue: "Size")) {
                        Group {
                            ExportSizePicker(size: Binding(get: { size }, set: { storedSize = $0.rawValue }), allowsPrint: hasPaper)
                            LabeledContent(String(localized: "export.output", defaultValue: "Output"),
                                           value: url != nil && !dimensions.isEmpty ? dimensions : expected)
                                .accessibilityIdentifier("export.output")
                        }
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                    Section(String(localized: "export.format", defaultValue: "Format")) {
                        Group {
                            ExportFormatControls(
                                format: $format, quality: $quality, hideLocation: $hideLocation)
                            exportStatus
                        }
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                }
            }
            .environment(\.defaultMinListRowHeight, 36)
            .listSectionSpacing(.compact)
            .contentMargins(.top, 8, for: .scrollContent)
            .disabled(saving)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        shareButton
                        saveButton
                    }
                    VStack(spacing: 10) {
                        shareButton
                        saveButton
                    }
                }.controlSize(.large).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .navigationTitle(String(localized: "common.export", defaultValue: "Export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDismissButton { dismiss() }
                }
            }
            .task(
                id: Request(
                    format: format.rawValue, size: size.rawValue, quality: quality, retry: retry,
                    original: exportsOriginal, hideLocation: hideLocation)
            ) {
                await prepareExport()
            }
            .task(id: size.rawValue) {
                // The file's size is known before it renders.
                if let session {
                    let d = await session.exportDimensions(size: size)
                    expected = ExportSizePicker.describe(width: d.width, height: d.height)
                } else if let original, let d = try? await original.dimensions() {
                    let long = max(d.width, d.height)
                    let factor = Double(size.longEdge(native: Int(long)) ?? Int(long)) / max(long, 1)
                    expected = ExportSizePicker.describe(width: Int((d.width * factor).rounded()),
                                                         height: Int((d.height * factor).rounded()))
                }
            }
            .onDisappear {
                renderTask?.cancel()
                session?.discardExport()
                if let url { try? FileManager.default.removeItem(at: url) }
                if let original { Task { await original.discard() } }
                Task { await originalFile.discard() }
            }
        }
        .presentationDetents([.fraction(0.84), .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }
    @ViewBuilder private var exportStatus: some View {
        if url != nil {
            if let saveFailure { Text(saveFailure).font(.footnote).foregroundStyle(.secondary) }
        } else if let failure {
            Text(failure).foregroundStyle(.secondary)
            Button(String(localized: "common.retry", defaultValue: "Retry")) { retry += 1 }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text(String(localized: "export.preparing_image", defaultValue: "Preparing image…"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("export.preparing")
        }
    }
    private var saveButton: some View {
        Button(action: saveToPhotos) {
            HStack(spacing: 7) {
                Image(systemName: saved ? "checkmark" : "square.and.arrow.down")
                Text(
                    saved
                        ? String(
                            localized: "export.saved_to_photos", defaultValue: "Saved to Photos")
                        : saving
                            ? String(localized: "export.saving", defaultValue: "Saving…")
                            : String(
                                localized: "export.save_to_photos", defaultValue: "Save to Photos"))
            }.padding(.vertical, 4)
        }
        .adaptiveGlassButton(prominent: true).foregroundStyle(.onAccent).disabled(url == nil || saving || saved)
        .accessibilityIdentifier("export.save")
    }
    private var shareButton: some View {
        ShareLink(item: url ?? URL.temporaryDirectory.appendingPathComponent("PreparingPhoto")) {
            Label(
                String(localized: "export.share", defaultValue: "Share"),
                systemImage: "square.and.arrow.up"
            ).padding(.vertical, 4)
                .foregroundStyle(url == nil || saving ? Color.secondary : Color.primary)
        }
        .adaptiveGlassButton().disabled(url == nil || saving)
        .accessibilityIdentifier("export.share")
    }
    private func saveToPhotos() {
        guard let url, !saving, !saved else { return }
        saving = true
        saveFailure = nil
        Task {
            do {
                try await PhotoLibraryWriter.save(url)
                if self.url == url {
                    saved = true
                    Haptics.notification(.success)
                }
            } catch { saveFailure = error.localizedDescription }
            saving = false
        }
    }
    private func prepareExport() async {
        let requestedSize = size
        let requestedFormat = format
        let requestedQuality = quality
        let requestedOriginal = exportsOriginal
        let requestedHideLocation = hideLocation
        let base = RenderBase(
            format: requestedFormat.rawValue, size: requestedSize.rawValue,
            quality: requestedQuality, retry: retry, original: requestedOriginal)

        // Fast path: when only Hide Location toggled on a ready processed export, rewrite
        // EXIF/GPS headers losslessly without re-running the Metal film pipeline.
        if !requestedOriginal, let existingURL = url, renderedBase == base,
            FileManager.default.fileExists(atPath: existingURL.path)
        {
            saved = false
            saveFailure = nil
            let sourceData = session?.photo.data
                ?? originalSourceURL.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
            let sourceType = session?.photo.sourceType
                ?? originalSourceURL.flatMap { PhotoSource.typeHint(for: $0) }
            let width = renderedWidth
            let height = renderedHeight
            let previous = renderTask
            previous?.cancel()
            let job = Task.detached(priority: .userInitiated) { () -> (URL, Int, Int) in
                if let previous { _ = await previous.result }
                try Task.checkCancellation()
                let updated = try PhotoExporter.rewritingGPS(
                    at: existingURL, format: requestedFormat, quality: requestedQuality,
                    sourceData: sourceData, sourceType: sourceType,
                    includeGPS: !requestedHideLocation)
                return (updated, width, height)
            }
            renderTask = job
            do {
                let result = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: result.0)
                    return
                }
                url = result.0
                let fileBytes = (try? result.0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                let sizeText = fileBytes.map { " · " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                dimensions = result.1 > 0 && result.2 > 0
                    ? ExportSizePicker.describe(width: result.1, height: result.2) + sizeText : ""
                return
            } catch {
                guard !Task.isCancelled else { return }
                // Fall through to full export on unexpected metadata rewrite failure.
            }
        }

        let previousURL = url
        url = nil
        renderedBase = nil
        renderedWidth = 0
        renderedHeight = 0
        dimensions = ""
        failure = nil
        saved = false
        saveFailure = nil
        let previous = renderTask
        previous?.cancel()
        let job = Task {
            if let previous { _ = await previous.result }
            if let previousURL { try? FileManager.default.removeItem(at: previousURL) }
            try Task.checkCancellation()
            if requestedOriginal { return try await originalFile.export() }
            if let session {
                return try await session.export(
                    size: requestedSize, format: requestedFormat, quality: requestedQuality,
                    includeGPS: !requestedHideLocation)
            }
            guard let original else { throw PhotoExporter.Failure.render }
            return try await original.export(
                size: requestedSize, format: requestedFormat, quality: requestedQuality,
                includeGPS: !requestedHideLocation)
        }
        renderTask = job
        do {
            let result = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: {
                job.cancel()
            }
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: result.0)
                return
            }
            url = result.0
            renderedBase = base
            renderedWidth = result.1
            renderedHeight = result.2
            let fileBytes = (try? result.0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            let sizeText = fileBytes.map { " · " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
            dimensions = result.1 > 0 && result.2 > 0
                ? ExportSizePicker.describe(width: result.1, height: result.2) + sizeText : ""
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
            detent = .large
        }
    }
}
