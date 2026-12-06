import SwiftUI

/// Browse the album without loading full-resolution data for each thumbnail.
struct PhotoDetailView: View {
    @AppStorage(PreviewQuality.libraryKey) private var previewMaximum = PreviewQuality.defaultMaximum
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let library: PhotoLibrary
    let filter: LibraryFilter
    var sortOrder: LibrarySortOrder = .dateCaptured
    var isPresentingEditor = false
    var openEditor: (EditorSession, UUID, String?) -> Void = { _, _, _ in }
    @State private var selectedID: UUID
    @State private var sourceLens: String?
    private var displayMetadata: PhotoMetadata {
        var result = photo?.metadata ?? PhotoMetadata()
        if result.lens == nil { result.lens = sourceLens }
        return result
    }
    @State private var histogram = PhotoHistogram.empty
    @State private var originalHistogram = PhotoHistogram.empty
    @State private var showOriginal = false
    @State private var image: UIImage?
    @State private var imageIdentity: String?
    @State private var rawTemperature: Double?
    @State private var export: ExportRequest?
    @State private var working = false
    @State private var historyWorking = false
    @State private var failure: String?
    @State private var layout = WorkspaceLayout.stacked
    @State private var viewportSize = CGSize(width: 393, height: 800)
    @State private var systemVerticalBar = false
    @State private var infoExpanded = false
    @State private var navBarMargin: CGFloat? = nil
    @State private var showPasteLook = false
    @State private var showSaveFormula = false
    @State private var formulaImporter = FormulaImportController()
    private struct ExportRequest: Identifiable {
        let id = UUID()
        let session: EditorSession?
        let originalURL: URL
        let sourceFilename: String
    }
    private var photo: LibraryPhoto? { library.photo(selectedID) }
    private var photos: [LibraryPhoto] { library.filteredPhotos(filter, sortOrder: sortOrder) }
    private var viewerBottomInset: CGFloat { photos.isEmpty ? 12 : 76 }
    private var viewerZoomedBottomInset: CGFloat {
        (layout == .sideBySide && !systemVerticalBar) ? 76 : 128
    }
    private var isShowingOriginal: Bool { showOriginal && photo?.hasEdits == true }
    private var usesPortraitReference: Bool {
        layout == .stacked && !systemVerticalBar
    }
    private var outerMargin: CGFloat {
        if let navBarMargin { return navBarMargin }
        return WorkspaceGrid.defaultOuterMargin(
            width: viewportSize.width, systemVerticalBar: systemVerticalBar,
            isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    init(
        library: PhotoLibrary, id: UUID, filter: LibraryFilter = .all,
        sortOrder: LibrarySortOrder = .dateCaptured,
        isPresentingEditor: Bool = false,
        openEditor: @escaping (EditorSession, UUID, String?) -> Void = { _, _, _ in }
    ) {
        self.library = library
        self.filter = filter
        self.sortOrder = sortOrder
        self.isPresentingEditor = isPresentingEditor
        self.openEditor = openEditor
        _selectedID = State(initialValue: id)
    }
    var body: some View {
        ZStack {
            AlbumPager(
                photos: photos, images: library.images, selection: $selectedID,
                bottomInset: viewerBottomInset, zoomedBottomInset: viewerZoomedBottomInset,
                usePortraitReference: usesPortraitReference,
                showOriginal: isShowingOriginal)
            if working { ProgressView().padding().background(.regularMaterial, in: .capsule) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PhotoTheme.canvas)
        .onNavigationBarMargin { navBarMargin = $0 }
        .overlay(alignment: .topLeading) {
            if library.pasteUndo?.contains(selectedID) == true && !infoExpanded {
                undoPasteButton
                    .padding(
                        .top,
                        WorkspaceGrid.topOverlayOffset + PhotoInfoPanel.collapsedHeight
                            + WorkspaceGrid.belowBubbleSpacing
                    )
                    .padding(.leading, outerMargin)
            }
        }
        .overlay(alignment: .topTrailing) {
            if photo?.hasEdits == true {
                compareButton
                    .padding(
                        .top,
                        WorkspaceGrid.topOverlayOffset + PhotoInfoPanel.collapsedHeight
                            + WorkspaceGrid.belowBubbleSpacing
                    )
                    .padding(.trailing, outerMargin)
                    .opacity(infoExpanded ? 0 : 1)
                    .allowsHitTesting(!infoExpanded)
                    .accessibilityHidden(infoExpanded)
            }
        }
        .overlay(alignment: .bottom) {
            viewerBottomDock
                .padding(.horizontal, outerMargin)
                .padding(.bottom, 4)
        }
        .onSystemVerticalBar { systemVerticalBar = $0 }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            layout = WorkspaceLayout(size)
            viewportSize = size
        }
        .overlay(alignment: .top) {
            if let photo {
                let recipe = savedRecipe
                let titles = EditRecipe.infoTitles(
                    recipe, luts: library.luts, isRAW: photo.isRAW,
                    formatLabel: photo.metadata.formatLabel)
                PhotoInfoPanel(
                    title: titles.title, subtitle: titles.subtitle, metadata: displayMetadata,
                    location: photo.locationName,
                    histogram: isShowingOriginal ? originalHistogram : histogram,
                    identifier: "photo",
                    onExpandedChange: { infoExpanded = $0 },
                    maxExpandedHeight: max(
                        200,
                        viewportSize.height - PhotoInfoPanel.collapsedHeight - 76
                    ),
                    look: LookActions(
                        canCopy: photo.hasEdits && !working,
                        canPaste: library.copiedLook != nil && !working,
                        canUndo: library.pasteUndo?.contains(photo.id) == true && !working,
                        copy: {
                            do { try library.copyLook(from: photo.id) } catch {
                                failure = error.localizedDescription
                            }
                        },
                        paste: { showPasteLook = true }, undo: undoPaste),
                    formulae: FormulaStrip(
                        library: library, photo: photo,
                        activeFormulaID: savedRecipe?.appliedFormula?.id,
                        canSave: photo.hasEdits && !working,
                        canImport: !working, identifier: "photo", importer: $formulaImporter,
                        apply: applyFormula, save: { showSaveFormula = true })
                )
                .frame(maxWidth: .infinity)
                .padding(.horizontal, outerMargin)
                .padding(.top, WorkspaceGrid.topOverlayOffset)
            }
        }
        .navigationTitle(String(localized: "photo.photo", defaultValue: "Photo"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.navigationStack)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let photo { PhotoBanner(photo: photo) }
            }
            PhotoWorkspaceCameraToolbar()
            viewerBottomBar
        }
        .formulaImportHost(library: library, controller: $formulaImporter)
        .task(id: "\(selectedID)-\(photo?.renderKey ?? "")-\(previewMaximum)") {
            await loadPreview()
        }
        .task(id: "\(selectedID)-\(isShowingOriginal)-\(previewMaximum)") {
            guard isShowingOriginal, let photo else { return }
            do {
                let frame = try await library.images.image(photo.originalSnapshot, thumbnail: false)
                try Task.checkCancellation()
                let stats = await HistogramWorker.shared.make(frame, roi: nil)
                if !Task.isCancelled { originalHistogram = stats }
            } catch {
                if !Task.isCancelled { originalHistogram = .empty }
            }
        }
        .task(id: selectedID) {
            sourceLens = nil
            if let photo {
                let lens = await library.files.lensName(photo)
                guard !Task.isCancelled, photo.id == selectedID else { return }
                sourceLens = lens
                library.resolveLocationIfNeeded(for: photo.id)
            }
        }
        .task(id: "\(selectedID)-\(photo?.renderKey ?? "")") {
            await library.loadHistory(for: selectedID)
        }
        .onChange(of: selectedID) { _, _ in
            image = nil
            histogram = .empty
            originalHistogram = .empty
            showOriginal = false
            rawTemperature = nil
        }
        .onChange(of: photo?.hasEdits) { _, hasEdits in
            if hasEdits != true {
                showOriginal = false
                originalHistogram = .empty
            }
        }
        .onDisappear {
            if !isPresentingEditor && export == nil {
                Task { await library.files.discardPreparedPhoto() }
            }
        }
        .sheet(item: $export) { request in
            if let session = request.session {
                ExportPanel(session: session)
            } else {
                ExportPanel(originalURL: request.originalURL, sourceFilename: request.sourceFilename)
            }
        }
        .sheet(isPresented: $showPasteLook) {
            if let clip = library.copiedLook {
                PasteLookSheet(library: library, clip: clip, paste: pasteLook)
            }
        }
        .sheet(isPresented: $showSaveFormula) {
            if let recipe = savedRecipe {
                SaveFormulaSheet(library: library, recipe: recipe, neutralTemperature: rawTemperature)
            }
        }
        .failureAlert(String(localized: "photo.photo", defaultValue: "Photo"), message: $failure)
    }
    private func pasteLook(_ parts: Set<EditRecipe.Part>) {
        let id = selectedID
        working = true
        Task {
            defer { working = false }
            do {
                if try await library.pasteLook(parts, to: [id]).skipped > 0 {
                    failure = String(
                        localized: "look.paste.skipped",
                        defaultValue: "Photos edited with an older film model were skipped.")
                }
            } catch { failure = error.localizedDescription }
        }
    }
    private func applyFormula(_ formula: Formula) {
        let id = selectedID
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                if try await library.applyFormula(formula, to: [id]).skipped > 0 {
                    failure = String(
                        localized: "look.paste.skipped",
                        defaultValue: "Photos edited with an older film model were skipped.")
                }
            } catch { failure = error.localizedDescription }
        }
    }
    private func undoPaste() {
        working = true
        Task {
            defer { working = false }
            do { try await library.undoPaste() } catch { failure = error.localizedDescription }
        }
    }
    private var compareTitle: String {
        isShowingOriginal
            ? String(localized: "editor.show_edited", defaultValue: "Show Edited")
            : String(localized: "editor.show_original", defaultValue: "Show Original")
    }
    private var developCapsuleButton: some View {
        Button {
            prepareEditor(exporting: false)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "camera.filters")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 15, weight: .semibold))
                Text(String(localized: "editor.develop", defaultValue: "Develop"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(DevelopToolbarCapsuleButtonStyle())
        .disabled(working)
        .accessibilityLabel(String(localized: "editor.develop", defaultValue: "Develop"))
        .accessibilityIdentifier("photo.develop")
    }
    private var compareButton: some View {
        Button(compareTitle, systemImage: "square.on.square") {
            showOriginal.toggle()
            Haptics.selection()
        }
        .photoActionStyle(selected: isShowingOriginal)
        .disabled(working)
        .accessibilityAddTraits(isShowingOriginal ? .isSelected : [])
        .accessibilityLabel(compareTitle)
        .accessibilityIdentifier("photo.compare")
    }
    private var undoPasteButton: some View {
        Button(action: undoPaste) {
            Label(
                String(localized: "editor.undo", defaultValue: "Undo"),
                systemImage: "arrow.uturn.backward")
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .adaptiveGlassCapsule(interactive: true)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityIdentifier("photo.look.undo")
    }
    @ViewBuilder private var viewerBottomDock: some View {
        if layout == .sideBySide && !systemVerticalBar {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    Color.clear.frame(width: 132, height: 1).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    PhotoFilmstrip(photos: photos, images: library.images, selection: $selectedID)
                        .disabled(working)
                    Spacer(minLength: 0)
                    developCapsuleButton
                }
                HStack(alignment: .center, spacing: 12) {
                    Spacer(minLength: 0)
                    PhotoFilmstrip(photos: photos, images: library.images, selection: $selectedID)
                        .disabled(working)
                    developCapsuleButton
                }
            }
        } else {
            VStack(spacing: 8) {
                developCapsuleButton
                PhotoFilmstrip(photos: photos, images: library.images, selection: $selectedID)
                    .disabled(working)
            }
        }
    }
    @ToolbarContentBuilder private var viewerBottomBar: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button(String(localized: "common.export", defaultValue: "Export"), systemImage: "square.and.arrow.up") {
                prepareEditor(exporting: true)
            }
            .disabled(working).accessibilityIdentifier("photo.export")
        }
        ToolbarItem(placement: .bottomBar) {
            let starred = photo?.isStarred == true
            Button(
                starred
                    ? String(localized: "library.unstar", defaultValue: "Unstar")
                    : String(localized: "library.star", defaultValue: "Star"),
                systemImage: starred ? "star.fill" : "star"
            ) {
                do {
                    try library.toggleStar(for: selectedID)
                    Haptics.selection()
                } catch { failure = error.localizedDescription }
            }
            .disabled(working || photo == nil).accessibilityIdentifier("photo.star")
            .accessibilityValue(
                starred
                    ? String(localized: "library.filter.starred", defaultValue: "Starred")
                    : String(localized: "library.not_starred", defaultValue: "Not starred")
            )
        }
        AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            WorkspaceHistoryMenu(
                title: String(localized: "editor.history", defaultValue: "History"),
                identifier: "photo.revert",
                placement: .systemBar,
                sections: photoHistorySections
            )
            .disabled(working || !canOpenPhotoHistory)
            PhotoDeleteButton(
                canDelete: !working && photo != nil,
                action: deletePhoto
            )
            .id(selectedID)
        }
    }
    private var savedRecipe: EditRecipe? {
        photo?.recipeData.flatMap { try? JSONDecoder().decode(EditRecipe.self, from: $0) }
    }
    private var photoHistory: PhotoHistorySnapshot? {
        library.cachedHistory(for: selectedID)
    }
    private var canOpenPhotoHistory: Bool {
        photo?.hasEdits == true || photoHistory?.canUndo == true || photoHistory?.canRedo == true
    }
    private var photoHistorySections: [[WorkspaceHistoryItem]] {
        let recipe = savedRecipe
        let imageSize = photo.map { CGSize(width: $0.metadata.width, height: $0.metadata.height) } ?? .zero
        return WorkspaceHistoryMenu.masterSections(
            canUndo: photoHistory?.canUndo == true,
            canRedo: photoHistory?.canRedo == true,
            canResetCrop: recipe?.canResetCrop(imageSize: imageSize) == true,
            canResetEditor: recipe?.hasActiveEditorEdits == true,
            canResetDarkroom: recipe?.hasAnyDarkroomEdits == true,
            canRevertToOriginal: photo?.hasEdits == true,
            undo: { runPhotoHistoryAction { try await library.undoPhoto($0) } },
            redo: { runPhotoHistoryAction { try await library.redoPhoto($0) } },
            resetCrop: { runPhotoHistoryAction { try await library.resetPhotoCrop($0) } },
            resetEditor: { runPhotoHistoryAction { try await library.resetPhotoEditor($0) } },
            resetDarkroom: { runPhotoHistoryAction { try await library.resetPhotoDarkroom($0) } },
            revertToOriginal: { runPhotoHistoryAction { try await library.revertPhotoToOriginal($0) } }
        )
    }
    private func runPhotoHistoryAction(_ action: @escaping @MainActor (UUID) async throws -> Void) {
        let id = selectedID
        guard !working && !historyWorking else { return }
        historyWorking = true
        Task {
            defer { historyWorking = false }
            do {
                try await action(id)
                Haptics.selection()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
    private func loadPreview() async {
        guard let photo else { return }
        do {
            let frame = try await library.images.image(photo, thumbnail: false)
            try Task.checkCancellation()
            image = UIImage(cgImage: frame)
            imageIdentity = "\(photo.id)-\(photo.renderKey)"
            let roi = savedRecipe?.presentationImageRect(
                in: CGSize(width: frame.width, height: frame.height),
                sourceSize: CGSize(width: photo.metadata.width, height: photo.metadata.height))
            let stats = await HistogramWorker.shared.make(frame, roi: roi)
            if !Task.isCancelled { histogram = stats }
            // The precise viewer is already visible. Prepare one neutral source after
            // a short pause; fast paging cancels this before another RAW decode starts.
            if photo.hasEdits {
                try await Task.sleep(for: .milliseconds(150))
                if let decoded = try? await library.files.decodedPhoto(photo),
                    !Task.isCancelled, photo.id == selectedID
                {
                    rawTemperature = decoded.rawTemperature
                }
            }
        } catch { if !Task.isCancelled { histogram = .empty } }
    }
    private func deletePhoto() {
        guard !working && !historyWorking else { return }
        let id = selectedID
        let album = photos.map(\.id)
        let index = album.firstIndex(of: id) ?? 0
        let next = album.dropFirst(index + 1).first ?? album.prefix(index).last
        working = true
        Task {
            defer { working = false }
            do {
                try await library.delete([id])
                if let next { selectedID = next } else { dismiss() }
            } catch { failure = error.localizedDescription }
        }
    }
    private func prepareEditor(exporting: Bool) {
        guard !working && !historyWorking, let photo else { return }
        showOriginal = false
        do {
            let recipe = try library.recipe(photo.id)
            if exporting && recipe == nil {
                export = ExportRequest(session: nil, originalURL: library.files.sourceURL(photo), sourceFilename: photo.filename)
                return
            }
            if let recipe, recipe.upstreamRevision != EditRecipe().upstreamRevision {
                throw LibraryFiles.Failure.image
            }
            working = true
            Task {
                do {
                    let neutral = !photo.hasEdits && imageIdentity == "\(photo.id)-\(photo.renderKey)"
                        ? image?.cgImage : nil
                    let imported = try await library.files.decodedPhoto(photo, neutralPreview: neutral)
                    guard selectedID == photo.id else {
                        working = false
                        return
                    }
                    rawTemperature = imported.rawTemperature
                    let session = EditorSession(
                        photo: imported, recipe: recipe, luts: library.luts,
                        resources: library.images.resources, sourceFilename: photo.filename,
                        captureDate: photo.date, metadata: photo.metadata)
                    if let image, photo.hasEdits, recipe?.filmEdgeLayout == nil, recipe?.printLayout == nil,
                        recipe?.activeCleanPrintDistress == nil {
                        session.displayImage = image
                    }
                    if exporting {
                        working = false
                        export = ExportRequest(
                            session: session, originalURL: library.files.sourceURL(photo), sourceFilename: photo.filename)
                    } else {
                        let historySnapshot = await library.loadHistory(for: photo.id)
                        guard selectedID == photo.id else {
                            working = false
                            return
                        }
                        session.restoreHistorySnapshot(historySnapshot)
                        session.recipeDidChange = { recipe, immediate in
                            library.queueRecipe(recipe, for: photo.id, immediate: immediate)
                        }
                        session.historyDidChange = { snapshot, immediate in
                            library.updateHistory(snapshot, for: photo.id, persist: immediate)
                        }
                        working = false
                        openEditor(session, photo.id, photo.locationName)
                    }
                } catch {
                    working = false
                    failure = error.localizedDescription
                }
            }
        } catch { failure = error.localizedDescription }
    }
}

private struct DevelopToolbarCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(
                isEnabled ? AnyShapeStyle(.onAccent) : AnyShapeStyle(Color.secondary.opacity(0.42))
            )
            .padding(.horizontal, 18)
            .frame(height: 44)
            .modifier(DevelopCapsuleGlassModifier(isEnabled: isEnabled))
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(.capsule)
    }
}

private struct DevelopCapsuleGlassModifier: ViewModifier {
    let isEnabled: Bool
    @Environment(\.appAccent) private var accent

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .background(accent.color, in: .capsule)
                .overlay {
                    Capsule().strokeBorder(
                        Color.white.opacity(accent == .mono ? 0.14 : 0.22),
                        lineWidth: 0.75
                    )
                }
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        } else if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: .capsule)
        }
    }
}

/// Capture details stay visible without opening the information panel.
private struct PhotoBanner: View {
    let photo: LibraryPhoto
    private var title: String {
        photo.locationName ?? photo.date.formatted(date: .long, time: .omitted)
    }
    private var detail: String {
        photo.date.formatted(
            date: photo.locationName == nil ? .omitted : .abbreviated, time: .shortened)
    }
    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityIdentifier(
                "photo.banner.title")
            HStack(spacing: 5) {
                Text(detail).font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier(
                    "photo.banner.date")
                if photo.isRAW { PhotoBadge(text: "RAW", compact: true) }
                if photo.isStarred { PhotoBadge(symbol: "star.fill", compact: true) }
                if photo.hasEdits { PhotoBadge(symbol: PhotoBadge.editedSymbol, compact: true) }
            }
        }.lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct PhotoDeleteButton: View {
    let canDelete: Bool
    let action: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        Button(role: .destructive) {
            confirmDelete = true
        } label: {
            Label(
                String(localized: "common.delete", defaultValue: "Delete"),
                systemImage: "trash")
        }
        .accessibilityLabel(String(localized: "common.delete", defaultValue: "Delete"))
        .accessibilityIdentifier("photo.delete")
        .disabled(!canDelete)
        .confirmationDialog(
            String(localized: "photo.delete_confirm", defaultValue: "Delete Photo?"),
            isPresented: $confirmDelete,
            titleVisibility: .hidden
        ) {
            Button(
                String(localized: "photo.delete_photo", defaultValue: "Delete Photo"),
                role: .destructive,
                action: action
            )
        }
    }
}

/// Each page loads a cached preview; full originals stay outside the paging view.
struct AlbumPhotoPage: View {
    @AppStorage(PreviewQuality.libraryKey) private var previewMaximum = PreviewQuality.defaultMaximum
    let photo: LibraryPhoto
    let images: LibraryImages
    var bottomInset: CGFloat = 132
    var zoomedBottomInset: CGFloat = 132
    var usePortraitReference = true
    var showOriginal = false
    @State private var image: UIImage?
    @State private var failure: String?
    @State private var retry = 0
    private var displayedPhoto: LibraryPhoto {
        (showOriginal && photo.hasEdits) ? photo.originalSnapshot : photo
    }
    var body: some View {
        let target = displayedPhoto
        Group {
            if let image {
                PhotoViewport(
                    image: image, topInset: PhotoInfoPanel.collapsedHeight + 4,
                    bottomInset: bottomInset, zoomedBottomInset: zoomedBottomInset,
                    edited: target.hasEdits, topAligned: false,
                    usePortraitReference: usePortraitReference)
            } else if let failure {
                ContentUnavailableView {
                    Label(
                        String(
                            localized: "photo.load_failed",
                            defaultValue: "Couldn’t show photo"),
                        systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure)
                } actions: {
                    Button(String(localized: "common.retry", defaultValue: "Retry")) { retry += 1 }
                }
            } else {
                ProgressView(
                    String(localized: "photo.loading", defaultValue: "Loading photo…"))
            }
        }
        .task(id: "\(target.renderKey)-\(retry)-\(previewMaximum)") {
            do {
                if image == nil, let thumbnail = await images.cachedThumbnail(target) {
                    try Task.checkCancellation()
                    image = UIImage(cgImage: thumbnail)
                }
                let frame = try await images.image(target, thumbnail: false)
                try Task.checkCancellation()
                image = UIImage(cgImage: frame)
                failure = nil
            } catch {
                if !Task.isCancelled { image = nil; failure = error.localizedDescription }
            }
        }
    }
}
