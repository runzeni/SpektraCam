import Combine
import SwiftUI
import UIKit

struct BatchExportPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: BatchExportModel
    @AppStorage(PhotoExporter.sizeStorageKey) private var storedSize = PhotoExporter.Size.original.rawValue
    /// Photos differ in paper, so a batch offers Full/L/M/S, long edge and percent sizes.
    private var size: PhotoExporter.Size {
        let chosen = PhotoExporter.Size(rawValue: storedSize) ?? .original
        if case .print = chosen { return .original }
        return chosen
    }
    @AppStorage(PhotoExporter.formatStorageKey) private var format = PhotoExporter.Format.jpeg
    @AppStorage(PhotoExporter.qualityStorageKey) private var quality = PhotoExporter.QualityPreset.high.rawValue
    @AppStorage(PhotoExporter.hideLocationStorageKey) private var hideLocation = false
    @State private var sharing = false

    init(items: [BatchExportItem], library: PhotoLibrary) {
        _model = State(initialValue: BatchExportModel(items: items, library: library))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "export.size", defaultValue: "Size")) {
                    if let reason = model.stopReason, !model.running {
                        Text(reason).font(.footnote).foregroundStyle(.secondary)
                    }
                    ExportSizePicker(size: Binding(get: { size }, set: { storedSize = $0.rawValue }))
                }.disabled(model.running || model.remainingCount == 0)
                Section(String(localized: "export.format", defaultValue: "Format")) {
                    ExportFormatControls(
                        format: $format, quality: $quality, hideLocation: $hideLocation)
                }.disabled(model.running || model.remainingCount == 0)
                Section {
                    if model.running {
                        ProgressView(
                            value: Double(model.completedCount), total: Double(model.items.count))
                        Button(
                            String(localized: "common.cancel", defaultValue: "Cancel"),
                            role: .cancel
                        ) {
                            model.cancel()
                        }
                    } else if model.readyURLs.isEmpty {
                        Button(
                            String(
                                localized: "export.save_to_photos", defaultValue: "Save to Photos")
                        ) {
                            model.start(
                                size: size, format: format, quality: quality, save: true,
                                hideLocation: hideLocation)
                        }.disabled(model.remainingCount == 0).accessibilityIdentifier("batch.save")
                        Button(
                            String(
                                localized: "batch.prepare_share",
                                defaultValue: "Prepare for Sharing")
                        ) {
                            model.start(
                                size: size, format: format, quality: quality, save: false,
                                hideLocation: hideLocation)
                        }.disabled(model.remainingCount == 0).accessibilityIdentifier(
                            "batch.prepareShare")
                    }
                    if !model.readyURLs.isEmpty {
                        Button(String(localized: "export.share", defaultValue: "Share")) {
                            sharing = true
                        }
                        .disabled(model.running).accessibilityIdentifier("batch.share")
                        Button(
                            String(
                                localized: "batch.clear_prepared",
                                defaultValue: "Clear Prepared Files")
                        ) { model.cleanFiles() }
                        .disabled(model.running)
                        if model.failureCount > 0 {
                            Button(
                                String(
                                    localized: "batch.retry_failed",
                                    defaultValue: "Retry Failed Photos")
                            ) {
                                model.start(
                                    size: size, format: format, quality: quality, save: false,
                                    hideLocation: hideLocation)
                            }.disabled(model.running)
                        }
                    }
                }
                Section {
                    ForEach(model.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).lineLimit(1)
                            if model.activeID == item.id {
                                ProgressView(
                                    String(
                                        localized: "export.preparing_image",
                                        defaultValue: "Preparing image…"))
                            } else {
                                switch model.outcomes[item.id] {
                                case .saved?:
                                    Text(
                                        String(
                                            localized: "export.saved_to_photos",
                                            defaultValue: "Saved to Photos"))
                                case .shared?:
                                    Text(String(localized: "batch.shared", defaultValue: "Shared"))
                                case .ready?:
                                    Text(
                                        String(
                                            localized: "batch.ready", defaultValue: "Ready to share"
                                        ))
                                case .failed(let message)?:
                                    Text(message).foregroundStyle(.secondary)
                                case nil:
                                    if let assessment = model.assessments[item.id] {
                                        Text(assessment).foregroundStyle(.secondary)
                                    } else {
                                        Text(
                                            String(
                                                localized: "batch.pending", defaultValue: "Pending")
                                        )
                                    }
                                }
                            }
                        }.font(.subheadline)
                    }
                }
            }
            .navigationTitle(String(localized: "batch.title", defaultValue: "Batch Export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDismissButton { dismiss() }
                        .disabled(model.running || sharing)
                }
            }
            .interactiveDismissDisabled(model.running || sharing)
            .sheet(isPresented: $sharing) {
                ExportActivitySheet(urls: model.readyURLs) { if $0 { model.shared() } }
            }
            .task(id: size) { await model.assess(size: size) }
            .onChange(of: hideLocation) { _, _ in
                if !model.running && !model.readyURLs.isEmpty { model.cleanFiles() }
            }
            .onChange(of: scenePhase) { _, phase in if phase == .background { model.cancel() } }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification)
            ) { _ in
                model.memoryWarning()
            }
            .onDisappear { if !sharing { model.close() } }
        }
    }
}

private struct ExportActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]
    let completion: @MainActor (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in completion(completed) }
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
