import SwiftUI
import UIKit

/// Public pages for the project. The privacy policy and support pages are the same
/// URLs entered in App Store Connect.
enum AppLinks {
    static let project = URL(string: "https://github.com/runzeni/SpektraCam")!
    static let privacy = URL(string: "https://github.com/runzeni/SpektraCam/blob/main/PRIVACY.md")!
    static let support = URL(string: "https://github.com/runzeni/SpektraCam/issues")!
    static let spektrafilm = URL(string: "https://github.com/andreavolpato/spektrafilm")!
    static let author = URL(string: "https://runzeni.github.io/")!
}

struct AppInformationView: View {
    var library: PhotoLibrary? = nil
    var importFiles: (() -> Void)? = nil
    @AppStorage(PreviewQuality.libraryKey) private var libraryMaximum = PreviewQuality.defaultMaximum
    @AppStorage(PreviewQuality.editorKey) private var editorMaximum = PreviewQuality.defaultMaximum
    @AppStorage(RenderPrecision.storageKey) private var renderPrecision = RenderPrecision.automatic.rawValue
    @AppStorage(EditorDefaults.halationKey) private var defaultHalation = true
    @AppStorage(EditorDefaults.grainKey) private var defaultGrain = true
    @AppStorage(EditorDefaults.monochromeGrainKey) private var defaultMonochromeGrain = false
    @AppStorage(EditorDefaults.meteringKey) private var defaultMetering = EditRecipe.MeteringMode.asShot.rawValue
    @AppStorage(EditorDefaults.filmKey) private var defaultFilm = EditorDefaults.fallbackFilmID
    @AppStorage(EditorDefaults.printKey) private var defaultPrint = EditorDefaults.fallbackPrintID
    @AppStorage(EditorDefaults.lutEffectsKey) private var defaultLUTEffects = EditorDefaults.fallbackLUTEffectsID
    @AppStorage(EditorDefaults.compareUsesCropKey) private var compareUsesCrop = true
    @AppStorage(CameraModel.rememberFlashKey) private var rememberFlash = false
    @AppStorage(CameraModel.gridKey) private var showCameraGrid = true
    @AppStorage(CameraEZSettings.applyFrameKey) private var ezApplyFrame = true
    @AppStorage(CameraEZSettings.applyDarkroomKey) private var ezApplyDarkroom = true
    @AppStorage(CameraEZSettings.storageKey) private var ezStorage = CameraEZSettings.Storage.both.rawValue
    @AppStorage(CameraEZSettings.sizeTierKey) private var ezSizeTier = PhotoExporter.SizeTier.large.rawValue
    @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    @AppStorage(PhotoExporter.sizeStorageKey) private var defaultExportSize = PhotoExporter.Size.original.rawValue
    @AppStorage(PhotoExporter.formatStorageKey) private var defaultExportFormat = PhotoExporter.Format.jpeg.rawValue
    @AppStorage(PhotoExporter.qualityStorageKey) private var defaultExportQuality = PhotoExporter.QualityPreset.high.rawValue
    @AppStorage(PhotoExporter.namingStorageKey) private var defaultExportNaming = PhotoExporter.ExportNamingMode.spektraCam.rawValue
    @AppStorage(PhotoExporter.hideLocationStorageKey) private var defaultHideLocation = false
    @AppStorage(UndoHistorySettings.storageKey) private var maxUndoSteps = UndoHistorySettings.Preset.automatic.rawValue
    @Environment(\.appAccent) private var accent
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(release) (\(build))"
    }
    private var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: code).localizedString(forIdentifier: code) ?? code
    }

    var body: some View {
        NavigationStack {
            List {
                Section("SpektraCam") {
                    Text(
                        String(
                            localized: "about.free_and_open_source",
                            defaultValue: "Free and open source."))
                    LabeledContent(
                        String(localized: "about.version", defaultValue: "Version"), value: version)
                }
                if importFiles != nil || library != nil {
                    Section(String(localized: "library.library", defaultValue: "Library")) {
                        if let importFiles {
                            Button(
                                String(localized: "library.from_files", defaultValue: "From Files"),
                                systemImage: "folder"
                            ) {
                                dismiss()
                                importFiles()
                            }
                            .accessibilityIdentifier("about.importFiles")
                        }
                        if let library {
                            NavigationLink {
                                RecentlyDeletedView(library: library)
                            } label: {
                                LabeledContent {
                                    if !library.deletedPhotos.isEmpty {
                                        Text(verbatim: "\(library.deletedPhotos.count)")
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                } label: {
                                    Label(
                                        String(localized: "recently_deleted.title", defaultValue: "Recently Deleted"),
                                        systemImage: "trash")
                                }
                            }
                            .accessibilityIdentifier("about.recentlyDeleted")
                        }
                    }
                }
                Section(String(localized: "about.system", defaultValue: "System")) {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent(
                            String(localized: "about.language", defaultValue: "Language"),
                            value: languageName)
                    }
                    .accessibilityIdentifier("about.language")
                    .accessibilityHint(
                        String(
                            localized: "about.language_settings_hint",
                            defaultValue: "Change the app language in Settings."))
                    AccentPicker()
                    Toggle(
                        String(localized: "about.haptics", defaultValue: "Haptic feedback"),
                        isOn: $hapticsEnabled
                    )
                    .accessibilityIdentifier("about.haptics")
                }
                Section(String(localized: "camera.camera", defaultValue: "Camera")) {
                    Toggle(
                        String(localized: "about.camera_grid", defaultValue: "Viewfinder grid"),
                        isOn: $showCameraGrid
                    )
                    .accessibilityIdentifier("about.cameraGrid")
                    Toggle(
                        String(localized: "about.remember_flash", defaultValue: "Remember flash status"),
                        isOn: $rememberFlash
                    )
                    .accessibilityIdentifier("about.rememberFlash")
                    .onChange(of: rememberFlash) { _, enabled in
                        if !enabled { UserDefaults.standard.removeObject(forKey: "camera.flashOn") }
                    }
                    Toggle(
                        String(localized: "camera.ez.apply_frame", defaultValue: "EZ · Apply Frame"),
                        isOn: $ezApplyFrame
                    )
                    .accessibilityIdentifier("about.ezApplyFrame")
                    Toggle(
                        String(localized: "camera.ez.apply_darkroom", defaultValue: "EZ · Apply Darkroom"),
                        isOn: $ezApplyDarkroom
                    )
                    .accessibilityIdentifier("about.ezApplyDarkroom")
                    Picker(
                        String(localized: "camera.ez.storage", defaultValue: "EZ Storage"),
                        selection: Binding(
                            get: { (CameraEZSettings.Storage(storedValue: ezStorage) ?? .both).rawValue },
                            set: { ezStorage = $0 }
                        )
                    ) {
                        ForEach(CameraEZSettings.Storage.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.ezStorage")
                    Picker(
                        String(localized: "camera.ez.quality", defaultValue: "EZ Export Size"),
                        selection: $ezSizeTier
                    ) {
                        ForEach(PhotoExporter.SizeTier.allCases) { item in
                            Text(item.settingsTitle).tag(item.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.ezQuality")
                }
                Section(String(localized: "about.new_edit_defaults", defaultValue: "Editing defaults")) {
                    Picker(
                        String(localized: "about.default_film", defaultValue: "Default film"),
                        selection: $defaultFilm
                    ) {
                        ForEach(FilmStock.films) { stock in
                            Text(stock.name).tag(stock.id)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.defaultFilm")
                    Picker(
                        String(localized: "about.default_print", defaultValue: "Default print"),
                        selection: $defaultPrint
                    ) {
                        ForEach(FilmStock.prints) { stock in
                            Text(stock.name).tag(stock.id)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.defaultPrint")
                    Picker(
                        String(localized: "lut.effects_preset", defaultValue: "Effects Preset"),
                        selection: $defaultLUTEffects
                    ) {
                        ForEach(FilmStock.films) { stock in
                            Text(stock.name).tag(stock.id)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.defaultLUTEffects")
                    Picker(
                        String(localized: "adjust.metering", defaultValue: "Metering"),
                        selection: $defaultMetering
                    ) {
                        Text(EditRecipe.MeteringMode.asShot.title)
                            .tag(EditRecipe.MeteringMode.asShot.rawValue)
                        Divider()
                        ForEach(EditRecipe.MeteringMode.autoMethods) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.defaultMetering")
                    Toggle(String(localized: "effects.halation", defaultValue: "Halation"), isOn: $defaultHalation)
                        .accessibilityIdentifier("about.defaultHalation")
                    Toggle(String(localized: "effects.grain", defaultValue: "Grain"), isOn: $defaultGrain)
                        .accessibilityIdentifier("about.defaultGrain")
                    Toggle(String(localized: "effects.b_w_grain", defaultValue: "B&W Grain"), isOn: $defaultMonochromeGrain)
                        .accessibilityIdentifier("about.defaultMonochromeGrain")
                    Toggle(
                        String(localized: "about.compare_uses_crop", defaultValue: "Before/After uses crop"),
                        isOn: $compareUsesCrop
                    )
                    .accessibilityIdentifier("about.compareUsesCrop")
                }
                Section(String(localized: "common.export", defaultValue: "Export")) {
                    let selectedSize = PhotoExporter.Size(rawValue: defaultExportSize) ?? .original
                    let selectedTierRaw = selectedSize.tier?.rawValue ?? "__custom__"
                    Picker(
                        String(localized: "about.export_default_size", defaultValue: "Default size"),
                        selection: Binding(
                            get: { selectedTierRaw },
                            set: { next in
                                if let tier = PhotoExporter.SizeTier(rawValue: next) {
                                    defaultExportSize = tier.exportSize.rawValue
                                }
                            }
                        )
                    ) {
                        ForEach(PhotoExporter.SizeTier.allCases) { tier in
                            Text(tier.settingsTitle).tag(tier.rawValue)
                        }
                        if selectedSize.tier == nil {
                            Text(String(localized: "export.size.custom", defaultValue: "Custom")).tag("__custom__")
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.exportSize")
                    Picker(
                        String(localized: "export.format", defaultValue: "Format"),
                        selection: $defaultExportFormat
                    ) {
                        ForEach(PhotoExporter.Format.allCases) { format in
                            Text(format.rawValue).tag(format.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.exportFormat")
                    if defaultExportFormat == PhotoExporter.Format.jpeg.rawValue {
                        Picker(
                            String(localized: "export.quality", defaultValue: "Quality"),
                            selection: Binding(
                                get: { PhotoExporter.QualityPreset.nearest(to: defaultExportQuality) },
                                set: { defaultExportQuality = $0.rawValue }
                            )
                        ) {
                            ForEach(PhotoExporter.QualityPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .id(accent)
                        .accessibilityIdentifier("about.exportQuality")
                    }
                    Picker(
                        String(localized: "about.export_naming", defaultValue: "File naming"),
                        selection: $defaultExportNaming
                    ) {
                        ForEach(PhotoExporter.ExportNamingMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.exportNaming")
                    Toggle(
                        String(localized: "export.hide_location", defaultValue: "Hide location"),
                        isOn: $defaultHideLocation
                    )
                    .accessibilityIdentifier("about.exportHideLocation")
                }
                Section(String(localized: "about.performance", defaultValue: "Performance")) {
                    previewPicker(
                        String(localized: "about.library_preview", defaultValue: "Library preview"),
                        selection: $libraryMaximum, identifier: "about.libraryPreview")
                    previewPicker(
                        String(localized: "about.editor_preview", defaultValue: "Editor preview"),
                        selection: $editorMaximum, identifier: "about.editorPreview")
                    footnote(
                        String(
                            localized: "about.preview_quality_note",
                            defaultValue: "Previews stay capped; exports use full resolution."
                        ))
                    Picker(
                        String(
                            localized: "about.render_precision",
                            defaultValue: "Rendering pipeline"),
                        selection: $renderPrecision
                    ) {
                        Text(
                            String(
                                localized: "about.render_precision.auto",
                                defaultValue: "Automatic")
                        ).tag(RenderPrecision.automatic.rawValue)
                        Text(
                            String(
                                localized: "about.render_precision.32bit",
                                defaultValue: "32-bit float")
                        ).tag(RenderPrecision.float32.rawValue)
                        Text(
                            String(
                                localized: "about.render_precision.16bit",
                                defaultValue: "16-bit float")
                        ).tag(RenderPrecision.float16.rawValue)
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.renderPrecision")
                    footnote(
                        String(
                            localized: "about.render_precision_note",
                            defaultValue:
                                "Automatic uses 16-bit for live edits and 32-bit for settled previews and exports."
                        ))
                    Picker(
                        String(
                            localized: "about.max_undo_steps",
                            defaultValue: "Max undo steps"),
                        selection: $maxUndoSteps
                    ) {
                        ForEach(UndoHistorySettings.Preset.allCases) { preset in
                            Text(preset.title()).tag(preset.rawValue)
                        }
                    }
                    .id(accent)
                    .accessibilityIdentifier("about.maxUndoSteps")
                    footnote(
                        String(
                            localized: "about.max_undo_steps_note",
                            defaultValue:
                                "Automatic scales undo history and preview caching to this device’s memory."
                        ))
                }
                Section(String(localized: "about.authors", defaultValue: "Authors")) {
                    Link(
                        String(
                            localized: "about.spektrafilm_link",
                            defaultValue: "Andrea Volpato · Spektrafilm"),
                        destination: AppLinks.spektrafilm)
                    Link(
                        String(localized: "about.author_website", defaultValue: "Runze · Website"),
                        destination: AppLinks.author)
                    Link(
                        String(localized: "about.project_link", defaultValue: "SpektraCam · Project"),
                        destination: AppLinks.project)
                }
                Section(String(localized: "about.legal", defaultValue: "Legal")) {
                    footnote(
                        String(
                            localized: "about.privacy_summary",
                            defaultValue: "All photos and edits stay on device."))
                    Link(
                        String(localized: "about.privacy_policy", defaultValue: "Privacy Policy"),
                        destination: AppLinks.privacy
                    )
                    .accessibilityIdentifier("about.privacy")
                    Link(
                        String(localized: "about.support", defaultValue: "Support"),
                        destination: AppLinks.support
                    )
                    .accessibilityIdentifier("about.support")
                    NavigationLink(String(localized: "about.licenses", defaultValue: "Licenses")) {
                        LicensesView()
                    }
                    .accessibilityIdentifier("about.licenses")
                    footnote(
                        String(
                            localized: "about.simulation_disclaimer",
                            defaultValue:
                                "Simulations are approximate and independent of any manufacturer."
                        ))
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(String(localized: "about.about", defaultValue: "About"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDismissButton { dismiss() }
                }
            }
        }
    }

    private func previewPicker(_ title: String, selection: Binding<Int>, identifier: String) -> some View {
        Picker(title, selection: selection) {
            ForEach(PreviewQuality.choices, id: \.self) { Text(verbatim: "\($0.formatted()) px").tag($0) }
        }
        .id(accent)  // A menu picker keeps the tint it was built with.
        .accessibilityIdentifier(identifier)
    }
    private func footnote(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }
}

/// The licences that ship in the bundle: the app's GPLv3, the spektrafilm profile
/// licence (CC BY-SA 4.0) and the third-party notices.
private struct LicensesView: View {
    private static let documents = [
        ("SpektraCam · GPLv3", "LICENSE"),
        ("spektrafilm · CC BY-SA 4.0", "SPEKTRAFILM_LICENSE"),
        ("Colour · Random123", "ThirdPartyNotices"),
        ("Inter · SIL OFL 1.1", "INTER_LICENSE"),
    ]
    var body: some View {
        List {
            ForEach(Self.documents, id: \.1) { title, resource in
                NavigationLink(title) { LicenseText(title: title, resource: resource) }
            }
            Link(
                String(localized: "about.source_code", defaultValue: "Source Code"),
                destination: AppLinks.project)
        }
        .navigationTitle(String(localized: "about.licenses", defaultValue: "Licenses"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseText: View {
    let title: String
    let resource: String
    @State private var text = ""
    var body: some View {
        ScrollView {
            Text(text).font(.caption.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task {
            guard let url = Bundle.main.url(forResource: resource, withExtension: "txt") else { return }
            text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
    }
}
