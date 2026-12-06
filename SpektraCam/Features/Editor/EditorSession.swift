import CoreGraphics
import Observation
import SwiftUI
import OSLog

/// One source, one recipe, and bounded recipe history; never copies source bytes for undo.
@MainActor @Observable final class EditorSession: Identifiable, Hashable {
    let id = UUID()
    let photo: ImportedPhoto
    let sourceFilename: String?
    let photoCaptureDate: Date?
    let photoMetadata: PhotoMetadata?
    let luts: LUTLibrary?
    @ObservationIgnored private let uneditedRecipe: EditRecipe
    var recipe: EditRecipe { didSet { luts?.protect(id, ids: usedLUTIdentifiers) } }
    var geometryImage: UIImage
    var croppedOriginalImage: UIImage
    var histogram = PhotoHistogram.empty
    var originalHistogram = PhotoHistogram.empty
    var croppedOriginalHistogram = PhotoHistogram.empty
    @ObservationIgnored private var filmHistogram = PhotoHistogram.empty
    var displayImage: UIImage
    var isRendering = false
    var renderFailed = false
    var isProcessingFilm = false
    var isRefiningPreview = false
    var filmRenderFailed = false
    @ObservationIgnored private var failureTask: Task<Void, Never>?
    var hasFilmPreview = false
    var isBusy: Bool { (isRendering || isProcessingFilm) && !isRefiningPreview }
    @ObservationIgnored private let filmRenderer: PhotoRenderer
    @ObservationIgnored private var edgeTask: Task<CGImage, Error>?
    @ObservationIgnored private var edgeEpoch = UUID()
    @ObservationIgnored private var loupeTask: Task<CGImage, Error>?
    @ObservationIgnored private var patchTask: Task<PhotoRenderer.Detail?, Never>?
    @ObservationIgnored private var filmSource: CGImage
    @ObservationIgnored private var renderedSource: CGImage
    @ObservationIgnored private var filmTask: Task<Void, Never>?
    @ObservationIgnored private var frameTask: Task<CGImage, Error>?
    @ObservationIgnored private var frameMaximum = 0
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    private var waitingToRefine = false
    @ObservationIgnored private var filmRevision: UInt64 = 0
    @ObservationIgnored private var filmEpoch = UUID()
    @ObservationIgnored private var renderedFilmRecipe: EditRecipe?
    @ObservationIgnored private var memoryReducedRecipe: EditRecipe?
    private var renderedPreviewMaximum = 0
    @ObservationIgnored private var renderedPrecision = RenderPrecision.resolved
    @ObservationIgnored private let sourcePrefersDeep: Bool
    var effectivePreviewMaximum = PreviewQuality.editorMaximum
    var previewWasReduced = false
    private var requestedPreviewMaximum: Int {
        interactionKey == nil && !waitingToRefine
            ? PreviewQuality.editorMaximum : min(720, PreviewQuality.editorMaximum)
    }
    private var renderedGeometry = ImageGeometry()
    private var renderedCrop = CropSelection.fullImage
    private var renderedOriginalGeometry = ImageGeometry()
    private var renderedOriginalCrop = CropSelection.fullImage
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var renderRevision: UInt64 = 0
    @ObservationIgnored private var renderEpoch = UUID()
    @ObservationIgnored private var originalRenderTask: Task<Void, Never>?
    @ObservationIgnored private var originalRenderRevision: UInt64 = 0
    @ObservationIgnored private var originalRenderEpoch = UUID()
    private var undoStack: [EditRecipe?] = []
    private var redoStack: [EditRecipe?] = []
    private struct CachedPreviewFrame {
        let processingRecipe: EditRecipe
        let maximum: Int
        let precision: RenderPrecision
        let image: CGImage
        let histogram: PhotoHistogram
    }
    @ObservationIgnored private var previewFrameCache: [CachedPreviewFrame] = []
    private var lastChange = Date.distantPast
    private var lastKey = ""
    @ObservationIgnored private var interactionKey: String?
    @ObservationIgnored private var presentationInteractionKey: String?
    @ObservationIgnored var isDarkroomActive = false
    @ObservationIgnored private var rememberedFilmEdgeLayout: FilmEdgeLayout?
    @ObservationIgnored private var transferredCleanDistress: FilmEdgeDistress?
    @ObservationIgnored private var hasExplicitSurfaceDistress = false
    @ObservationIgnored private(set) var preFilmEdgeCrop: CropSelection?
    @ObservationIgnored private var activeGroupDepth = 0
    @ObservationIgnored private var activeGroupPushedUndo = false

    @ObservationIgnored var recipeDidChange: ((EditRecipe?, Bool) -> Void)?
    @ObservationIgnored var historyDidChange: ((PhotoHistorySnapshot, Bool) -> Void)?

    init(
        photo: ImportedPhoto, recipe restored: EditRecipe? = nil, luts: LUTLibrary? = nil,
        resources: FilmRenderResources? = nil, sourceFilename: String? = nil,
        captureDate: Date? = nil, metadata: PhotoMetadata? = nil
    ) {
        self.photo = photo
        self.sourceFilename = sourceFilename
        self.photoCaptureDate = captureDate ?? photo.metadata.capturedAt
        self.photoMetadata = metadata ?? photo.metadata
        self.luts = luts
        let prefersDeep = photo.sourceDescription?.prefersDeepPipeline ?? (photo.preview.bitsPerComponent > 10)
        self.sourcePrefersDeep = prefersDeep
        self.renderedPrecision = RenderPrecision.resolved(sourcePrefersDeep: prefersDeep)
        filmSource = photo.preview
        renderedSource = photo.preview
        filmRenderer = PhotoRenderer(
            source: photo.preview, directory: Bundle.main.resourceURL!, data: photo.data,
            temperature: photo.rawTemperature, lutDirectory: luts?.directory,
            resources: resources, sourceType: photo.sourceType,
            description: photo.sourceDescription, sourceFilename: sourceFilename,
            captureDate: captureDate ?? photo.metadata.capturedAt,
            metadata: metadata ?? photo.metadata
        )
        let original = EditorDefaults.originalRecipe(
            temperature: nil,
            hasExposureCalibration: photo.sourceDescription?.hasExposureCalibration ?? true)
        uneditedRecipe = original
        var initial = restored ?? original
        if let rawTemp = photo.rawTemperature, let savedTemp = initial.temperature,
            abs(savedTemp - rawTemp) <= 0.5
        {
            initial.temperature = nil
        }
        initial.constrainFilmEdgeCrop(imageSize: CGSize(width: photo.width, height: photo.height))
        recipe = initial
        rememberedFilmEdgeLayout = initial.filmEdgeLayout
        hasExplicitSurfaceDistress = initial.distress != nil
            || (initial.filmEdgeLayout.map { !$0.distress.isUntouchedDefaultLab } ?? false)
        let initialPreview = UIImage(cgImage: photo.preview)
        geometryImage = initialPreview
        croppedOriginalImage = initialPreview
        displayImage = initialPreview
        if !initial.look.enabled, initial.source == EditRecipe.Source(), initial.tone.isIdentity,
            max(photo.preview.width, photo.preview.height)
                >= min(PreviewQuality.editorMaximum, max(photo.width, photo.height))
        {
            renderedFilmRecipe = initial.processingRecipe
            renderedPreviewMaximum = PreviewQuality.editorMaximum
            effectivePreviewMaximum = min(PreviewQuality.editorMaximum, max(photo.preview.width, photo.preview.height))
            hasFilmPreview = true
        }
        luts?.protect(id, ids: usedLUTIdentifiers)
        luts?.registerRemoval(id) { [weak self] ids in self?.removeLUTReferences(ids) }
    }
    private func removeLUTReferences(_ ids: Set<String>) {
        undoStack = undoStack.map { $0?.removingLUTs(ids) }
        redoStack = redoStack.map { $0?.removingLUTs(ids) }
        recipe = recipe.removingLUTs(ids)
        notifyStateChanged(immediate: true)
        renderFilmIfNeeded()
    }
    deinit {
        let owner = id
        let store = luts
        Task { @MainActor in store?.release(owner) }
    }
    nonisolated static func == (lhs: EditorSession, rhs: EditorSession) -> Bool { lhs.id == rhs.id }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var usedLUTIdentifiers: Set<String> {
        let entries: [EditRecipe] = (undoStack + redoStack).compactMap { $0 } + [recipe]
        return entries.reduce(into: Set<String>()) {
            $0.formUnion($1.look.identifiers)
        }
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    private var photoImageSize: CGSize { CGSize(width: photo.width, height: photo.height) }
    var canResetCrop: Bool {
        recipe.canResetCrop(imageSize: photoImageSize)
    }
    var hasEditorEdits: Bool {
        recipe.hasActiveEditorEdits
    }
    var hasDarkroomEdits: Bool {
        recipe.hasAnyDarkroomEdits
    }
    var hasEdits: Bool {
        recipe.hasAnyMeaningfulEdits(imageSize: photoImageSize)
    }
    var uprightSize: CGSize {
        recipe.geometry.quarterTurns % 2 == 0
            ? CGSize(width: photo.width, height: photo.height)
            : CGSize(width: photo.height, height: photo.width)
    }

    private func historyEntry(for candidate: EditRecipe) -> EditRecipe? {
        candidate.hasAnyMeaningfulEdits(imageSize: photoImageSize) ? candidate : nil
    }

    private func resolvedRecipe(from entry: EditRecipe?) -> EditRecipe {
        entry ?? uneditedRecipe
    }

    private func trimUndoHistory() {
        let cap = max(1, UndoHistorySettings.maxSteps)
        if undoStack.count > cap {
            undoStack.removeFirst(undoStack.count - cap)
        }
        if redoStack.count > cap {
            redoStack.removeFirst(redoStack.count - cap)
        }
    }

    var currentHistorySnapshot: PhotoHistorySnapshot {
        let stored = hasEdits ? recipe : nil
        let renderKey: String
        if let stored, let data = try? LibraryPhoto.recipeData(stored) {
            renderKey = LibraryPhoto.key(data)
        } else {
            renderKey = "original"
        }
        return PhotoHistorySnapshot(renderKey: renderKey, undo: undoStack, redo: redoStack)
    }

    func restoreHistorySnapshot(_ snapshot: PhotoHistorySnapshot) {
        undoStack = snapshot.undo
        redoStack = snapshot.redo
        trimUndoHistory()
        luts?.protect(id, ids: usedLUTIdentifiers)
    }

    private func notifyStateChanged(immediate: Bool) {
        let stored = hasEdits ? recipe : nil
        recipeDidChange?(stored, immediate)
        historyDidChange?(currentHistorySnapshot, immediate)
    }

    func resetCrop() {
        guard canResetCrop else { return }
        preFilmEdgeCrop = recipe.filmEdgeLayout != nil ? CropSelection() : nil
        performDiscrete(key: "crop.reset.menu") {
            $0 = $0.resettingCrop(imageSize: photoImageSize)
        }
    }

    func resetEditor() {
        guard hasEditorEdits else { return }
        performDiscrete(key: "editor.reset") {
            $0 = $0.resettingEditorEdits(
                unedited: uneditedRecipe, isRAW: photo.rawTemperature != nil)
        }
    }

    func resetDarkroom() {
        guard hasDarkroomEdits else { return }
        rememberedFilmEdgeLayout = nil
        transferredCleanDistress = nil
        hasExplicitSurfaceDistress = false
        preFilmEdgeCrop = nil
        performDiscrete(key: "darkroom.reset") {
            $0 = $0.resettingDarkroomEdits(
                isRAW: photo.rawTemperature != nil, imageSize: photoImageSize)
        }
    }

    func revertToOriginal() {
        guard hasEdits else { return }
        rememberedFilmEdgeLayout = nil
        transferredCleanDistress = nil
        hasExplicitSurfaceDistress = false
        preFilmEdgeCrop = nil
        performDiscrete(key: "history.revert") { $0 = uneditedRecipe }
    }

    func resetAll() {
        revertToOriginal()
    }
    func markSurfaceDistressEdited(_ distress: FilmEdgeDistress?) {
        guard let distress else {
            hasExplicitSurfaceDistress = false
            return
        }
        hasExplicitSurfaceDistress = !(distress.cleanPrintPreset == .clean && !distress.scratchesInImage)
    }
    func recordManualCrop(_ crop: CropSelection) {
        preFilmEdgeCrop = nil
    }
    func resetFilmCrop(to crop: CropSelection) {
        preFilmEdgeCrop = recipe.filmEdgeLayout != nil ? CropSelection() : nil
        update(key: "crop.reset") {
            $0.crop = crop
            $0.geometry = ImageGeometry()
        }
    }
    func beginUndoGroup() {
        if activeGroupDepth == 0 {
            activeGroupPushedUndo = false
        }
        activeGroupDepth += 1
        lastKey = ""
    }
    func endUndoGroup() {
        guard activeGroupDepth > 0 else { return }
        activeGroupDepth -= 1
        if activeGroupDepth == 0 {
            lastKey = ""
            if activeGroupPushedUndo {
                activeGroupPushedUndo = false
                notifyStateChanged(immediate: true)
            }
        }
    }
    /// Cancel an active undo group and roll back to the pre-group snapshot without adding to redo.
    func revertOpenUndoGroup() {
        guard activeGroupDepth > 0 else { return }
        activeGroupDepth = 0
        lastKey = ""
        if activeGroupPushedUndo {
            activeGroupPushedUndo = false
            if let previous = undoStack.popLast() {
                restoreHistory(resolvedRecipe(from: previous))
            }
        }
    }
    /// Switch between Clean print and Film edge while remembering the active Film edge layout
    /// across the comparison so returning restores the chosen frame, gate, and handling.
    func setFilmEdgePresentation(_ enabled: Bool) -> Bool {
        if enabled {
            guard recipe.filmEdgeLayout == nil else { return false }
            let hadRemembered = rememberedFilmEdgeLayout != nil
            var next = rememberedFilmEdgeLayout ?? FilmEdgeLayout.newDefault()
            if hadRemembered {
                if recipe.distress != transferredCleanDistress {
                    next.distress.transferSurface(from: recipe.distress ?? .cleanPrintFallback)
                }
            } else if let clean = recipe.distress {
                next.distress.transferSurface(from: clean)
            }
            let size = uprightSize
            let referenceCrop = hadRemembered ? recipe.crop : (preFilmEdgeCrop ?? recipe.crop)
            let needsCrop = !next.matchesGate(referenceCrop.pixelRect(in: size).size)
            if preFilmEdgeCrop == nil || (hadRemembered && needsCrop) {
                preFilmEdgeCrop = referenceCrop
            }
            if needsCrop {
                beginUndoGroup()
                update(key: "darkroom.crop") { r in
                    r.distress = nil
                    r.filmEdgeLayout = next
                    r.crop = next.constrainedCrop(referenceCrop, imageSize: size)
                }
            } else {
                performDiscrete(key: "darkroom.edge.layout") { r in
                    r.distress = nil
                    r.filmEdgeLayout = next
                }
            }
            rememberedFilmEdgeLayout = next
            return needsCrop
        } else {
            guard let oldLayout = recipe.filmEdgeLayout else { return false }
            rememberedFilmEdgeLayout = oldLayout
            let old = oldLayout.distress
            let nextClean: FilmEdgeDistress?
            if hasExplicitSurfaceDistress || !old.isUntouchedDefaultLab {
                var clean = FilmEdgeDistress.cleanPrintFallback
                clean.transferSurface(from: old)
                nextClean = (clean.cleanPrintPreset == .clean && !clean.scratchesInImage) ? nil : clean
            } else {
                nextClean = nil
            }
            transferredCleanDistress = nextClean
            performDiscrete(key: "darkroom.edge.layout") { r in
                r.filmEdgeLayout = nil
                r.distress = nextClean
            }
            return false
        }
    }
    func updateFilmEdgeFromInspector(_ layout: FilmEdgeLayout?) -> Bool {
        guard let layout else {
            update(key: "darkroom.edge.layout") { $0.filmEdgeLayout = nil }
            return false
        }
        let size = uprightSize
        let frameChanged = recipe.filmEdgeLayout?.frameChoice != nil
            && recipe.filmEdgeLayout?.frameChoice != layout.frameChoice
        let baseCrop = (frameChanged ? preFilmEdgeCrop : nil) ?? recipe.crop
        let rawSize = baseCrop.pixelRect(in: size).size
        let needsCrop = !layout.matchesGate(rawSize)
        if needsCrop { beginUndoGroup() }
        update(key: needsCrop ? "darkroom.crop" : "darkroom.edge.layout") { r in
            r.filmEdgeLayout = layout
            if frameChanged {
                r.crop = layout.constrainedCrop(baseCrop, imageSize: size)
            }
        }
        rememberedFilmEdgeLayout = layout
        return needsCrop
    }
    /// Apply a Film frame switch inside Crop while keeping the remembered Film Edge layout current
    /// so Clean Print comparisons return to this chosen frame without reopening Crop.
    func applyFilmFrameInCrop(_ layout: FilmEdgeLayout, crop: CropSelection) {
        update(key: "darkroom.crop") { r in
            r.filmEdgeLayout = layout
            r.crop = crop
        }
        rememberedFilmEdgeLayout = layout
    }
    /// Discrete actions (shape toggles, presets, scoped resets) never coalesce into the 0.4 s
    /// slider window, guaranteeing one Undo step per tap.
    func performDiscrete(key: String, _ change: (inout EditRecipe) -> Void) {
        lastKey = ""
        update(key: "discrete.\(key).\(UUID().uuidString)", change)
    }
    func binding<Value>(_ keyPath: WritableKeyPath<EditRecipe, Value>, key: String) -> Binding<
        Value
    > {
        Binding(
            get: { self.recipe[keyPath: keyPath] },
            set: { value in
                self.update(key: key) { $0[keyPath: keyPath] = value }
            })
    }
    func setInteraction(key: String, active: Bool) {
        if active {
            settleTask?.cancel()
            settleTask = nil
            waitingToRefine = false
            failureTask?.cancel()
            filmRenderFailed = false
            interactionKey = key
            lastKey = ""
            if frameMaximum > 720, frameTask != nil {
                // A new touch takes priority over a queued high-quality refinement.
                filmRevision &+= 1
                frameTask?.cancel()
            }
        } else if interactionKey == key {
            interactionKey = nil
            // UIKit can send a final valueChanged after touch-up. Keep it in the same undo group.
            // The next touch-down starts a new group.
            scheduleRefinement()
            notifyStateChanged(immediate: true)
        }
    }
    /// Group finishing gestures without cancelling or rescheduling the film renderer.
    func setPresentationInteraction(key: String, active: Bool) {
        if active {
            presentationInteractionKey = key
            lastKey = ""
        } else if presentationInteractionKey == key {
            presentationInteractionKey = nil
            notifyStateChanged(immediate: true)
        }
    }
    func endAllInteractions() {
        let hadInteraction = interactionKey != nil
        let hadPresentation = presentationInteractionKey != nil
        interactionKey = nil
        presentationInteractionKey = nil
        if hadInteraction {
            scheduleRefinement()
        }
        if hadInteraction || hadPresentation {
            notifyStateChanged(immediate: true)
        }
    }
    func update(key: String, _ change: (inout EditRecipe) -> Void) {
        var next = recipe
        change(&next)
        next.constrainFilmEdgeCrop(imageSize: photoImageSize)
        next.removeDefaultOverrides()
        if !next.hasAnyMeaningfulEdits(imageSize: photoImageSize) {
            next = uneditedRecipe
        }
        guard next != recipe else { return }
        let now = Date()
        let isDiscrete = key.hasPrefix("discrete.")
        if activeGroupDepth > 0 {
            if !activeGroupPushedUndo {
                undoStack.append(historyEntry(for: recipe))
                trimUndoHistory()
                activeGroupPushedUndo = true
            }
        } else if lastKey != key || (interactionKey != key && presentationInteractionKey != key
            && now.timeIntervalSince(lastChange) > 0.4) {
            undoStack.append(historyEntry(for: recipe))
            trimUndoHistory()
        }
        redoStack.removeAll()
        lastKey = key
        lastChange = now
        let oldGeometry = recipe.geometry
        let oldRect = recipe.crop.normalizedRect
        let oldNeedsDarkroom = recipe.needsDarkroomRender
        let changedFilm = recipe.processingRecipe != next.processingRecipe
        if isDiscrete && interactionKey != nil {
            interactionKey = nil
        }
        if changedFilm {
            memoryReducedRecipe = nil
        }
        recipe = next
        if let edge = next.filmEdgeLayout {
            rememberedFilmEdgeLayout = edge
        }
        hasExplicitSurfaceDistress = next.distress != nil
            || (next.filmEdgeLayout.map { !$0.distress.isUntouchedDefaultLab } ?? false)
        notifyStateChanged(immediate: isDiscrete && activeGroupDepth == 0)
        if changedFilm && !(isDarkroomActive && next.needsDarkroomRender) {
            // Numeric entry, stock changes and switches also deserve a quick first result.
            if interactionKey == nil { scheduleRefinement() }
            renderFilm()
        } else if isDarkroomActive && oldNeedsDarkroom && !next.needsDarkroomRender {
            // Returning to Clean Print inside Darkroom exposes session.displayImage; ensure it refines to full quality.
            if interactionKey == nil { scheduleRefinement() }
            renderFilmIfNeeded()
        }
        if oldGeometry != next.geometry || oldRect != next.crop.normalizedRect {
            isRefiningPreview = false
            renderGeometry()
        }
    }
    func selectFilm(_ stock: FilmStock) {
        update(key: "film") { $0.selectFilm(stock) }
    }
    func resetGrain() {
        update(key: "grain.reset") { recipe in
            recipe.monochromeGrain = false
            recipe.numbers = recipe.numbers.filter { !$0.key.hasPrefix("film_render.grain.") }
            recipe.flags = recipe.flags.filter { !$0.key.hasPrefix("film_render.grain.") }
        }
    }
    /// The exported file's pixel size for `size`, before rendering.
    func exportDimensions(size: PhotoExporter.Size) async -> (width: Int, height: Int) {
        let snapshot = recipe
        return await filmRenderer.exportDimensions(snapshot, size: size)
    }
    func export(
        size: PhotoExporter.Size, format: PhotoExporter.Format, quality: Double,
        allowOvercommit: Bool = false, includeGPS: Bool? = nil
    ) async throws -> (
        URL, Int, Int
    ) {
        let snapshot = recipe
        edgeTask?.cancel()
        loupeTask?.cancel()
        _ = await edgeTask?.result
        _ = await loupeTask?.result
        settleTask?.cancel()
        settleTask = nil
        waitingToRefine = false
        await filmTask?.value
        try Task.checkCancellation()
        // Keep the visible snapshot while the sheet owns the screen. Release larger
        // intermediate proxies before allocating the full-resolution export graph.
        previewFrameCache.removeAll()
        let previousSource = filmSource
        filmSource = photo.preview
        renderedSource = photo.preview
        geometryImage = displayImage
        renderedFilmRecipe = nil
        renderedPreviewMaximum = 0
        await GeometryWorker.shared.discard(previousSource)
        return try await filmRenderer.export(
            snapshot, size: size, format: format, quality: quality,
            allowOvercommit: allowOvercommit, includeGPS: includeGPS
        )
    }
    func filmEdgePreview(
        _ snapshot: EditRecipe, maximum: Int, use: RenderPrecision.Use = .output
    ) async throws -> CGImage {
        edgeTask?.cancel()
        let epoch = UUID()
        edgeEpoch = epoch
        let renderer = filmRenderer
        let job = Task {
            if snapshot.filmEdgeLayout != nil {
                return try await renderer.renderFilmEdge(snapshot, maximum: maximum, use: use)
            }
            return try await renderer.renderDistressedPrint(snapshot, maximum: maximum, use: use)
        }
        edgeTask = job
        defer { if edgeEpoch == epoch { edgeTask = nil } }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    /// Native-resolution pixels for the part of the photograph under the Darkroom loupe. Nil when
    /// the edit's route can only be rendered as a whole frame.
    func loupePatch(_ snapshot: EditRecipe, visible: CGRect, maximum: Int) async -> PhotoRenderer.Detail? {
        patchTask?.cancel()
        var recipe = snapshot
        recipe.printLayout = recipe.printLayout?.easelOnly
        let renderer = filmRenderer
        let job = Task { () -> PhotoRenderer.Detail? in
            return try? await renderer.renderDetail(recipe, visible: visible, longEdge: maximum, includeFinishing: true)
        }
        patchTask = job
        return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    }
    /// Full-resolution photograph (with its film edge, without paper) for the Darkroom loupe.
    /// Separate from the preview task so the two never cancel each other.
    func darkroomLoupe(_ snapshot: EditRecipe, maximum: Int) async throws -> CGImage {
        loupeTask?.cancel()
        var recipe = snapshot
        recipe.printLayout = recipe.printLayout?.easelOnly
        let renderer = filmRenderer
        let job = Task { () -> CGImage in
            if recipe.filmEdgeLayout != nil {
                return try await renderer.renderFilmEdge(recipe, maximum: maximum, use: .interactive)
            }
            if recipe.activeCleanPrintDistress != nil {
                return try await renderer.renderDistressedPrint(recipe, maximum: maximum, use: .interactive)
            }
            recipe.printLayout = nil
            return try await renderer.renderPresentation(recipe, maximum: maximum)
        }
        loupeTask = job
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    func discardExport() { Task { await filmRenderer.discardExport() } }
    func resumeAfterExport() {
        memoryReducedRecipe = nil
        scheduleRefinement()
        renderFilmIfNeeded()
    }
    func suspendForBackground() {
        previewFrameCache.removeAll()
        cancelRendering()
        filmRenderFailed = false
        renderFailed = false
    }
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(historyEntry(for: recipe))
        trimUndoHistory()
        restoreHistory(resolvedRecipe(from: previous))
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(historyEntry(for: recipe))
        trimUndoHistory()
        restoreHistory(resolvedRecipe(from: next))
    }
    private func cacheSettledPreviewFrame(
        processingRecipe: EditRecipe, maximum: Int, precision: RenderPrecision,
        image: CGImage, histogram: PhotoHistogram
    ) {
        let limit = UndoHistorySettings.previewFrameCacheLimit()
        guard limit > 0 else {
            if !previewFrameCache.isEmpty { previewFrameCache.removeAll() }
            return
        }
        previewFrameCache.removeAll {
            $0.processingRecipe == processingRecipe && $0.maximum == maximum
                && $0.precision == precision
        }
        previewFrameCache.append(
            CachedPreviewFrame(
                processingRecipe: processingRecipe, maximum: maximum, precision: precision,
                image: image, histogram: histogram))
        while previewFrameCache.count > limit {
            previewFrameCache.removeFirst()
        }
    }
    private func cachedPreviewFrame(
        for processingRecipe: EditRecipe, maximum: Int, precision: RenderPrecision
    ) -> CachedPreviewFrame? {
        guard let index = previewFrameCache.lastIndex(where: {
            $0.processingRecipe == processingRecipe && $0.maximum == maximum
                && $0.precision == precision
        }) else { return nil }
        let hit = previewFrameCache.remove(at: index)
        previewFrameCache.append(hit)
        return hit
    }
    private func restoreHistory(_ saved: EditRecipe) {
        var next = saved
        next.constrainFilmEdgeCrop(imageSize: photoImageSize)
        if !next.hasAnyMeaningfulEdits(imageSize: photoImageSize) {
            next = uneditedRecipe
        }
        let processingChanged = recipe.processingRecipe != next.processingRecipe
        let geometryChanged = recipe.geometry != next.geometry || recipe.crop != next.crop
        activeGroupPushedUndo = false
        preFilmEdgeCrop = nil
        if let edge = next.filmEdgeLayout {
            rememberedFilmEdgeLayout = edge
        }
        hasExplicitSurfaceDistress = next.distress != nil
            || (next.filmEdgeLayout.map { !$0.distress.isUntouchedDefaultLab } ?? false)
        recipe = next
        notifyStateChanged(immediate: true)
        lastKey = ""
        if processingChanged {
            let targetMax = PreviewQuality.editorMaximum
            let targetPrecision = RenderPrecision.resolved(
                sourcePrefersDeep: sourcePrefersDeep, use: .output)
            if let cached = cachedPreviewFrame(
                for: next.processingRecipe, maximum: targetMax, precision: targetPrecision)
            {
                settleTask?.cancel()
                settleTask = nil
                waitingToRefine = false
                frameTask?.cancel()
                frameTask = nil
                filmTask?.cancel()
                filmTask = nil
                filmEpoch = UUID()
                isProcessingFilm = false
                isRefiningPreview = false
                filmRenderFailed = false
                filmSource = cached.image
                filmHistogram = cached.histogram
                renderedFilmRecipe = cached.processingRecipe
                renderedPreviewMaximum = cached.maximum
                renderedPrecision = cached.precision
                effectivePreviewMaximum = cached.maximum
                previewWasReduced = false
                hasFilmPreview = true
                renderGeometry()
                return
            }
            scheduleRefinement()
            renderFilmIfNeeded()
        }
        if processingChanged || geometryChanged { renderGeometry() }
    }
    var detailProvider: PhotoScrollView.DetailProvider {
        PhotoScrollView.DetailProvider { [weak self] visible, longEdge in
            await self?.detail(visible: visible, longEdge: longEdge)
        }
    }
    /// Sharp render of the part of the displayed photo in view, for a zoomed canvas. Nil while
    /// an edit is in progress or when the displayed frame is not the current recipe.
    func detail(visible: CGRect, longEdge: Int) async -> PhotoRenderer.Detail? {
        let snapshot = recipe
        guard interactionKey == nil, !waitingToRefine, hasFilmPreview, !isRendering,
            renderedFilmRecipe == snapshot.processingRecipe,
            renderedGeometry == snapshot.geometry, renderedCrop == snapshot.crop.normalizedRect
        else { return nil }
        let result = try? await filmRenderer.renderDetail(
            snapshot, visible: visible, longEdge: longEdge)
        guard recipe == snapshot else { return nil }
        return result
    }
    /// One render in flight and one latest desired state. Completed frames remain visible
    /// during a drag; a continuous stream of slider events never postpones rendering.
    func renderGeometry() {
        renderOriginalGeometryIfNeeded()
        renderRevision &+= 1
        let geometry = recipe.geometry
        let crop = recipe.crop
        if geometry.isIdentity && crop.normalizedRect == CropSelection.fullImage {
            renderTask?.cancel()
            renderTask = nil
            renderEpoch = UUID()
            if !renderedGeometry.isIdentity || renderedSource !== filmSource {
                geometryImage = UIImage(cgImage: filmSource)
            }
            renderedSource = filmSource
            histogram = filmHistogram
            displayImage = geometryImage
            renderedGeometry = geometry
            renderedCrop = crop.normalizedRect
            isRendering = false
            renderFailed = false
            return
        }
        isRendering = geometry != renderedGeometry || renderedSource !== filmSource
        renderFailed = false
        guard renderTask == nil else { return }
        let epoch = UUID()
        renderEpoch = epoch
        renderTask = Task {
            while !Task.isCancelled {
                let source = filmSource
                let revision = renderRevision
                let geometry = recipe.geometry
                let crop = recipe.crop
                let frame = await GeometryWorker.shared.render(
                    source, geometry: geometry, crop: crop)
                guard !Task.isCancelled, renderEpoch == epoch else { return }
                guard let frame else {
                    if revision != renderRevision { continue }
                    renderFailed = true
                    isRendering = false
                    renderTask = nil
                    return
                }
                if renderedGeometry != geometry || renderedSource !== source {
                    geometryImage = UIImage(cgImage: frame.geometry)
                }
                displayImage = UIImage(cgImage: frame.display)
                histogram = frame.histogram
                renderedSource = source
                renderedGeometry = geometry
                renderedCrop = crop.normalizedRect
                isRendering = recipe.geometry != geometry || renderedSource !== filmSource
                if revision == renderRevision {
                    renderTask = nil
                    return
                }
                await Task.yield()
            }
        }
    }

    private func renderOriginalGeometryIfNeeded() {
        let geometry = recipe.geometry
        let crop = recipe.crop
        guard geometry != renderedOriginalGeometry || crop.normalizedRect != renderedOriginalCrop else {
            return
        }
        originalRenderRevision &+= 1
        if geometry.isIdentity && crop.normalizedRect == CropSelection.fullImage {
            originalRenderTask?.cancel()
            originalRenderTask = nil
            originalRenderEpoch = UUID()
            croppedOriginalImage = UIImage(cgImage: photo.preview)
            croppedOriginalHistogram = originalHistogram
            renderedOriginalGeometry = geometry
            renderedOriginalCrop = crop.normalizedRect
            return
        }
        guard originalRenderTask == nil else { return }
        let epoch = UUID()
        originalRenderEpoch = epoch
        let preview = photo.preview
        originalRenderTask = Task {
            while !Task.isCancelled {
                let revision = originalRenderRevision
                let geometry = recipe.geometry
                let crop = recipe.crop
                let frame = await GeometryWorker.original.render(
                    preview, geometry: geometry, crop: crop)
                guard !Task.isCancelled, originalRenderEpoch == epoch else { return }
                if let frame {
                    croppedOriginalImage = UIImage(cgImage: frame.display)
                    croppedOriginalHistogram = frame.histogram
                    renderedOriginalGeometry = geometry
                    renderedOriginalCrop = crop.normalizedRect
                }
                if revision == originalRenderRevision {
                    originalRenderTask = nil
                    return
                }
                await Task.yield()
            }
        }
    }

    func resumeRendering() {
        memoryReducedRecipe = nil
        // Saved edits need the same quick first frame as a new adjustment. This also
        // prepares the interactive cache before a user touches the first slider.
        if !hasFilmPreview && filmTask == nil { scheduleRefinement() }
        let source = photo.preview
        Task {
            let stats = await HistogramWorker.shared.make(source)
            originalHistogram = stats
            if recipe.geometry.isIdentity && recipe.crop.normalizedRect == CropSelection.fullImage {
                croppedOriginalHistogram = stats
            }
            if !recipe.look.enabled, recipe.source == EditRecipe.Source(), recipe.tone.isIdentity,
                filmSource === source
            {
                filmHistogram = stats
                if recipe.geometry.isIdentity && recipe.crop.normalizedRect == CropSelection.fullImage {
                    histogram = stats
                }
            }
        }
        renderFilmIfNeeded()
        if renderedSource !== filmSource || recipe.geometry != renderedGeometry
            || recipe.crop.normalizedRect != renderedCrop
        {
            renderGeometry()
        } else {
            renderOriginalGeometryIfNeeded()
        }
    }
    private func scheduleRefinement() {
        settleTask?.cancel()
        waitingToRefine = true
        settleTask = Task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            waitingToRefine = false
            settleTask = nil
            renderFilmIfNeeded()
        }
    }
    private var requestedPrecisionUse: RenderPrecision.Use {
        (interactionKey != nil || waitingToRefine) ? .interactive : .output
    }
    private func renderFilmIfNeeded() {
        let currentPrecision = RenderPrecision.resolved(
            sourcePrefersDeep: sourcePrefersDeep, use: requestedPrecisionUse)
        let resolutionReducedMatch = memoryReducedRecipe == recipe.processingRecipe
            && renderedFilmRecipe == recipe.processingRecipe
            && requestedPreviewMaximum > renderedPreviewMaximum
        let needsResolution = renderedPreviewMaximum != requestedPreviewMaximum && !resolutionReducedMatch
        let needsPrecision = renderedPrecision != currentPrecision && !resolutionReducedMatch
        if filmTask != nil || renderedFilmRecipe != recipe.processingRecipe
            || needsResolution || needsPrecision
        {
            renderFilm()
        } else {
            filmRevision &+= 1
            failureTask?.cancel()
            filmRenderFailed = false
        }
    }

    /// Keep one active GPU frame and the latest desired recipe, without debouncing a continuous drag.
    func renderFilm() {
        filmRevision &+= 1
        failureTask?.cancel()
        filmRenderFailed = false
        isProcessingFilm = true
        isRefiningPreview = hasFilmPreview && renderedFilmRecipe == recipe.processingRecipe
        guard filmTask == nil else { return }
        let epoch = UUID()
        filmEpoch = epoch
        filmTask = Task {
            while !Task.isCancelled {
                let revision = filmRevision
                let requested = recipe.processingRecipe
                let maximum = requestedPreviewMaximum
                let precisionUse = requestedPrecisionUse
                let precision = RenderPrecision.resolved(
                    sourcePrefersDeep: sourcePrefersDeep, use: precisionUse)
                isRefiningPreview = hasFilmPreview && renderedFilmRecipe == requested
                frameMaximum = maximum
                do {
                    let image: CGImage
                    var actualMaximum = maximum
                    var actualPrecision = precision
                    do {
                        let renderer = filmRenderer
                        let job = Task {
                            try await renderer.render(requested, maximum: maximum, use: precisionUse)
                        }
                        frameTask = job
                        image = try await job.value
                        guard !Task.isCancelled, filmEpoch == epoch else { return }
                        frameTask = nil
                    } catch is RenderMemoryBudget.Failure where maximum > 720 {
                        guard !Task.isCancelled, filmEpoch == epoch else { return }
                        frameTask = nil
                        var candidates: [(Int, RenderPrecision.Use)] = []
                        if precisionUse == .output && RenderPrecision.selected == .automatic {
                            candidates.append((maximum, .interactive))
                        }
                        for step in [1440, 1080, 720] where step < maximum {
                            candidates.append((step, .interactive))
                        }
                        var recovered: CGImage?
                        var lastMemoryError: Error?
                        for (candidateMax, candidateUse) in candidates {
                            guard !Task.isCancelled, filmEpoch == epoch else { return }
                            do {
                                recovered = try await filmRenderer.render(
                                    requested, maximum: candidateMax, use: candidateUse)
                                actualMaximum = candidateMax
                                actualPrecision = RenderPrecision.resolved(
                                    sourcePrefersDeep: sourcePrefersDeep, use: candidateUse)
                                break
                            } catch is RenderMemoryBudget.Failure {
                                lastMemoryError = RenderMemoryBudget.Failure()
                            }
                        }
                        guard let recovered else {
                            throw lastMemoryError ?? RenderMemoryBudget.Failure()
                        }
                        image = recovered
                    }
                    let stats = await HistogramWorker.shared.make(image)
                    guard !Task.isCancelled, filmEpoch == epoch else { return }
                    // One render is in flight: publish the latest completed proxy while
                    // the loop advances to the newest request. Epoch guards reject cancelled work.
                    let refiningCurrent = hasFilmPreview && renderedFilmRecipe == requested
                        && requested == recipe.processingRecipe
                        && renderedGeometry == recipe.geometry && renderedCrop == recipe.crop.normalizedRect
                    filmSource = image
                    filmHistogram = stats
                    renderedFilmRecipe = requested
                    renderedPreviewMaximum = actualMaximum
                    renderedPrecision = actualPrecision
                    effectivePreviewMaximum = actualMaximum
                    previewWasReduced = actualMaximum < maximum
                    memoryReducedRecipe = actualMaximum < maximum ? requested : nil
                    hasFilmPreview = true
                    isRefiningPreview = refiningCurrent
                    if precisionUse == .output && actualMaximum == maximum {
                        cacheSettledPreviewFrame(
                            processingRecipe: requested, maximum: maximum, precision: actualPrecision,
                            image: image, histogram: stats)
                    }
                    renderGeometry()
                } catch {
                    guard !Task.isCancelled, filmEpoch == epoch else { return }
                    frameTask = nil
                    if revision != filmRevision { continue }
                    Log.rendering.error(
                        "Preview failed: \(String(describing: error), privacy: .public), film \(requested.filmID, privacy: .public)"
                    )
                    if interactionKey == nil {
                        failureTask = Task {
                            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                            guard !Task.isCancelled, filmEpoch == epoch, filmRevision == revision
                            else {
                                return
                            }
                            filmRenderFailed = true
                        }
                    }
                }
                if revision == filmRevision {
                    filmTask = nil
                    isProcessingFilm = false
                    return
                }
                await Task.yield()
            }
        }
    }

    func cancelRendering() {
        previewFrameCache.removeAll()
        edgeEpoch = UUID()
        edgeTask?.cancel()
        edgeTask = nil
        loupeTask?.cancel()
        loupeTask = nil
        settleTask?.cancel()
        settleTask = nil
        waitingToRefine = false
        frameTask?.cancel()
        frameTask = nil
        failureTask?.cancel()
        filmTask?.cancel()
        filmTask = nil
        filmEpoch = UUID()
        isProcessingFilm = false
        isRefiningPreview = false
        renderTask?.cancel()
        renderTask = nil
        renderEpoch = UUID()
        originalRenderTask?.cancel()
        originalRenderTask = nil
        originalRenderEpoch = UUID()
        isRendering = false
        let source = filmSource
        let original = photo.preview
        Task {
            await GeometryWorker.shared.discard(source)
            await GeometryWorker.original.discard(original)
        }
        Task { await filmRenderer.releasePreviewCaches() }
    }
}

/// One active render; cancelled queued requests are skipped. A crop never reruns rotation.
private actor GeometryWorker {
    struct Frame: Sendable { let geometry: CGImage, display: CGImage, histogram: PhotoHistogram }
    static let shared = GeometryWorker()
    static let original = GeometryWorker()
    private var cachedSource: CGImage?
    private var cachedGeometry: ImageGeometry?
    private var cachedImage: CGImage?

    func render(_ source: CGImage, geometry: ImageGeometry, crop: CropSelection) -> Frame? {
        guard !Task.isCancelled else { return nil }
        let image: CGImage
        if cachedSource === source, cachedGeometry == geometry, let cachedImage {
            image = cachedImage
        } else {
            guard let rendered = GeometryRenderer.render(source, geometry: geometry) else {
                return nil
            }
            image = rendered
            cachedSource = source
            cachedGeometry = geometry
            cachedImage = image
        }
        guard !Task.isCancelled else { return nil }
        if crop.normalizedRect == CropSelection.fullImage {
            return Frame(geometry: image, display: image, histogram: PhotoHistogram.make(image))
        }
        guard
            let display = image.cropping(
                to: crop.pixelRect(in: CGSize(width: image.width, height: image.height)))
        else { return nil }
        return Frame(geometry: image, display: display, histogram: PhotoHistogram.make(display))
    }
    func discard(_ source: CGImage) {
        guard cachedSource === source else { return }
        cachedSource = nil
        cachedGeometry = nil
        cachedImage = nil
    }
}
