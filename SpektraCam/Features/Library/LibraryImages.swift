import CoreGraphics
import Foundation

/// Keep disk reads and image work off the UI actor. Rebuild missing edited caches in order.
actor LibraryImages {
    let files: LibraryFiles
    private let directory: URL
    /// Grid thumbnails and viewer previews are cached apart. A 2160 px preview is thirty times a
    /// thumbnail; in one cache, paging through three photos evicted the whole grid.
    private let thumbnails = NSCache<NSString, CGImage>()
    private let previews = NSCache<NSString, CGImage>()
    private let requests = ImageRequestPool<CGImage>()
    private var tail: (id: UUID, task: Task<CGImage, Error>)?
    nonisolated let resources: FilmRenderResources
    private let exportOwner = UUID()
    private let lowMemoryDevice: Bool
    private let decodeLimiter: DecodeLimiter

    init(files: LibraryFiles, directory: URL) {
        self.files = files
        self.directory = directory
        resources = FilmRenderResources(directory: directory)
        let physicalMemory = ProcessInfo.processInfo.physicalMemory
        lowMemoryDevice = physicalMemory < 5_800_000_000
        decodeLimiter = DecodeLimiter(limit: physicalMemory < 5_000_000_000 ? 4 : 8)
        if physicalMemory < 3_800_000_000 {
            // 2–3 GB devices (e.g. older base iPads): bound caches tightly to avoid jetsam.
            thumbnails.totalCostLimit = 16 * 1024 * 1024
            previews.countLimit = 2
            previews.totalCostLimit = 32 * 1024 * 1024
        } else if lowMemoryDevice {
            // 4 GB devices (e.g. iPhone 11–13 / iPad mini 5 / Air 4).
            thumbnails.totalCostLimit = 28 * 1024 * 1024
            previews.countLimit = 2
            previews.totalCostLimit = 48 * 1024 * 1024
        } else {
            thumbnails.totalCostLimit = 48 * 1024 * 1024  // About 120 thumbnails at 384 px.
            previews.countLimit = 3  // The photo on screen and a neighbour on each side.
            previews.totalCostLimit = 96 * 1024 * 1024
        }
    }
    func image(_ photo: LibraryPhoto, thumbnail: Bool) async throws -> CGImage {
        let maximum =
            thumbnail ? ImportedPhoto.thumbnailMaximumPixelSize : PreviewQuality.libraryMaximum
        if photo.isEphemeralPreview {
            return try await load(photo, thumbnail: thumbnail, maximum: maximum)
        }
        let requestKey = "\(photo.id)-\(photo.renderKey)-\(thumbnail)-\(maximum)"
        return try await requests.value(for: requestKey) {
            try await self.load(photo, thumbnail: thumbnail, maximum: maximum)
        }
    }
    /// Load a thumbnail or preview without waiting on a paused editor request pool.
    func unpausedImage(_ photo: LibraryPhoto, thumbnail: Bool) async throws -> CGImage {
        let maximum =
            thumbnail ? ImportedPhoto.thumbnailMaximumPixelSize : PreviewQuality.libraryMaximum
        return try await load(photo, thumbnail: thumbnail, maximum: maximum)
    }
    /// Camera's library button must paint on a cache hit or cold miss even when an editor
    /// underneath has paused the shared library request pool.
    func cameraThumbnail(_ photo: LibraryPhoto) async throws -> CGImage {
        if let hit = cachedThumbnail(photo) { return hit }
        return try await load(
            photo, thumbnail: true, maximum: ImportedPhoto.thumbnailMaximumPixelSize)
    }
    /// A viewer can show an existing grid image while its precise preview develops.
    /// This path never starts a RAW decode or rebuilds a missing thumbnail.
    func cachedThumbnail(_ photo: LibraryPhoto) -> CGImage? {
        let scope = photo.isEphemeralPreview ? "formula-" : ""
        let key =
            "\(scope)\(photo.id)-\(photo.renderKey)-true-\(ImportedPhoto.thumbnailMaximumPixelSize)"
            as NSString
        if let image = thumbnails.object(forKey: key) { return image }
        if let image = files.cachedImage(photo, thumbnail: true) {
            thumbnails.setObject(image, forKey: key, cost: image.width * image.height * 4)
            return image
        }
        return nil
    }
    private func load(_ photo: LibraryPhoto, thumbnail: Bool, maximum: Int) async throws -> CGImage
    {
        let scope = photo.isEphemeralPreview ? "formula-" : ""
        let key = "\(scope)\(photo.id)-\(photo.renderKey)-\(thumbnail)-\(maximum)" as NSString
        let memory = thumbnail ? thumbnails : previews
        if let image = memory.object(forKey: key) { return image }
        try await decodeLimiter.acquire()
        let diskImage: CGImage?
        do {
            let files = self.files
            let diskDecode = Task.detached(priority: .userInitiated) {
                files.cachedImage(photo, thumbnail: thumbnail, maximum: maximum)
            }
            diskImage = await withTaskCancellationHandler {
                await diskDecode.value
            } onCancel: {
                diskDecode.cancel()
            }
        }
        if let diskImage {
            await decodeLimiter.release()
            try Task.checkCancellation()
            if let image = memory.object(forKey: key) { return image }
            memory.setObject(diskImage, forKey: key, cost: diskImage.width * diskImage.height * 4)
            return diskImage
        }
        let image: CGImage
        do {
            try Task.checkCancellation()
            if !photo.hasEdits {
                image = try await files.originalImage(photo, thumbnail: thumbnail, maximum: maximum)
                await decodeLimiter.release()
            } else {
                await decodeLimiter.release()
                let previous = tail?.task
                let id = UUID()
                let job = Task {
                    if let previous { _ = await previous.result }
                    try Task.checkCancellation()
                    return try await self.rebuild(photo, thumbnail: thumbnail, maximum: maximum)
                }
                tail = (id, job)
                defer { if tail?.id == id { tail = nil } }
                image = try await withTaskCancellationHandler {
                    try await job.value
                } onCancel: {
                    job.cancel()
                }
            }
        } catch {
            if !photo.hasEdits { await decodeLimiter.release() }
            throw error
        }
        try Task.checkCancellation()
        memory.setObject(image, forKey: key, cost: image.width * image.height * 4)
        return image
    }
    private func rebuild(_ photo: LibraryPhoto, thumbnail: Bool, maximum requestedMaximum: Int)
        async throws -> CGImage
    {
        if let cached = files.cachedImage(
            photo, thumbnail: thumbnail, maximum: requestedMaximum)
        {
            return cached
        }
        if thumbnail, let preview = files.cachedImage(photo, thumbnail: false) {
            return try await files.storeThumbnail(preview, photo: photo)
        }
        guard let data = photo.recipeData else {
            return try await files.originalImage(photo, thumbnail: thumbnail)
        }
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: data)
        guard recipe.upstreamRevision == EditRecipe().upstreamRevision else {
            throw LibraryFiles.Failure.image
        }
        // Keep enough source pixels for a crop, up to the normal editor preview limit.
        let span = min(recipe.crop.normalizedRect.width, recipe.crop.normalizedRect.height)
        let thumbnailLimit = ImportedPhoto.thumbnailMaximumPixelSize
        let previewLimit = thumbnail ? ImportedPhoto.previewMaximumPixelSize : requestedMaximum
        let maximum =
            thumbnail
            ? min(
                previewLimit,
                max(thumbnailLimit, Int(ceil(CGFloat(thumbnailLimit) / max(span, 1e-6)))))
            : previewLimit
        let source = try await files.sourceForRendering(photo)
        let renderer = PhotoRenderer(
            source: PhotoRenderer.placeholderSource, directory: directory,
            data: source.data, temperature: source.description.temperature,
            lutDirectory: files.root.appendingPathComponent("LUTs"), previewMaximum: maximum,
            resources: resources, sourceType: source.description.type,
            description: source.description, cachesIntermediates: false,
            captureDate: photo.date, metadata: photo.metadata)
        let cropped = try await renderer.renderPresentation(recipe, maximum: maximum)
        try Task.checkCancellation()
        if thumbnail { return try await files.storeThumbnail(cropped, photo: photo) }
        try await files.storePreview(cropped, photo: photo, maximum: requestedMaximum)
        return cropped
    }
    func store(_ image: CGImage, photo: LibraryPhoto) async throws {
        try await files.storePreview(image, photo: photo)
        discardMemory()
    }
    /// After an edit, revert or delete: every key carries the photo's render key, so a changed
    /// photo can never hit a stale entry. Only the large previews are worth dropping; the grid
    /// keeps its thumbnails instead of reloading every cell from disk.
    func discardPreviews() {
        previews.removeAllObjects()
    }
    func discardMemory() {
        thumbnails.removeAllObjects()
        previews.removeAllObjects()
    }
    nonisolated static func clearRenderingContextCaches() {
        PhotoColorBridge.clearCaches()
        PhotoSource.clearCaches()
        SourceImageRenderer.clearCaches()
        ToneRenderer.clearCaches()
        ToneRenderer.purgeGradeResources()
        FilmEdgeRenderer.clearCaches()
    }
    func trimForBackground() async {
        tail?.task.cancel()
        tail = nil
        previews.removeAllObjects()
        if lowMemoryDevice { thumbnails.removeAllObjects() }
        Self.clearRenderingContextCaches()
        if !Task.isCancelled {
            await resources.releaseWorkingCachesIfLoaded()
        }
    }
    func beginEditing(owner: UUID) async { await requests.pause(owner: owner) }
    func endEditing(owner: UUID) async { await requests.resume(owner: owner) }
    func workSnapshot() async -> ImageRequestPool<CGImage>.Snapshot { await requests.snapshot }
    func beginExport() async {
        await requests.pause(owner: exportOwner)
        await files.discardPreparedPhoto()
        tail = nil
        discardMemory()
        if !Task.isCancelled {
            await resources.releaseWorkingCachesIfLoaded()
        }
    }
    func endExport() async { await requests.resume(owner: exportOwner) }
}

private actor DecodeLimiter {
    private let limit: Int
    private var active = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []
    private var cancelledIDs: Set<UUID> = []

    init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async throws {
        try Task.checkCancellation()
        if active < limit {
            active += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                enqueue(id, continuation)
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func enqueue(_ id: UUID, _ continuation: CheckedContinuation<Void, Error>) {
        if cancelledIDs.remove(id) != nil {
            continuation.resume(throwing: CancellationError())
        } else {
            waiters.append((id, continuation))
        }
    }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        } else {
            cancelledIDs.insert(id)
        }
    }

    func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
            return
        }
        active = max(0, active - 1)
    }
}
