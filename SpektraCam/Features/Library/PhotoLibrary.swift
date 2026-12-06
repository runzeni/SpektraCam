import CoreGraphics
import CoreLocation
import Foundation
#if canImport(MapKit)
import MapKit
#endif
import Observation
import OSLog
import SwiftData

/// The database owns the index and recipe. Original files never change after import.
@MainActor @Observable final class PhotoLibrary {
    static let recentlyDeletedRetention: TimeInterval = 30 * 86_400
    enum DeletedDuplicatePolicy: Sendable { case requireConfirmation, ignoreBackgroundRetry }
    struct DeletedDuplicateError: LocalizedError, Sendable {
        let photoIDs: Set<UUID>
        var errorDescription: String? {
            String(
                localized: "recently_deleted.duplicate_error",
                defaultValue: "This photo is already in Recently Deleted.")
        }
    }

    private(set) var photos: [LibraryPhoto] = []
    private(set) var deletedPhotos: [DeletedPhoto] = []
    var saveFailure: String?
    let files: LibraryFiles
    let images: LibraryImages
    let luts: LUTLibrary
    let formulae: FormulaLibrary
    let history: PhotoHistoryStore
    private(set) var historyCache: [UUID: PhotoHistorySnapshot] = [:]
    @ObservationIgnored private var historyCacheOrder: [UUID] = []
    @ObservationIgnored private var dirtyHistoryIDs: Set<UUID> = []
    @ObservationIgnored private let historyCacheLimit = 32
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var records: [UUID: LibrarySchemaV1.Record] = [:]
    @ObservationIgnored private var deletedRecords: [UUID: LibrarySchemaV3.DeletedRecord] = [:]
    @ObservationIgnored private var starredRecords: [UUID: LibrarySchemaV4.StarredRecord] = [:]
    @ObservationIgnored private var purgingIDs: Set<UUID> = []
    @ObservationIgnored var failNextSaveForTesting = false
    @ObservationIgnored private var indexByID: [UUID: Int] = [:]
    private struct FilterCacheKey: Hashable {
        let filter: LibraryFilter
        let sortOrder: LibrarySortOrder
    }
    @ObservationIgnored private var filterCache: [FilterCacheKey: FilterSnapshot] = [:]
    @ObservationIgnored private var filterCacheDay: Date?
    private(set) var importedAssetIdentifiers: [String] = []
    private(set) var applePhotosIDs: Set<UUID> = []
    @ObservationIgnored private var sources: [String: LibrarySchemaV2.PhotosSource] = [:]
    @ObservationIgnored private var pending: [UUID: EditRecipe?] = [:]
    @ObservationIgnored private var saves: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var locationResolutionTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var recoveryChain: Task<Void, Never>?
    /// The look last copied. Kept for this run of the app.
    private(set) var copiedLook: LookClip?
    /// What the last paste replaced, until one of those photos is edited some other way.
    private(set) var pasteUndo: PasteUndo?
    struct FilterSnapshot {
        let visible: [LibraryPhoto]
        let sections: [(day: Date, photos: [LibraryPhoto])]
        let editedIDs: Set<UUID>
    }
    struct PasteUndo {
        fileprivate let previous: [UUID: Data?]
        fileprivate let luts: Set<String>
        var count: Int { previous.count }
        func contains(_ id: UUID) -> Bool { previous.keys.contains(id) }
    }
    struct PasteOutcome {
        var pasted = 0
        /// Photos whose edits belong to another film model revision.
        var skipped = 0
    }

    init(
        root: URL? = nil, cache: URL? = nil, modelDirectory: URL? = nil,
        now: @escaping () -> Date = { Date() }
    ) throws {
        self.now = now
        let root =
            try root
            ?? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            ).appendingPathComponent("SpektraCam")
        let cache =
            try cache
            ?? FileManager.default.url(
                for: .cachesDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            ).appendingPathComponent("SpektraCam")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: LibrarySchemaV4.self)
        let configuration = ModelConfiguration(
            "Library", schema: schema,
            url: root.appendingPathComponent("Library.store"), cloudKitDatabase: .none)
        container = try ModelContainer(
            for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
        context = ModelContext(container)
        context.autosaveEnabled = false
        for record in try context.fetch(FetchDescriptor<LibrarySchemaV1.Record>()) {
            records[record.id] = record
        }
        var cleanedOrphanRecords = false
        for tombstone in try context.fetch(FetchDescriptor<LibrarySchemaV3.DeletedRecord>()) {
            if records[tombstone.photoID] != nil {
                deletedRecords[tombstone.photoID] = tombstone
            } else {
                context.delete(tombstone)
                cleanedOrphanRecords = true
            }
        }
        for star in try context.fetch(FetchDescriptor<LibrarySchemaV4.StarredRecord>()) {
            if records[star.photoID] != nil {
                starredRecords[star.photoID] = star
            } else {
                context.delete(star)
                cleanedOrphanRecords = true
            }
        }
        if cleanedOrphanRecords { try? context.save() }
        files = try LibraryFiles(root: root, cache: cache, validIDs: Set(records.keys))
        images = LibraryImages(files: files, directory: modelDirectory ?? Bundle.main.resourceURL!)
        luts = LUTLibrary(root: root)
        formulae = FormulaLibrary(root: root)
        history = PhotoHistoryStore(root: root, validIDs: Set(records.keys))
        for source in try context.fetch(FetchDescriptor<LibrarySchemaV2.PhotosSource>()) {
            sources[source.assetIdentifier] = source
        }
        try reloadDerivedState()
    }
    private func isDeleted(_ id: UUID) -> Bool {
        deletedRecords[id] != nil || purgingIDs.contains(id)
    }
    private func saveContext() throws {
        if failNextSaveForTesting {
            failNextSaveForTesting = false
            throw CocoaError(.fileWriteNoPermission)
        }
        try context.save()
    }
    private func snapshot(for record: LibrarySchemaV1.Record) throws -> LibraryPhoto {
        var result = try record.snapshot()
        result.isStarred = starredRecords[record.id] != nil
        return result
    }
    private func reloadDerivedState() throws {
        let reference = now()
        var active: [LibraryPhoto] = []
        active.reserveCapacity(records.count)
        var deleted: [DeletedPhoto] = []
        for record in records.values {
            guard !purgingIDs.contains(record.id) else { continue }
            let snapshot = try snapshot(for: record)
            if let tombstone = deletedRecords[record.id] {
                if tombstone.expiresAt > reference {
                    deleted.append(
                        DeletedPhoto(
                            photo: snapshot, deletedAt: tombstone.deletedAt, expiresAt: tombstone.expiresAt))
                }
            } else {
                active.append(snapshot)
            }
        }
        photos = active.sorted(by: Self.order)
        deletedPhotos = deleted.sorted {
            $0.deletedAt == $1.deletedAt ? Self.order($0.photo, $1.photo) : $0.deletedAt > $1.deletedAt
        }
        rebuildIndex()
        importedAssetIdentifiers = sources.values
            .filter { !isDeleted($0.photoID) }
            .map(\.assetIdentifier)
            .sorted()
        applePhotosIDs = Set(sources.values.map(\.photoID))
    }
    private static func order(_ a: LibraryPhoto, _ b: LibraryPhoto) -> Bool {
        a.date == b.date
            ? (a.importedAt == b.importedAt
                ? a.id.uuidString < b.id.uuidString : a.importedAt < b.importedAt)
            : a.date < b.date
    }
    /// Most recently added photo by import time, immune to future-dated EXIF timestamps.
    var latestAddedPhoto: LibraryPhoto? {
        photos.max { a, b in
            a.importedAt == b.importedAt
                ? (a.date == b.date ? a.id.uuidString < b.id.uuidString : a.date < b.date)
                : a.importedAt < b.importedAt
        }
    }
    private func rebuildIndex() {
        indexByID.removeAll(keepingCapacity: true)
        for (index, item) in photos.enumerated() {
            indexByID[item.id] = index
        }
        filterCache.removeAll()
    }
    private func updatePhoto(_ updated: LibraryPhoto) {
        guard !isDeleted(updated.id) else { return }
        if let index = indexByID[updated.id], photos.indices.contains(index),
            photos[index].id == updated.id
        {
            photos[index] = updated
            filterCache.removeAll()
        } else if let index = photos.firstIndex(where: { $0.id == updated.id }) {
            photos[index] = updated
            rebuildIndex()
        }
    }
    func photo(_ id: UUID) -> LibraryPhoto? {
        let current = photos
        if let index = indexByID[id], current.indices.contains(index), current[index].id == id {
            return current[index]
        }
        return current.first { $0.id == id }
    }
    /// Memoized per-filter visible slice, day sections, and edited-photo set so selection
    /// taps and UI state transitions stay O(1) even with thousands of photos.
    func grouped(
        for filter: LibraryFilter, sortOrder: LibrarySortOrder = .dateCaptured
    ) -> FilterSnapshot {
        let current = photos
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        if filterCacheDay != today {
            filterCache.removeAll()
            filterCacheDay = today
        }
        let cacheKey = FilterCacheKey(filter: filter, sortOrder: sortOrder)
        if let cached = filterCache[cacheKey] { return cached }
        let filtered = filter == .all ? current : current.filter { filter.includes($0) }
        let visible: [LibraryPhoto]
        var sections: [(day: Date, photos: [LibraryPhoto])] = []
        var editedIDs = Set<UUID>()
        switch sortOrder {
        case .dateCaptured:
            visible = filtered
            for item in visible.reversed() {
                if item.hasEdits { editedIDs.insert(item.id) }
                let day = calendar.startOfDay(for: item.date)
                if sections.last?.day == day {
                    sections[sections.count - 1].photos.append(item)
                } else {
                    sections.append((day, [item]))
                }
            }
        case .dateAdded:
            visible = filtered.sorted { a, b in
                a.importedAt == b.importedAt ? Self.order(a, b) : a.importedAt < b.importedAt
            }
            for item in visible where item.hasEdits { editedIDs.insert(item.id) }
            if !visible.isEmpty {
                sections = [(day: Date.distantPast, photos: Array(visible.reversed()))]
            }
        }
        let snapshot = FilterSnapshot(visible: visible, sections: sections, editedIDs: editedIDs)
        filterCache[cacheKey] = snapshot
        return snapshot
    }
    func filteredPhotos(
        _ filter: LibraryFilter, sortOrder: LibrarySortOrder = .dateCaptured
    ) -> [LibraryPhoto] {
        grouped(for: filter, sortOrder: sortOrder).visible
    }
    func setStarred(_ starred: Bool, for ids: Set<UUID>) throws {
        var inserted: [(UUID, LibrarySchemaV4.StarredRecord)] = []
        var removed: [(UUID, LibrarySchemaV4.StarredRecord)] = []
        for id in ids {
            guard records[id] != nil, !isDeleted(id) else { continue }
            if starred {
                guard starredRecords[id] == nil else { continue }
                let star = LibrarySchemaV4.StarredRecord(photoID: id, starredAt: now())
                context.insert(star)
                inserted.append((id, star))
            } else if let star = starredRecords[id] {
                context.delete(star)
                removed.append((id, star))
            }
        }
        guard !inserted.isEmpty || !removed.isEmpty else { return }
        do { try saveContext() } catch {
            context.rollback()
            throw error
        }
        for (id, star) in inserted { starredRecords[id] = star }
        for (id, _) in removed { starredRecords[id] = nil }
        for (id, _) in inserted {
            if let record = records[id] { updatePhoto(try snapshot(for: record)) }
        }
        for (id, _) in removed {
            if let record = records[id] { updatePhoto(try snapshot(for: record)) }
        }
    }
    @discardableResult func toggleStar(for id: UUID) throws -> Bool {
        let next = starredRecords[id] == nil
        try setStarred(next, for: [id])
        return next
    }
    func handleSceneBackground() async {
        savePending()
        await flushDirtyHistories()
        await files.discardPreparedPhoto()
        await images.trimForBackground()
    }
    @discardableResult func importPhoto(
        _ url: URL, now importTime: Date = Date(), assetIdentifier: String? = nil,
        deletedPolicy: DeletedDuplicatePolicy = .requireConfirmation
    )
        async throws -> LibraryPhoto
    {
        await purgeExpired()
        if let assetIdentifier, let id = sources[assetIdentifier]?.photoID, !purgingIDs.contains(id) {
            if let existing = photo(id) { return existing }
            if let tombstone = deletedRecords[id], tombstone.expiresAt > now(), let record = records[id] {
                switch deletedPolicy {
                case .requireConfirmation: throw DeletedDuplicateError(photoIDs: [id])
                case .ignoreBackgroundRetry: return try snapshot(for: record)
                }
            }
        }
        let importStarted = ProcessInfo.processInfo.systemUptime
        let imported = try await files.importPhoto(from: url, now: importTime)
        Log.camera.debug(
            "Library import \(url.pathExtension.uppercased()) prepared in \(Int(((ProcessInfo.processInfo.systemUptime - importStarted) * 1000).rounded())) ms")
        if let existing = records.values.first(where: {
            !purgingIDs.contains($0.id) && $0.contentHash == imported.contentHash
        }) {
            try await files.removeFiles(imported)
            if let tombstone = deletedRecords[existing.id], tombstone.expiresAt > now() {
                if let assetIdentifier, sources[assetIdentifier] == nil, deletedPolicy == .requireConfirmation {
                    try rememberSource(assetIdentifier, photoID: existing.id)
                }
                switch deletedPolicy {
                case .requireConfirmation: throw DeletedDuplicateError(photoIDs: [existing.id])
                case .ignoreBackgroundRetry: return try snapshot(for: existing)
                }
            }
            try rememberSource(assetIdentifier, photoID: existing.id)
            return try snapshot(for: existing)
        }
        do {
            let record = try LibrarySchemaV1.Record(imported)
            context.insert(record)
            try rememberSource(assetIdentifier, photoID: imported.id)  // Saves the record and identifier together.
            records[imported.id] = record
            photos.append(imported)
            photos.sort(by: Self.order)
            rebuildIndex()
        } catch {
            context.rollback()
            try? await files.removeFiles(imported)
            throw error
        }
        resolveLocationIfNeeded(for: imported.id)
        return imported
    }
    private func rememberSource(_ identifier: String?, photoID: UUID) throws {
        let source = identifier.map {
            LibrarySchemaV2.PhotosSource(assetIdentifier: $0, photoID: photoID)
        }
        if let source { context.insert(source) }
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
        if let source {
            sources[source.assetIdentifier] = source
            if !isDeleted(photoID) {
                importedAssetIdentifiers = sources.values
                    .filter { !isDeleted($0.photoID) }
                    .map(\.assetIdentifier)
                    .sorted()
            }
            applePhotosIDs.insert(source.photoID)
        }
    }

    struct CaptureRecoveryReport: Sendable {
        var imported = 0
        var importedByURL: [URL: LibraryPhoto] = [:]
        var newlyQuarantined: [URL] = []
        var totalQuarantined: [URL] = []
        var transientError: String?
    }

    /// Remove an inbox file only after its original and database record are durable.
    /// Permanently unreadable image files are quarantined to `CameraInbox/Unreadable` so they
    /// never block subsequent camera captures.
    @discardableResult func recoverCaptures() async throws -> Int {
        let report = await recoverCaptureBatch(includeQuarantined: false)
        if let transientError = report.transientError {
            throw NSError(
                domain: "PhotoLibrary.Recovery", code: 1,
                userInfo: [NSLocalizedDescriptionKey: transientError])
        }
        if !report.newlyQuarantined.isEmpty {
            throw LibraryFiles.Failure.image
        }
        return report.imported
    }

    @discardableResult func recoverCaptureBatch(includeQuarantined: Bool = false) async
        -> CaptureRecoveryReport
    {
        let previous = recoveryChain
        var report = CaptureRecoveryReport()
        let current = Task { @MainActor in
            await previous?.value
            report = await self.drainCaptures(includeQuarantined: includeQuarantined)
        }
        recoveryChain = current
        await current.value
        return report
    }

    private func drainCaptures(includeQuarantined: Bool) async -> CaptureRecoveryReport {
        var report = CaptureRecoveryReport()
        do {
            var targets = try await files.pendingCaptures()
            if includeQuarantined {
                targets += (try? await files.unreadableCaptures()) ?? []
            }
            for url in targets {
                do {
                    let canonicalURL = CameraInbox.canonicalURL(url)
                    let photo = try await importPhoto(url, deletedPolicy: .ignoreBackgroundRetry)
                    try await files.removeCapture(url)
                    report.imported += 1
                    report.importedByURL[canonicalURL] = photo
                } catch LibraryFiles.Failure.image {
                    if url.deletingLastPathComponent().lastPathComponent != "Unreadable" {
                        if let quarantined = try? await files.quarantineCapture(url) {
                            report.newlyQuarantined.append(quarantined)
                        } else {
                            report.newlyQuarantined.append(url)
                        }
                    }
                } catch {
                    if report.transientError == nil { report.transientError = error.localizedDescription }
                }
            }
            report.totalQuarantined = (try? await files.unreadableCaptures()) ?? []
        } catch {
            report.transientError = error.localizedDescription
        }
        return report
    }

    var usedLUTIdentifiers: Set<String> {
        var ids = Set<String>()
        for record in records.values {
            if let data = record.recipeData {
                guard let recipe = try? JSONDecoder().decode(EditRecipe.self, from: data) else {
                    return luts.availableIDs
                }
                ids.formUnion(recipe.look.activeIdentifiers)
            }
        }
        for recipe in pending.values { ids.formUnion(recipe?.look.activeIdentifiers ?? []) }
        ids.formUnion(copiedLook?.recipe.look.activeIdentifiers ?? [])
        ids.formUnion(pasteUndo?.luts ?? [])
        return ids
    }
    /// Repair old iOS RAW index entries (including pre-v1.1 unrotated dimensions) without decoding pixels or changing originals/edits.
    func repairRAWDimensions() async throws {
        for photo in photos where photo.isRAW {
            try Task.checkCancellation()
            guard await files.rawNeedsDimensionRepair(photo),
                let size = await files.nativeRAWSize(photo), size.width > 0, size.height > 0,
                let record = records[photo.id]
            else { continue }
            var metadata = photo.metadata
            metadata.width = Int(size.width)
            metadata.height = Int(size.height)
            guard metadata != photo.metadata else { continue }
            record.metadataData = try JSONEncoder().encode(metadata)
            try context.save()
            updatePhoto(try snapshot(for: record))
        }
    }
    func queueRecipe(_ recipe: EditRecipe?, for id: UUID, immediate: Bool = false) {
        guard records[id] != nil, !isDeleted(id) else { return }
        pending[id] = recipe
        saves[id]?.cancel()
        if immediate {
            do { try flush(id) } catch { saveFailure = error.localizedDescription }
        } else {
            saves[id] = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                do { try self.flush(id) } catch { self.saveFailure = error.localizedDescription }
            }
        }
    }
    func flushPending() throws { for id in Array(pending.keys) { try flush(id) } }
    /// Flush, and surface a failure through `saveFailure` instead of throwing.
    func savePending() {
        do { try flushPending() } catch { saveFailure = error.localizedDescription }
    }
    /// Publish saved editor changes when returning through Camera, without rebuilding
    /// gallery thumbnails on every slider update while the editor is still open.
    func flushForLibrary() throws {
        try flushPending()
        var changed = false
        for index in photos.indices {
            let id = photos[index].id
            guard !isDeleted(id), let record = records[id], record.renderKey != photos[index].renderKey
            else { continue }
            photos[index] = try snapshot(for: record)
            changed = true
        }
        if changed { filterCache.removeAll() }
    }
    private func flush(_ id: UUID) throws {
        guard let entry = pending[id], let record = records[id], !isDeleted(id) else { return }
        try persistRecipe(entry, record: record)
        pending.removeValue(forKey: id)
        saveFailure = nil
    }
    private func persistRecipe(_ recipe: EditRecipe?, record: LibrarySchemaV1.Record) throws {
        let data = try recipe.map(LibraryPhoto.recipeData)
        guard data != record.recipeData else { return }
        let previousData = record.recipeData
        let previousKey = record.renderKey
        record.recipeData = data
        record.renderKey = data.map(LibraryPhoto.key) ?? "original"
        do { try context.save() } catch {
            record.recipeData = previousData
            record.renderKey = previousKey
            throw error
        }
        // Undo restores exactly what a paste replaced. A later edit makes that stale.
        if pasteUndo?.contains(record.id) == true { pasteUndo = nil }
    }
    func copyLook(_ recipe: EditRecipe, from id: UUID?) {
        copiedLook = LookClip(recipe, sourceID: id)
    }
    func copyLook(from id: UUID) throws {
        guard let recipe = try recipe(id) else { return }
        guard recipe.upstreamRevision == EditRecipe().upstreamRevision else {
            throw LibraryFiles.Failure.image
        }
        copyLook(recipe, from: id)
    }
    /// Replace the chosen parts of each photo's edit with the copied look, as one saved change.
    /// Crop and rotation stay with each photo. `undoPaste` puts every photo back.
    @discardableResult func pasteLook(_ parts: Set<EditRecipe.Part>, to ids: Set<UUID>) async throws
        -> PasteOutcome
    {
        guard let clip = copiedLook else { return PasteOutcome() }
        return try await apply(parts, of: clip.recipe, to: ids)
    }
    /// Apply a saved formula the same way. A formula that calls for a LUT that is not installed
    /// is refused; applying the rest would quietly give a different picture.
    @discardableResult func applyFormula(
        _ formula: Formula, parts: Set<EditRecipe.Part>? = nil, to ids: Set<UUID>
    ) async throws -> PasteOutcome {
        guard formula.missingLUTs(installed: luts.availableIDs).isEmpty else {
            throw CubeLUT.Failure.missing
        }
        return try await apply(
            Set(formula.parts).intersection(parts ?? Set(formula.parts)), of: formula.recipe, to: ids,
            partVersions: formula.partVersions,
            appliedFormula: (id: formula.id, name: formula.name))
    }
    /// The photo as a formula would leave it, for a thumbnail. Nothing is saved.
    func preview(
        _ photo: LibraryPhoto, base: EditRecipe? = nil, applying formula: Formula
    ) -> LibraryPhoto? {
        guard !formula.parts.isEmpty,
            formula.missingLUTs(installed: luts.availableIDs).isEmpty,
            let current = base ?? (try? recipe(photo.id) ?? EditorDefaults.originalRecipe(temperature: nil)),
            current.upstreamRevision == formula.recipe.upstreamRevision
        else { return nil }
        var next = formula.applied(to: current, rawTarget: photo.isRAW, rollRandomCaption: false)
        if photo.metadata.width > 0, photo.metadata.height > 0 {
            next.constrainFilmEdgeCrop(
                imageSize: CGSize(width: photo.metadata.width, height: photo.metadata.height))
        }
        let committed = photo.recipeData.flatMap { try? JSONDecoder().decode(EditRecipe.self, from: $0) }
            ?? EditorDefaults.originalRecipe(temperature: nil)
        if next.withoutAppliedFormula == committed.withoutAppliedFormula {
            return photo
        }
        guard let data = try? LibraryPhoto.recipeData(next) else { return nil }
        var result = photo
        result.recipeData = data
        result.renderKey = LibraryPhoto.key(data)
        result.isEphemeralPreview = true
        return result
    }
    private func apply(
        _ parts: Set<EditRecipe.Part>, of source: EditRecipe, to ids: Set<UUID>,
        partVersions: [EditRecipe.Part: Int] = [:],
        appliedFormula: (id: UUID, name: String)? = nil
    ) async throws -> PasteOutcome {
        guard !parts.isEmpty else { return PasteOutcome() }
        try flushPending()
        var outcome = PasteOutcome()
        var changes: [(record: LibrarySchemaV1.Record, data: Data?, key: String, updated: Data)] = []
        var luts = Set<String>()
        for id in ids {
            guard let record = records[id], !isDeleted(id), let photo = photo(id) else { continue }
            let saved = try record.recipeData.map { try JSONDecoder().decode(EditRecipe.self, from: $0) }
            let base = saved ?? EditorDefaults.originalRecipe(temperature: nil)
            guard base.upstreamRevision == source.upstreamRevision else {
                outcome.skipped += 1
                continue
            }
            var next = base.taking(parts, from: source, rawTarget: photo.isRAW, partVersions: partVersions)
            if parts.contains(.darkroom), let db = next.dateBack, db.randomPhrase, db.usesCaption {
                next.dateBack?.autoboyPhrase = DateBackConfig.AutoboyPhrase.allCases.randomElement() ?? .iLoveYou
            }
            if let meta = appliedFormula {
                next.appliedFormula = EditRecipe.AppliedFormula(
                    id: meta.id, name: meta.name, baseDigest: next.formulaStateDigest)
            }
            if photo.metadata.width > 0, photo.metadata.height > 0 {
                next.constrainFilmEdgeCrop(
                    imageSize: CGSize(width: photo.metadata.width, height: photo.metadata.height))
            }
            guard next != base else { continue }
            changes.append((record, record.recipeData, record.renderKey, try LibraryPhoto.recipeData(next)))
            luts.formUnion(saved?.look.identifiers ?? [])
        }
        guard !changes.isEmpty else { return outcome }
        for change in changes {
            change.record.recipeData = change.updated
            change.record.renderKey = LibraryPhoto.key(change.updated)
        }
        try saveRecipes(restoring: changes.map { ($0.record, $0.data, $0.key) })
        pasteUndo = PasteUndo(
            previous: Dictionary(uniqueKeysWithValues: changes.map { ($0.record.id, $0.data) }), luts: luts)
        for change in changes {
            let previousRecipe = change.data.flatMap { try? JSONDecoder().decode(EditRecipe.self, from: $0) }
            await recordHistoryStep(
                for: change.record.id, previousRecipe: previousRecipe, previousKey: change.key,
                newKey: change.record.renderKey)
        }
        await images.discardPreviews()
        outcome.pasted = changes.count
        return outcome
    }
    func undoPaste() async throws {
        try flushPending()  // A pending edit of one of these photos withdraws the undo.
        guard let undo = pasteUndo else { return }
        var changes: [(LibrarySchemaV1.Record, Data?, String)] = []
        for (id, data) in undo.previous {
            guard let record = records[id], !isDeleted(id) else { continue }
            changes.append((record, record.recipeData, record.renderKey))
            record.recipeData = data
            record.renderKey = data.map(LibraryPhoto.key) ?? "original"
        }
        try saveRecipes(restoring: changes)
        for (record, previousData, previousKey) in changes {
            var snap = await loadHistorySnapshot(for: record.id, expectedRenderKey: previousKey)
            let pastedRecipe = previousData.flatMap { try? JSONDecoder().decode(EditRecipe.self, from: $0) }
            if !snap.undo.isEmpty { _ = snap.undo.popLast() }
            snap.redo.append(pastedRecipe)
            snap.renderKey = record.renderKey
            snap.trim(maxSteps: UndoHistorySettings.maxSteps)
            storeHistoryInCache(snap, for: record.id)
            await history.save(snap, for: record.id)
        }
        pasteUndo = nil
        await images.discardPreviews()
    }
    /// Save records whose recipes were just replaced, or put all of them back.
    private func saveRecipes(restoring changes: [(LibrarySchemaV1.Record, Data?, String)]) throws {
        do { try context.save() } catch {
            for (record, data, key) in changes {
                record.recipeData = data
                record.renderKey = key
            }
            throw error
        }
        for (record, _, _) in changes {
            updatePhoto(try snapshot(for: record))
        }
    }
    /// Commit reference changes before deleting files. Failure keeps original files and all other adjustments.
    func forceDeleteLUTs(_ ids: Set<String>) async throws {
        try flushPending()
        var changes: [(LibrarySchemaV1.Record, Data?, String, Data)] = []
        for record in records.values {
            guard let data = record.recipeData else { continue }
            let recipe = try JSONDecoder().decode(EditRecipe.self, from: data)
            guard !recipe.look.identifiers.isDisjoint(with: ids) else { continue }
            let updated = try LibraryPhoto.recipeData(recipe.removingLUTs(ids))
            changes.append((record, record.recipeData, record.renderKey, updated))
        }
        for (record, _, _, updated) in changes {
            record.recipeData = updated
            record.renderKey = LibraryPhoto.key(updated)
        }
        do { try context.save() } catch {
            for (record, data, key, _) in changes {
                record.recipeData = data
                record.renderKey = key
            }
            throw error
        }
        for (record, _, _, _) in changes {
            updatePhoto(try snapshot(for: record))
        }
        luts.clearReferences(to: ids)
        copiedLook = copiedLook?.removingLUTs(ids)
        pasteUndo = nil
        let updatedKeys = Dictionary(uniqueKeysWithValues: changes.map { ($0.0.id, $0.0.renderKey) })
        for key in Array(historyCache.keys) {
            if var snap = historyCache[key] {
                snap.removeLUTs(ids)
                if let nextKey = updatedKeys[key] { snap.renderKey = nextKey }
                historyCache[key] = snap
            }
        }
        await history.removeLUTs(ids, updatedRenderKeys: updatedKeys)
        await images.discardPreviews()
        try await luts.remove(ids, protected: usedLUTIdentifiers)
    }
    func revert(_ ids: Set<UUID>) async throws {
        var reverted: [(id: UUID, previousRecipe: EditRecipe?, previousKey: String)] = []
        for id in ids {
            guard let record = records[id], !isDeleted(id), record.recipeData != nil else { continue }
            let previousRecipe = record.recipeData.flatMap { try? JSONDecoder().decode(EditRecipe.self, from: $0) }
            let previousKey = record.renderKey
            saves[id]?.cancel()
            try persistRecipe(nil, record: record)
            pending.removeValue(forKey: id)
            updatePhoto(try snapshot(for: record))
            reverted.append((id, previousRecipe, previousKey))
        }
        for entry in reverted {
            await recordHistoryStep(
                for: entry.id, previousRecipe: entry.previousRecipe, previousKey: entry.previousKey,
                newKey: "original")
        }
        await images.discardPreviews()
    }
    func finishEditing(_ id: UUID, recipe: EditRecipe?, historySnapshot: PhotoHistorySnapshot? = nil) async throws {
        guard let record = records[id], !isDeleted(id) else { throw LibraryFiles.Failure.missing }
        saves[id]?.cancel()
        if recipe == nil && record.recipeData == nil {
            pending.removeValue(forKey: id)
            if let historySnapshot {
                await persistHistorySnapshot(historySnapshot, for: id, renderKey: "original")
            }
            return
        }
        if let recipe, let data = record.recipeData,
            try JSONDecoder().decode(EditRecipe.self, from: data) == recipe
        {
            // Do not rewrite an unchanged legacy recipe just because its decoded schema
            // is newer. A pending save may already have updated only the database.
            pending.removeValue(forKey: id)
            updatePhoto(try snapshot(for: record))
            if let historySnapshot {
                await persistHistorySnapshot(historySnapshot, for: id, renderKey: record.renderKey)
            }
            return
        }
        if let recipe {
            pending[id] = recipe
            try flush(id)
        } else {
            pending.removeValue(forKey: id)
            try persistRecipe(nil, record: record)
        }
        let saved = try snapshot(for: record)
        if let historySnapshot {
            await persistHistorySnapshot(historySnapshot, for: id, renderKey: saved.renderKey)
        }
        // Caches are replaceable. A cache failure must not undo a durable recipe save.
        // Viewer previews have their own resolution and color policy. Rebuild from the source,
        // rather than storing an editor interaction proxy under a higher-quality cache key.
        await images.discardPreviews()
        updatePhoto(saved)
    }
    func recipe(_ id: UUID) throws -> EditRecipe? {
        guard let record = records[id] else { throw LibraryFiles.Failure.missing }
        if let entry = pending[id] { return entry }
        guard let data = record.recipeData else { return nil }
        // Preserve unknown or damaged recipes. Never replace them with defaults.
        return try JSONDecoder().decode(EditRecipe.self, from: data)
    }

    // MARK: - Unified Per-Photo History

    nonisolated static func renderKey(for recipe: EditRecipe?) -> String {
        guard let recipe, let data = try? LibraryPhoto.recipeData(recipe) else { return "original" }
        return LibraryPhoto.key(data)
    }

    func cachedHistory(for id: UUID) -> PhotoHistorySnapshot? {
        guard let currentKey = photo(id)?.renderKey ?? records[id]?.renderKey,
            let snap = historyCache[id], snap.renderKey == currentKey
        else { return nil }
        return snap
    }

    @discardableResult
    func loadHistory(for id: UUID) async -> PhotoHistorySnapshot {
        let key = photo(id)?.renderKey ?? records[id]?.renderKey ?? "original"
        let snap = await loadHistorySnapshot(for: id, expectedRenderKey: key)
        storeHistoryInCache(snap, for: id)
        return snap
    }

    func updateHistory(_ snapshot: PhotoHistorySnapshot, for id: UUID, persist: Bool) {
        var trimmed = snapshot
        trimmed.trim(maxSteps: UndoHistorySettings.maxSteps)
        storeHistoryInCache(trimmed, for: id)
        if persist {
            dirtyHistoryIDs.remove(id)
            let store = history
            Task { await store.save(trimmed, for: id) }
        } else {
            dirtyHistoryIDs.insert(id)
        }
    }

    func flushDirtyHistories() async {
        let ids = Array(dirtyHistoryIDs)
        dirtyHistoryIDs.removeAll()
        for id in ids {
            if let snap = historyCache[id] {
                await history.save(snap, for: id)
            }
        }
    }

    func undoPhoto(_ id: UUID) async throws {
        try flushPending()
        guard let record = records[id], !isDeleted(id) else { return }
        let currentRecipe = try recipe(id)
        var snap = await loadHistorySnapshot(for: id, expectedRenderKey: record.renderKey)
        guard let target = snap.undo.popLast() else { return }
        snap.redo.append(currentRecipe)
        try await commitPhotoHistoryTransition(record: record, target: target, snapshot: snap)
    }

    func redoPhoto(_ id: UUID) async throws {
        try flushPending()
        guard let record = records[id], !isDeleted(id) else { return }
        let currentRecipe = try recipe(id)
        var snap = await loadHistorySnapshot(for: id, expectedRenderKey: record.renderKey)
        guard let target = snap.redo.popLast() else { return }
        snap.undo.append(currentRecipe)
        try await commitPhotoHistoryTransition(record: record, target: target, snapshot: snap)
    }

    func resetPhotoCrop(_ id: UUID) async throws {
        try await applyScopedPhotoReset(id) { current, photo in
            let size = CGSize(width: photo.metadata.width, height: photo.metadata.height)
            guard current.canResetCrop(imageSize: size) else { return current }
            return current.resettingCrop(imageSize: size)
        }
    }

    func resetPhotoEditor(_ id: UUID) async throws {
        try await applyScopedPhotoReset(id) { current, photo in
            guard current.hasActiveEditorEdits else { return current }
            let unedited = EditorDefaults.originalRecipe(temperature: nil)
            return current.resettingEditorEdits(unedited: unedited, isRAW: photo.isRAW)
        }
    }

    func resetPhotoDarkroom(_ id: UUID) async throws {
        try await applyScopedPhotoReset(id) { current, photo in
            guard current.hasAnyDarkroomEdits else { return current }
            let size = CGSize(width: photo.metadata.width, height: photo.metadata.height)
            return current.resettingDarkroomEdits(isRAW: photo.isRAW, imageSize: size)
        }
    }

    func revertPhotoToOriginal(_ id: UUID) async throws {
        try flushPending()
        guard let record = records[id], !isDeleted(id), let currentRecipe = try recipe(id) else { return }
        var snap = await loadHistorySnapshot(for: id, expectedRenderKey: record.renderKey)
        snap.undo.append(currentRecipe)
        snap.redo.removeAll()
        try await commitPhotoHistoryTransition(record: record, target: nil, snapshot: snap)
    }

    private func applyScopedPhotoReset(
        _ id: UUID, transform: (EditRecipe, LibraryPhoto) -> EditRecipe
    ) async throws {
        try flushPending()
        guard let record = records[id], !isDeleted(id),
            let item = photo(id),
            let currentRecipe = try recipe(id)
        else { return }
        let updated = transform(currentRecipe, item)
        guard updated != currentRecipe else { return }
        let size = CGSize(width: item.metadata.width, height: item.metadata.height)
        let target: EditRecipe? = updated.hasAnyMeaningfulEdits(imageSize: size) ? updated : nil
        var snap = await loadHistorySnapshot(for: id, expectedRenderKey: record.renderKey)
        snap.undo.append(currentRecipe)
        snap.redo.removeAll()
        try await commitPhotoHistoryTransition(record: record, target: target, snapshot: snap)
    }

    private func commitPhotoHistoryTransition(
        record: LibrarySchemaV1.Record, target: EditRecipe?, snapshot: PhotoHistorySnapshot
    ) async throws {
        saves[record.id]?.cancel()
        pending.removeValue(forKey: record.id)
        try persistRecipe(target, record: record)
        let saved = try self.snapshot(for: record)
        await persistHistorySnapshot(snapshot, for: record.id, renderKey: saved.renderKey)
        await images.discardPreviews()
        updatePhoto(saved)
    }

    private func recordHistoryStep(
        for id: UUID, previousRecipe: EditRecipe?, previousKey: String, newKey: String
    ) async {
        var snap = await loadHistorySnapshot(for: id, expectedRenderKey: previousKey)
        snap.undo.append(previousRecipe)
        snap.redo.removeAll()
        await persistHistorySnapshot(snap, for: id, renderKey: newKey)
    }

    private func persistHistorySnapshot(
        _ snapshot: PhotoHistorySnapshot, for id: UUID, renderKey: String
    ) async {
        var next = snapshot
        next.renderKey = renderKey
        next.trim(maxSteps: UndoHistorySettings.maxSteps)
        storeHistoryInCache(next, for: id)
        dirtyHistoryIDs.remove(id)
        await history.save(next, for: id)
    }

    private func loadHistorySnapshot(
        for id: UUID, expectedRenderKey: String
    ) async -> PhotoHistorySnapshot {
        if let cached = historyCache[id], cached.renderKey == expectedRenderKey {
            return cached
        }
        return await history.load(id, expectedRenderKey: expectedRenderKey)
    }

    private func storeHistoryInCache(_ snapshot: PhotoHistorySnapshot, for id: UUID) {
        historyCache[id] = snapshot
        historyCacheOrder.removeAll { $0 == id }
        historyCacheOrder.append(id)
        while historyCacheOrder.count > historyCacheLimit {
            let evicted = historyCacheOrder.removeFirst()
            if !dirtyHistoryIDs.contains(evicted) {
                historyCache.removeValue(forKey: evicted)
            }
        }
    }
    func setLocationName(_ name: String, for id: UUID) throws {
        guard let record = records[id], !isDeleted(id) else { return }
        record.locationName = name
        try context.save()
        updatePhoto(try snapshot(for: record))
    }

    private static var allowsAutomaticGeocoding: Bool {
        Bundle.main.bundleIdentifier != nil
            && !ProcessInfo.processInfo.arguments.contains("--ui-test-library")
    }

    func resolveLocationIfNeeded(for id: UUID) {
        guard Self.allowsAutomaticGeocoding,
              let item = photo(id),
              item.locationName == nil,
              let latitude = item.metadata.latitude,
              let longitude = item.metadata.longitude
        else { return }
        if let active = locationResolutionTasks[id] {
            _ = active
            return
        }
        locationResolutionTasks[id] = Task { @MainActor [weak self] in
            defer { self?.locationResolutionTasks[id] = nil }
            let name = await PhotoLocationGeocoder.shared.resolve(
                latitude: latitude, longitude: longitude)
            guard !Task.isCancelled, let self, let name, !name.isEmpty,
                  let current = self.photo(id), current.locationName == nil
            else { return }
            try? self.setLocationName(name, for: id)
        }
    }
    /// Soft-delete into Recently Deleted for 30 days, flushing pending edits atomically.
    func delete(_ ids: Set<UUID>) async throws {
        let targets = ids.filter { records[$0] != nil && !isDeleted($0) }
        guard !targets.isEmpty else { return }
        let ts = now()
        let expiresAt = ts.addingTimeInterval(Self.recentlyDeletedRetention)
        var backup: [(id: UUID, record: LibrarySchemaV1.Record, data: Data?, key: String)] = []
        var inserted: [(UUID, LibrarySchemaV3.DeletedRecord)] = []
        do {
            for id in targets {
                guard let record = records[id] else { continue }
                saves[id]?.cancel()
                saves[id] = nil
                backup.append((id, record, record.recipeData, record.renderKey))
                if let entry = pending[id] {
                    let data = try entry.map(LibraryPhoto.recipeData)
                    if data != record.recipeData {
                        record.recipeData = data
                        record.renderKey = data.map(LibraryPhoto.key) ?? "original"
                    }
                }
                let tombstone = LibrarySchemaV3.DeletedRecord(photoID: id, deletedAt: ts, expiresAt: expiresAt)
                context.insert(tombstone)
                inserted.append((id, tombstone))
            }
            try saveContext()
        } catch {
            context.rollback()
            for entry in backup {
                entry.record.recipeData = entry.data
                entry.record.renderKey = entry.key
            }
            throw error
        }
        for (id, tombstone) in inserted {
            deletedRecords[id] = tombstone
            pending.removeValue(forKey: id)
            if pasteUndo?.contains(id) == true { pasteUndo = nil }
        }
        try reloadDerivedState()
    }
    func recover(_ ids: Set<UUID>) async throws {
        guard !ids.isEmpty else { return }
        let current = now()
        var sawExpired = false
        var removing: [(UUID, LibrarySchemaV3.DeletedRecord)] = []
        for id in ids {
            guard !purgingIDs.contains(id), let tombstone = deletedRecords[id] else { continue }
            if tombstone.expiresAt <= current {
                sawExpired = true
                continue
            }
            removing.append((id, tombstone))
        }
        if !removing.isEmpty {
            for (_, tombstone) in removing { context.delete(tombstone) }
            do { try saveContext() } catch {
                context.rollback()
                throw error
            }
            for (id, _) in removing { deletedRecords[id] = nil }
            try reloadDerivedState()
        }
        if sawExpired { await purgeExpired() }
    }
    func purge(_ ids: Set<UUID>) async throws {
        try await commitPurge(ids, throwOnError: true)
    }
    func purgeExpired() async {
        let current = now()
        let expired = Set(
            deletedRecords.values.compactMap { tombstone in
                tombstone.expiresAt <= current ? tombstone.photoID : nil
            })
        guard !expired.isEmpty else { return }
        try? await commitPurge(expired, throwOnError: false)
    }
    private func commitPurge(_ ids: Set<UUID>, throwOnError: Bool) async throws {
        let claimed = ids.filter { records[$0] != nil && !purgingIDs.contains($0) }
        guard !claimed.isEmpty else { return }
        for id in claimed { purgingIDs.insert(id) }
        try? reloadDerivedState()
        let sourcesByPhoto = Dictionary(grouping: sources.values, by: \.photoID)
        var purgedAny = false
        defer {
            for id in claimed { purgingIDs.remove(id) }
            try? reloadDerivedState()
        }
        for id in claimed {
            guard let record = records[id] else { continue }
            saves[id]?.cancel()
            saves[id] = nil
            pending.removeValue(forKey: id)
            if pasteUndo?.contains(id) == true { pasteUndo = nil }
            let tombstone = deletedRecords[id]
            let starRecord = starredRecords[id]
            let links = sourcesByPhoto[id] ?? []
            do {
                let item = try snapshot(for: record)
                let staged = try await files.stageRemoval(item)
                context.delete(record)
                if let tombstone { context.delete(tombstone) }
                if let starRecord { context.delete(starRecord) }
                for link in links { context.delete(link) }
                do { try saveContext() } catch {
                    context.rollback()
                    try? await files.restore(staged, photo: item)
                    throw error
                }
                for link in links { sources[link.assetIdentifier] = nil }
                records[id] = nil
                deletedRecords[id] = nil
                starredRecords[id] = nil
                historyCache.removeValue(forKey: id)
                historyCacheOrder.removeAll { $0 == id }
                dirtyHistoryIDs.remove(id)
                purgedAny = true
                await history.remove(id)
                await files.finishRemoval(staged, photo: item)
            } catch {
                if throwOnError {
                    if purgedAny { await images.discardPreviews() }
                    throw error
                }
            }
        }
        if purgedAny { await images.discardPreviews() }
    }
}

private actor PhotoLocationGeocoder {
    static let shared = PhotoLocationGeocoder()

    struct GridKey: Hashable, Sendable {
        let latBucket: Int
        let lonBucket: Int

        init(latitude: Double, longitude: Double) {
            latBucket = Int((latitude * 500).rounded())
            lonBucket = Int((longitude * 500).rounded())
        }
    }

    private var cache: [GridKey: String] = [:]
    private var inFlight: [GridKey: Task<String?, Never>] = [:]
    private var lastNetworkAt: ContinuousClock.Instant?

    func resolve(latitude: Double, longitude: Double) async -> String? {
        let key = GridKey(latitude: latitude, longitude: longitude)
        if let hit = cache[key] { return hit }
        if let existing = inFlight[key] {
            return await existing.value
        }
        let task = Task<String?, Never> {
            let coordinate = CLLocation(latitude: latitude, longitude: longitude)
            if let first = await self.performRateLimitedLookup(coordinate: coordinate) {
                return first
            }
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return nil }
            return await self.performRateLimitedLookup(coordinate: coordinate)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result, !result.isEmpty {
            cache[key] = result
        }
        return result
    }

    private func performRateLimitedLookup(coordinate: CLLocation) async -> String? {
        let clock = ContinuousClock()
        if let last = lastNetworkAt {
            let elapsed = last.duration(to: clock.now)
            let minimumGap = Duration.milliseconds(350)
            if elapsed < minimumGap {
                try? await clock.sleep(for: minimumGap - elapsed)
            }
        }
        guard !Task.isCancelled else { return nil }
        lastNetworkAt = clock.now
        return await Self.lookupPlaceName(for: coordinate)
    }

    private static func lookupPlaceName(for coordinate: CLLocation) async -> String? {
        #if canImport(MapKit)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: coordinate) else { return nil }
            do {
                let items = try await withTaskCancellationHandler {
                    try await request.mapItems
                } onCancel: {
                    request.cancel()
                }
                if let item = items.first {
                    let candidates: [String?] = [
                        item.addressRepresentations?.cityWithContext,
                        item.addressRepresentations?.regionName,
                        item.name,
                    ]
                    return candidates
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first(where: { !$0.isEmpty })
                }
            } catch {
                return nil
            }
            return nil
        } else {
            return await legacyLookupPlaceName(for: coordinate)
        }
        #else
        return await legacyLookupPlaceName(for: coordinate)
        #endif
    }

    @available(iOS, deprecated: 26.0)
    @available(macOS, deprecated: 26.0)
    private static func legacyLookupPlaceName(for coordinate: CLLocation) async -> String? {
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await withTaskCancellationHandler {
                try await geocoder.reverseGeocodeLocation(coordinate)
            } onCancel: {
                geocoder.cancelGeocode()
            }
            if let placemark = placemarks.first {
                let primaryParts = [
                    placemark.locality ?? placemark.subLocality,
                    placemark.administrativeArea ?? placemark.country,
                ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !primaryParts.isEmpty {
                    return primaryParts.joined(separator: ", ")
                }
                let fallbackCandidates: [String?] = [
                    placemark.inlandWater,
                    placemark.ocean,
                    placemark.name,
                ]
                return fallbackCandidates
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty })
            }
        } catch {
            return nil
        }
        return nil
    }
}
