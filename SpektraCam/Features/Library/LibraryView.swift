import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum LibraryRoute: Hashable, Sendable {
    case photo(UUID)
    case editor(UUID)
}

struct LibraryView: View {
    let library: PhotoLibrary
    @Binding var path: [LibraryRoute]
    var scrollToLatestRequest = 0
    @State private var filter = LibraryFilter.all
    @AppStorage(LibrarySortOrder.storageKey) private var sortOrderRaw = LibrarySortOrder.dateCaptured.rawValue
    @AppStorage("library.columnCount") private var storedColumnCount = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var importSource: ImportSource?
    @State private var working = false
    @State private var progress = ""
    @State private var failure: String?
    @State private var confirmDelete = false
    @State private var confirmRevert = false
    @State private var duplicateDeletedIDs: Set<UUID> = []
    @State private var confirmRecoverDuplicate = false
    @State private var showLUTs = false
    @State private var showInformation = false
    @State private var importFilesAfterInfo = false
    @State private var handledCameraRequest = 0
    @State private var scrollRevision = 0
    @State private var batchRequest: BatchRequest?
    @State private var pasteTargets: Set<UUID> = []
    @State private var showPasteLook = false
    @State private var systemVerticalBar = false
    @State private var navBarMargin: CGFloat? = nil
    @State private var galleryWidth: CGFloat = 393
    @State private var editorRoutes: [UUID: EditorRoute] = [:]
    @Environment(\.openCamera) private var openCamera
    private var outerMargin: CGFloat {
        if systemVerticalBar { return 16 }
        if let navBarMargin { return navBarMargin }
        return WorkspaceGrid.defaultOuterMargin(
            width: galleryWidth, systemVerticalBar: systemVerticalBar,
            isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }
    private struct EditorRoute {
        let session: EditorSession
        let photoID: UUID
        let locationName: String?
    }
    private var hasEditorInPath: Bool {
        path.contains {
            if case .editor = $0 { return true }
            return false
        }
    }
    private struct BatchRequest: Identifiable {
        let id = UUID()
        let items: [BatchExportItem]
    }
    private enum ImportSource { case photos, files }
    private var sortOrder: LibrarySortOrder {
        LibrarySortOrder(rawValue: sortOrderRaw) ?? .dateCaptured
    }
    private var columnTiers: [Int] {
        horizontalSizeClass == .regular ? [3, 5, 7] : [2, 3, 5]
    }
    private var resolvedColumnCount: Int {
        let tiers = columnTiers
        let defaultCount = horizontalSizeClass == .regular ? 5 : 3
        guard storedColumnCount > 0 else { return defaultCount }
        return tiers.min(by: { abs($0 - storedColumnCount) < abs($1 - storedColumnCount) }) ?? defaultCount
    }
    private var showsDayHeaders: Bool {
        sortOrder == .dateCaptured && resolvedColumnCount != columnTiers.last
    }
    private var snapshot: PhotoLibrary.FilterSnapshot {
        library.grouped(for: filter, sortOrder: sortOrder)
    }
    private var visible: [LibraryPhoto] { snapshot.visible }
    private var sections: [(day: Date, photos: [LibraryPhoto])] { snapshot.sections }
    private func presented(_ source: ImportSource) -> Binding<Bool> {
        Binding(
            get: { importSource == source },
            set: {
                if $0 {
                    importSource = source
                } else if importSource == source {
                    importSource = nil
                }
            })
    }
    var body: some View {
        NavigationStack(path: $path) {
            gallery
                .overlay(alignment: .bottomTrailing) {
                    CameraButton(prominent: true)
                        .padding(
                            .trailing,
                            systemVerticalBar ? 16 : (horizontalSizeClass == .regular ? 8 : 26)
                        )
                        .padding(.bottom, systemVerticalBar ? 16 : 12)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if width > 0 { galleryWidth = width }
                }
                .onNavigationBarMargin { navBarMargin = $0 }
                .onSystemVerticalBar { systemVerticalBar = $0 }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 6) {
                        if let undo = library.pasteUndo {
                            HStack(spacing: 8) {
                                Text(
                                    String(
                                        localized: "look.pasted_count",
                                        defaultValue: "Look applied to \(undo.count) photos")
                                )
                                .font(.footnote)
                                .lineLimit(1)
                                Button(String(localized: "editor.undo", defaultValue: "Undo")) {
                                    working = true
                                    Task {
                                        do { try await library.undoPaste() } catch {
                                            failure = error.localizedDescription
                                        }
                                        working = false
                                    }
                                }
                                .capsuleActionButton()
                                .disabled(working)
                                .accessibilityIdentifier("library.look.undo")
                            }
                            .padding(.leading, 14)
                            .padding(.trailing, 6)
                            .padding(.vertical, 5)
                            .adaptiveGlassCapsule(interactive: true)
                        }
                        let countLabel = Text(
                            selecting
                                ? String(
                                    localized: "library.selected",
                                    defaultValue: "\(selection.count) selected")
                                : String(
                                    localized: "library.photo_count",
                                    defaultValue: "\(visible.count) photos")
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("library.count")
                        if visible.isEmpty {
                            countLabel
                        } else {
                            countLabel.adaptiveGlassCapsule()
                        }
                    }
                    .padding(.bottom, 6)
                }
                .sheet(isPresented: $showInformation, onDismiss: {
                    if importFilesAfterInfo {
                        importFilesAfterInfo = false
                        importSource = .files
                    }
                }) {
                    AppInformationView(library: library, importFiles: { importFilesAfterInfo = true })
                }
                .sheet(isPresented: $showLUTs) { LibraryManagerView(library: library) }
                .sheet(item: $batchRequest) { request in
                    BatchExportPanel(items: request.items, library: library)
                }
                .sheet(isPresented: $showPasteLook) {
                    if let clip = library.copiedLook {
                        PasteLookSheet(
                            library: library, clip: clip, count: pasteTargets.count, paste: pasteLook)
                    }
                }
                .navigationTitle(String(localized: "library.library", defaultValue: "Library"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(
                            String(
                                localized: "library.about_and_settings",
                                defaultValue: "About and Settings"), systemImage: "info"
                        ) { showInformation = true }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle)
                        .accessibilityIdentifier("library.info")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker(
                                String(localized: "library.show", defaultValue: "Show"),
                                selection: $filter
                            ) {
                                ForEach(LibraryFilter.allCases) { Text($0.title).tag($0) }
                            }
                            Divider()
                            Picker(
                                String(localized: "library.sort", defaultValue: "Sort"),
                                selection: $sortOrderRaw
                            ) {
                                ForEach(LibrarySortOrder.allCases) {
                                    Text($0.title).tag($0.rawValue)
                                }
                            }
                        } label: {
                            Label(
                                String(localized: "library.filter", defaultValue: "Filter"),
                                systemImage: filter == .all
                                    ? "line.3.horizontal.decrease"
                                    : "line.3.horizontal.decrease.circle.fill")
                        }
                        .accessibilityIdentifier("library.filter").disabled(working)
                    }
                    AdaptiveToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            selecting.toggle()
                            selection.removeAll()
                        } label: {
                            // A side bar shows symbols; a top bar has room for the word.
                            if selecting {
                                Image(systemName: "xmark")
                            } else if systemVerticalBar {
                                Label(
                                    String(localized: "common.select", defaultValue: "Select"),
                                    systemImage: "checkmark.circle")
                            } else {
                                Text(String(localized: "common.select", defaultValue: "Select"))
                            }
                        }
                        .buttonBorderShape(selecting ? .circle : .capsule)
                        .accessibilityLabel(
                            selecting
                                ? String(
                                    localized: "library.cancel_selection",
                                    defaultValue: "Cancel Selection")
                                : String(localized: "common.select", defaultValue: "Select")
                        )
                        .accessibilityIdentifier("library.select").disabled(
                            working || visible.isEmpty)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        if selecting {
                            Button(
                                String(localized: "common.export", defaultValue: "Export"),
                                systemImage: "square.and.arrow.up"
                            ) {
                                do {
                                    try library.flushPending()
                                    let items = try library.photos.filter {
                                        selection.contains($0.id)
                                    }.map {
                                        BatchExportItem(
                                            id: $0.id, name: $0.filename,
                                            source: library.files.sourceURL($0),
                                            recipe: try library.recipe($0.id),
                                            width: $0.metadata.width, height: $0.metadata.height,
                                            date: $0.date, metadata: $0.metadata)
                                    }
                                    if !items.isEmpty { batchRequest = BatchRequest(items: items) }
                                } catch { failure = error.localizedDescription }
                            }.disabled(working || selection.isEmpty).accessibilityIdentifier(
                                "library.export")
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        if selecting {
                            Menu {
                                Button(
                                    String(localized: "look.copy", defaultValue: "Copy Look"),
                                    systemImage: "slider.horizontal.2.square.on.square"
                                ) { if let id = selection.first { copyLook(id) } }
                                .disabled(
                                    selection.count != 1
                                        || selection.first.flatMap(library.photo)?.hasEdits != true
                                )
                                .accessibilityIdentifier("library.look.copy")
                                Button(
                                    String(localized: "look.paste", defaultValue: "Paste Look…"),
                                    systemImage: "slider.horizontal.2.square.badge.arrow.down"
                                ) {
                                    pasteTargets = selection
                                    showPasteLook = true
                                }
                                .disabled(library.copiedLook == nil || selection.isEmpty)
                                .accessibilityIdentifier("library.look.paste")
                                formulaMenu { selection }
                            } label: {
                                Label(
                                    String(localized: "part.look", defaultValue: "Look"),
                                    systemImage: "slider.horizontal.2.square.on.square")
                            }
                            .disabled(working || selection.isEmpty).accessibilityIdentifier("library.look")
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        if selecting {
                            let allStarred = !selection.isEmpty && selection.allSatisfy {
                                library.photo($0)?.isStarred == true
                            }
                            Button(
                                allStarred
                                    ? String(localized: "library.unstar", defaultValue: "Unstar")
                                    : String(localized: "library.star", defaultValue: "Star"),
                                systemImage: allStarred ? "star.slash" : "star"
                            ) {
                                do {
                                    try library.setStarred(!allStarred, for: selection)
                                    Haptics.selection()
                                } catch { failure = error.localizedDescription }
                            }
                            .disabled(working || selection.isEmpty)
                            .accessibilityIdentifier("library.star")
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        if selecting {
                            Button(
                                String(localized: "common.revert", defaultValue: "Revert"),
                                systemImage: "arrow.uturn.backward"
                            ) { confirmRevert = true }
                            .accessibilityIdentifier("library.revert")
                            .disabled(
                                working || selection.isDisjoint(with: snapshot.editedIDs)
                            )
                            .confirmationDialog(
                                String(
                                    localized: "library.revert_confirm",
                                    defaultValue: "Revert selected photos?"),
                                isPresented: $confirmRevert,
                                titleVisibility: .visible
                            ) {
                                Button(
                                    String(
                                        localized: "library.revert_to_original",
                                        defaultValue: "Revert to Original"), role: .destructive
                                ) {
                                    let ids = selection
                                    working = true
                                    Task {
                                        do { try await library.revert(ids) } catch {
                                            failure = error.localizedDescription
                                        }
                                        working = false
                                    }
                                }
                            } message: {
                                Text(
                                    String(
                                        localized:
                                            "library.revert_message",
                                        defaultValue: "Removes edits from selected photos."))
                            }
                        } else {
                            Button {
                                importSource = .photos
                            } label: {
                                Label(
                                    String(localized: "common.import", defaultValue: "Import"),
                                    systemImage: "plus")
                            }
                            .accessibilityIdentifier("library.import").disabled(working)
                            .accessibilityHint(String(localized: "library.from_photos", defaultValue: "From Photos"))
                        }
                    }
                    AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            showLUTs = true
                        } label: {
                            if systemVerticalBar || selecting {
                                Label(
                                    String(localized: "formula.formulae", defaultValue: "Formulae"),
                                    systemImage: "flask")
                            } else {
                                Text(String(localized: "formula.formulae", defaultValue: "Formulae"))
                                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            }
                        }
                        .accessibilityHint(
                            String(localized: "formula.manager", defaultValue: "Formulae and LUTs")
                        )
                        .accessibilityIdentifier("library.formulae").disabled(working)
                    }
                    AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button(
                            String(localized: "common.delete", defaultValue: "Delete"),
                            systemImage: "trash", role: .destructive
                        ) { confirmDelete = true }
                        .accessibilityIdentifier("library.delete")
                        .disabled(!selecting || selection.isEmpty || working)
                        .confirmationDialog(
                            String(
                                localized: "library.delete_confirm",
                                defaultValue: "Delete \(selection.count) photos?"),
                            isPresented: $confirmDelete,
                            titleVisibility: .hidden
                        ) {
                            Button(
                                selection.count == 1
                                    ? String(localized: "photo.delete_photo", defaultValue: "Delete Photo")
                                    : String(
                                        localized: "library.delete_photos_count",
                                        defaultValue: "Delete \(selection.count) Photos"),
                                role: .destructive
                            ) {
                                let ids = selection
                                working = true
                                Task {
                                    do {
                                        try await library.delete(ids)
                                        selection.removeAll()
                                        selecting = false
                                    } catch { failure = error.localizedDescription }
                                    working = false
                                }
                            }
                        }
                    }
                }
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .photo(let id):
                        PhotoDetailView(
                            library: library, id: id, filter: filter, sortOrder: sortOrder,
                            isPresentingEditor: hasEditorInPath
                        ) { session, photoID, locationName in
                            let routeID = UUID()
                            editorRoutes[routeID] = EditorRoute(
                                session: session, photoID: photoID, locationName: locationName)
                            path.append(.editor(routeID))
                        }
                    case .editor(let routeID):
                        if let entry = editorRoutes[routeID] {
                            EditorView(
                                session: entry.session, locationName: entry.locationName,
                                photoID: entry.photoID, library: library
                            ) {
                                let recipe = entry.session.hasEdits ? entry.session.recipe : nil
                                try await library.finishEditing(
                                    entry.photoID, recipe: recipe,
                                    historySnapshot: entry.session.currentHistorySnapshot)
                            }
                        } else {
                            Color.clear.onAppear {
                                path.removeAll { $0 == .editor(routeID) }
                            }
                        }
                    }
                }
                .onChange(of: path) { _, current in
                    let active = Set(
                        current.compactMap { route -> UUID? in
                            if case .editor(let id) = route { return id }
                            return nil
                        })
                    for key in editorRoutes.keys where !active.contains(key) {
                        editorRoutes.removeValue(forKey: key)
                    }
                }
                .sheet(isPresented: presented(.photos)) {
                    PhotoImportPicker(importedIdentifiers: library.importedAssetIdentifiers) { photos in
                        Task { await importPhotos(photos) }
                    }
                }
                .fileImporter(
                    isPresented: presented(.files), allowedContentTypes: [.image],
                    allowsMultipleSelection: true
                ) { result in
                    switch result {
                    case .success(let urls): Task { await importFiles(urls) }
                    case .failure(let error): failure = error.localizedDescription
                    }
                }
                .onChange(of: scrollToLatestRequest) { _, _ in
                    filter = .all
                    selecting = false
                    selection.removeAll()
                    scrollRevision += 1
                }
                .onChange(of: sortOrderRaw) { _, _ in
                    scrollRevision += 1
                }
                .onChange(of: filter) { _, _ in
                    selection.removeAll()
                    scrollRevision += 1
                }

                .failureAlert(String(localized: "library.library", defaultValue: "Library"), message: $failure)
                .confirmationDialog(
                    duplicateDeletedIDs.count == 1
                        ? String(
                            localized: "recently_deleted.duplicate_title_one",
                            defaultValue: "Photo Is in Recently Deleted")
                        : String(
                            localized: "recently_deleted.duplicate_title_many",
                            defaultValue: "\(duplicateDeletedIDs.count) Photos Are in Recently Deleted"),
                    isPresented: $confirmRecoverDuplicate,
                    titleVisibility: .visible
                ) {
                    Button(
                        duplicateDeletedIDs.count == 1
                            ? String(
                                localized: "recently_deleted.recover_existing",
                                defaultValue: "Recover Existing Photo")
                            : String(
                                localized: "recently_deleted.recover_existing_many",
                                defaultValue: "Recover Existing Photos")
                    ) {
                        let ids = duplicateDeletedIDs
                        duplicateDeletedIDs.removeAll()
                        working = true
                        Task {
                            defer { working = false }
                            do {
                                try await library.recover(ids)
                                filter = .all
                                scrollRevision += 1
                            } catch { failure = error.localizedDescription }
                        }
                    }
                    Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {
                        duplicateDeletedIDs.removeAll()
                    }
                } message: {
                    Text(
                        String(
                            localized: "recently_deleted.duplicate_prompt",
                            defaultValue: "Recovering restores the existing copy and its saved edits."))
                }
        }
    }
    private var gallery: some View {
        ZStack {
            if visible.isEmpty {
                ContentUnavailableView(
                    filter == .all
                        ? String(localized: "library.your_library", defaultValue: "Your Library")
                        : String(
                            localized: "library.no_photos",
                            defaultValue: "No \(filter.title) Photos"),
                    systemImage: "photo.on.rectangle",
                    description: Text(
                        String(
                            localized: "library.empty_hint",
                            defaultValue: "Import photos from Photos or Files.")))
            } else {
                #if canImport(UIKit)
                LibraryCollectionGrid(
                    sections: sections,
                    images: library.images,
                    formulae: library.formulae.allOrdered,
                    installedLUTs: library.luts,
                    canPasteLook: library.copiedLook != nil,
                    showsHeaders: showsDayHeaders,
                    selecting: selecting,
                    selection: selection,
                    columnCount: Binding(
                        get: { resolvedColumnCount },
                        set: { storedColumnCount = $0 }
                    ),
                    columnTiers: columnTiers,
                    scrollRevision: scrollRevision,
                    headerHorizontalInset: outerMargin,
                    bottomContentPadding: library.pasteUndo != nil ? 88 : 52,
                    dayTitle: dayTitle,
                    onTapPhoto: { id in
                        if selecting {
                            if selection.contains(id) {
                                selection.remove(id)
                            } else {
                                selection.insert(id)
                            }
                        } else {
                            path.append(.photo(id))
                        }
                    },
                    onSelectPhoto: { id in
                        selecting = true
                        selection = [id]
                    },
                    onToggleStar: { id in
                        do {
                            try library.toggleStar(for: id)
                            Haptics.selection()
                        } catch { failure = error.localizedDescription }
                    },
                    onCopyLook: copyLook,
                    onPasteLook: { id in
                        pasteTargets = [id]
                        showPasteLook = true
                    },
                    onApplyFormula: { formula, id in applyFormula(formula, to: [id]) },
                    onDeletePhoto: { id in
                        working = true
                        Task {
                            do { try await library.delete([id]) }
                            catch { failure = error.localizedDescription }
                            working = false
                        }
                    }
                )
                .ignoresSafeArea(edges: .vertical)
                .onAppear {
                    if handledCameraRequest != scrollToLatestRequest {
                        scrollRevision += 1
                        handledCameraRequest = scrollToLatestRequest
                    }
                }
                #endif
            }
            if working && !progress.isEmpty {
                ImportProgress(text: progress)
            }
        }
        .background(PhotoTheme.canvas)
    }
    /// Saved & built-in formulae as a submenu. A formula that cannot be applied here is shown disabled.
    @ViewBuilder private func formulaMenu(_ targets: @escaping () -> Set<UUID>) -> some View {
        if !library.formulae.allItems.isEmpty {
            Menu(
                String(localized: "formula.apply", defaultValue: "Apply Formula"), systemImage: "flask"
            ) {
                ForEach(library.formulae.allOrdered) { formula in
                    Button(formula.name) { applyFormula(formula, to: targets()) }
                        .disabled(formula.problem(luts: library.luts) != nil)
                }
            }
            .accessibilityIdentifier("library.formula.apply")
        }
    }
    private func applyFormula(_ formula: Formula, to ids: Set<UUID>) {
        guard !working, !ids.isEmpty else { return }
        working = true
        Task {
            do {
                if try await library.applyFormula(formula, to: ids).skipped > 0 {
                    failure = String(
                        localized: "look.paste.skipped",
                        defaultValue: "Photos edited with an older film model were skipped.")
                }
            } catch { failure = error.localizedDescription }
            working = false
        }
    }
    private func copyLook(_ id: UUID) {
        do { try library.copyLook(from: id) } catch { failure = error.localizedDescription }
    }
    private func pasteLook(_ parts: Set<EditRecipe.Part>) {
        let ids = pasteTargets
        guard !working else { return }
        working = true
        Task {
            do {
                if try await library.pasteLook(parts, to: ids).skipped > 0 {
                    failure = String(
                        localized: "look.paste.skipped",
                        defaultValue: "Photos edited with an older film model were skipped.")
                }
            } catch { failure = error.localizedDescription }
            working = false
        }
    }
    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return String(localized: "library.today", defaultValue: "Today")
        }
        if Calendar.current.isDateInYesterday(date) {
            return String(localized: "library.yesterday", defaultValue: "Yesterday")
        }
        return date.formatted(.dateTime.month(.wide).day().year())
    }
    private func importPhotos(_ incoming: [PHPickerResult]) async {
        let known = Set(library.importedAssetIdentifiers)
        let photos = incoming.filter { $0.assetIdentifier.map { !known.contains($0) } ?? true }
        guard !working, !photos.isEmpty else { return }
        working = true
        selecting = false
        selection.removeAll()
        var errors = 0
        var duplicateIDs: Set<UUID> = []
        for (index, photo) in photos.enumerated() {
            progress = String(
                localized: "common.import_progress",
                defaultValue: "Importing \(index + 1) of \(photos.count)…")
            do {
                let file = try await PhotoImportPicker.file(for: photo)
                try await library.importPhoto(file.url, assetIdentifier: photo.assetIdentifier)
            } catch let dup as PhotoLibrary.DeletedDuplicateError {
                duplicateIDs.formUnion(dup.photoIDs)
            } catch { errors += 1 }
        }
        completeImport(errors, duplicateDeleted: duplicateIDs)
    }
    private func importFiles(_ urls: [URL]) async {
        guard !working else { return }
        working = true
        selecting = false
        selection.removeAll()
        var errors = 0
        var duplicateIDs: Set<UUID> = []
        for (index, url) in urls.enumerated() {
            progress = String(
                localized: "common.import_progress",
                defaultValue: "Importing \(index + 1) of \(urls.count)…")
            let scoped = url.startAccessingSecurityScopedResource()
            do {
                try await library.importPhoto(url)
            } catch let dup as PhotoLibrary.DeletedDuplicateError {
                duplicateIDs.formUnion(dup.photoIDs)
            } catch { errors += 1 }
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        completeImport(errors, duplicateDeleted: duplicateIDs)
    }
    private func completeImport(_ errors: Int, duplicateDeleted: Set<UUID> = []) {
        working = false
        progress = ""
        filter = .all
        scrollRevision += 1
        if !duplicateDeleted.isEmpty {
            duplicateDeletedIDs.formUnion(duplicateDeleted)
            confirmRecoverDuplicate = true
        }
        if errors > 0 {
            failure = String(
                localized: "library.import_failed",
                defaultValue: "Couldn’t import \(errors) photos. Check the files and try again.")
        }
    }
}
