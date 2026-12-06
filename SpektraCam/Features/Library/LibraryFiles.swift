import CoreGraphics
import CoreImage
import CoreTransferable
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Own the transfer file until the app has copied it into its library.
nonisolated final class LibraryImportFile: Transferable, Sendable {
    let url: URL
    private let temporaryDirectory: URL
    convenience init(received: ReceivedTransferredFile) throws {
        try self.init(copying: received.file)
    }
    init(copying file: URL) throws {
        temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(
            at: temporaryDirectory, withIntermediateDirectories: true)
        url = temporaryDirectory.appendingPathComponent(file.lastPathComponent)
        do { try FileManager.default.copyItem(at: file, to: url) } catch {
            try? FileManager.default.removeItem(at: temporaryDirectory)
            throw error
        }
    }
    deinit { try? FileManager.default.removeItem(at: temporaryDirectory) }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .rawImage) { try LibraryImportFile(received: $0) }
        FileRepresentation(importedContentType: .image) { try LibraryImportFile(received: $0) }
    }
}

actor LibraryFiles {
    // One neutral source, shared by viewer/editor. Original bytes use Data's copy-on-write
    // storage; edited JPEG previews are never used as a processing source.
    private var preparedPhoto: (id: UUID, maximum: Int, photo: ImportedPhoto)?
    enum Failure: LocalizedError {
        case image, missing
        var errorDescription: String? {
            switch self {
            case .image:
                String(
                    localized: "library.error.unsupported_format",
                    defaultValue: "This image format is not supported.")
            case .missing:
                String(
                    localized: "library.error.original_missing",
                    defaultValue: "The original photo is not available.")
            }
        }
    }
    nonisolated let root: URL
    nonisolated let cache: URL
    init(root: URL, cache: URL, validIDs: Set<UUID>) throws {
        self.root = root
        self.cache = cache
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Originals"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        // A delete stages files before the database commit. Restore an interrupted delete.
        let manager = FileManager.default
        let originals = root.appendingPathComponent("Originals")
        let trash = root.appendingPathComponent("Trash")
        if manager.fileExists(atPath: trash.path) {
            for folder in try manager.contentsOfDirectory(
                at: trash, includingPropertiesForKeys: nil)
            {
                let target = originals.appendingPathComponent(folder.lastPathComponent)
                if let id = UUID(uuidString: folder.lastPathComponent), validIDs.contains(id),
                    !manager.fileExists(atPath: target.path)
                {
                    try manager.moveItem(at: folder, to: target)
                } else {
                    try manager.removeItem(at: folder)
                }
            }
        }
        // Imports become visible only after an index commit. Remove incomplete app copies.
        for folder in try manager.contentsOfDirectory(
            at: originals, includingPropertiesForKeys: nil)
        {
            if folder.lastPathComponent.hasPrefix(".incoming-")
                || UUID(uuidString: folder.lastPathComponent).map({ !validIDs.contains($0) })
                    == true
            {
                try manager.removeItem(at: folder)
            }
        }
        // Remove orphaned per-photo cache directories without touching ephemeral formula previews.
        if let cacheEntries = try? manager.contentsOfDirectory(
            at: cache, includingPropertiesForKeys: nil)
        {
            for folder in cacheEntries
            where UUID(uuidString: folder.lastPathComponent).map({ !validIDs.contains($0) }) == true
            {
                try? manager.removeItem(at: folder)
            }
        }
        Self.pruneFormulaPreviews(in: cache.appendingPathComponent("FormulaPreviews"))
    }
    private static func pruneFormulaPreviews(in directory: URL, keepLimit: Int = 64) {
        let manager = FileManager.default
        guard
            let entries = try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]),
            entries.count > keepLimit
        else { return }
        let sorted = entries.sorted {
            let d0 =
                (try? $0.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate) ?? .distantPast
            let d1 =
                (try? $1.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate) ?? .distantPast
            return d0 > d1
        }
        for stale in sorted.dropFirst(keepLimit) {
            try? manager.removeItem(at: stale)
        }
    }
    func pendingCaptures() throws -> [URL] { try CameraInbox(root: root).pending() }
    func unreadableCaptures() throws -> [URL] { try CameraInbox(root: root).unreadable() }
    func quarantineCapture(_ url: URL) throws -> URL { try CameraInbox(root: root).quarantine(url) }
    func removeCapture(_ url: URL) throws { try CameraInbox(root: root).remove(url) }
    nonisolated func sourceURL(_ photo: LibraryPhoto) -> URL {
        root.appendingPathComponent("Originals").appendingPathComponent(photo.id.uuidString)
            .appendingPathComponent("original." + photo.fileExtension)
    }
    nonisolated private func cacheURL(
        _ photo: LibraryPhoto, thumbnail: Bool, maximum: Int = PreviewQuality.libraryMaximum
    ) -> URL {
        // Render changes must rebuild saved previews even when the edit recipe is unchanged.
        let revision = photo.usesSurfaceRenderCache
            ? RenderCacheRevision.filmSurface
            : RenderCacheRevision.standard
        let suffix = revision + photo.renderKey + (thumbnail ? "-thumb.jpg" : "-preview-\(maximum).jpg")
        if photo.isEphemeralPreview {
            return cache.appendingPathComponent("FormulaPreviews")
                .appendingPathComponent(photo.id.uuidString + "-" + suffix)
        }
        return cache.appendingPathComponent(photo.id.uuidString).appendingPathComponent(suffix)
    }
    func importPhoto(from url: URL, now: Date = Date()) throws -> LibraryPhoto {
        try Task.checkCancellation()
        guard
            let imported = ImportedPhoto.decode(
                try Data(contentsOf: url, options: .mappedIfSafe),
                maximum: ImportedPhoto.thumbnailMaximumPixelSize,
                typeHint: PhotoSource.typeHint(for: url)),
            let type = imported.sourceType
        else { throw Failure.image }
        let metadata = imported.metadata
        let thumbnail = imported.preview
        let uti = UTType(type)
        let ext = uti?.preferredFilenameExtension ?? "image"
        let hash = try Self.digest(url)
        let photo = LibraryPhoto(
            id: UUID(), filename: url.lastPathComponent, fileExtension: ext,
            contentHash: hash, isRAW: uti?.conforms(to: .rawImage) == true,
            importedAt: now, metadata: metadata)
        let folder = sourceURL(photo).deletingLastPathComponent()
        let staging = folder.deletingLastPathComponent().appendingPathComponent(
            ".incoming-" + photo.id.uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(
                at: url, to: staging.appendingPathComponent("original." + ext))
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: staging, to: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        try? Self.writeJPEG(thumbnail, to: cacheURL(photo, thumbnail: true))
        return photo
    }
    nonisolated func cachedImage(
        _ photo: LibraryPhoto, thumbnail: Bool, maximum: Int = PreviewQuality.libraryMaximum
    ) -> CGImage? {
        guard !Task.isCancelled,
            let source = CGImageSourceCreateWithURL(
                cacheURL(photo, thumbnail: thumbnail, maximum: maximum) as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
    func sourceForRendering(_ photo: LibraryPhoto) throws -> (data: Data, description: PhotoSource.Description) {
        try Task.checkCancellation()
        if let preparedPhoto, preparedPhoto.id == photo.id,
            let description = preparedPhoto.photo.sourceDescription
        {
            return (preparedPhoto.photo.data, description)
        }
        let url = sourceURL(photo)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let description = PhotoSource.describe(data, typeHint: PhotoSource.typeHint(for: url))
        else {
            throw Failure.image
        }
        return (data, description)
    }
    func originalImage(
        _ photo: LibraryPhoto, thumbnail: Bool, maximum: Int = PreviewQuality.libraryMaximum
    ) throws -> CGImage {
        let image = try decodedPhoto(
            photo,
            maximum: thumbnail
                ? ImportedPhoto.thumbnailMaximumPixelSize : maximum
        ).preview
        try? Self.writeJPEG(image, to: cacheURL(photo, thumbnail: thumbnail, maximum: maximum))
        return image
    }
    func decodedPhoto(
        _ photo: LibraryPhoto, maximum: Int = PreviewQuality.editorMaximum,
        neutralPreview: CGImage? = nil
    ) throws
        -> ImportedPhoto
    {
        try Task.checkCancellation()
        if let preparedPhoto, preparedPhoto.id == photo.id, preparedPhoto.maximum >= maximum,
            let cached = preparedPhoto.photo.resizedPreview(maximum: maximum)
        { return cached }
        let data = try Data(contentsOf: sourceURL(photo), options: .mappedIfSafe)
        guard
            let result = ImportedPhoto.decode(
                data, maximum: maximum,
                typeHint: PhotoSource.typeHint(for: sourceURL(photo)),
                neutralPreview: photo.hasEdits ? nil : neutralPreview)
        else { throw Failure.image }
        try Task.checkCancellation()
        if maximum >= 720 { preparedPhoto = (photo.id, maximum, result) }
        return result
    }
    func discardPreparedPhoto() { preparedPhoto = nil }
    func lensName(_ photo: LibraryPhoto) -> String? {
        guard
            let source = CGImageSourceCreateWithURL(
                sourceURL(photo) as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return nil }
        return exif[kCGImagePropertyExifLensModel] as? String
    }
    func rawNeedsDimensionRepair(_ photo: LibraryPhoto) -> Bool {
        if max(photo.metadata.width, photo.metadata.height) <= 1080 { return true }
        guard
            let source = CGImageSourceCreateWithURL(
                sourceURL(photo) as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        let rawOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let expected = PhotoSource.uprightSize(width: width, height: height, orientation: orientation)
        guard expected.width > 0, expected.height > 0 else { return false }
        return (photo.metadata.width > photo.metadata.height) != (expected.width > expected.height)
    }
    func nativeRAWSize(_ photo: LibraryPhoto) -> CGSize? {
        guard let raw = CIRAWFilter(imageURL: sourceURL(photo)) else { return nil }
        return PhotoSource.uprightSize(
            width: Int(raw.nativeSize.width), height: Int(raw.nativeSize.height),
            orientation: raw.orientation)
    }
    /// A grid rebuild must never replace the independent 1080 px photo preview.
    @discardableResult func storeThumbnail(_ image: CGImage, photo: LibraryPhoto) throws -> CGImage
    {
        let scale = min(
            1,
            Double(ImportedPhoto.thumbnailMaximumPixelSize) / Double(max(image.width, image.height))
        )
        let small: CGImage
        if scale == 1 {
            small = image
        } else {
            let width = max(1, Int(Double(image.width) * scale))
            let height = max(1, Int(Double(image.height) * scale))
            guard
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw Failure.image }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let result = context.makeImage() else { throw Failure.image }
            small = result
        }
        let target = cacheURL(photo, thumbnail: true)
        try Self.writeJPEG(small, to: target)
        if photo.isEphemeralPreview {
            Self.pruneFormulaPreviews(in: target.deletingLastPathComponent())
        } else if let entries = try? FileManager.default.contentsOfDirectory(
            at: target.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        {
            for url in entries
            where url.lastPathComponent.hasSuffix("-thumb.jpg")
                && url.lastPathComponent != target.lastPathComponent
            {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return small
    }
    func storePreview(
        _ image: CGImage, photo: LibraryPhoto, maximum: Int = PreviewQuality.libraryMaximum
    ) throws {
        try Self.writeJPEG(image, to: cacheURL(photo, thumbnail: false, maximum: maximum))
        guard
            let source = CGImageSourceCreateWithURL(
                cacheURL(photo, thumbnail: false, maximum: maximum) as CFURL, nil),
            let small = Self.thumbnail(source, maximum: ImportedPhoto.thumbnailMaximumPixelSize)
        else { throw Failure.image }
        try Self.writeJPEG(small, to: cacheURL(photo, thumbnail: true))
        // Retain one cached recipe per photo. The original can rebuild older frames.
        let keep = Set([
            cacheURL(photo, thumbnail: true).lastPathComponent,
            cacheURL(photo, thumbnail: false, maximum: maximum).lastPathComponent,
        ])
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: cache.appendingPathComponent(photo.id.uuidString), includingPropertiesForKeys: nil)
        {
            for url in entries where !keep.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    func removeFiles(_ photo: LibraryPhoto) throws {
        if preparedPhoto?.id == photo.id { preparedPhoto = nil }
        let folder = sourceURL(photo).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        try? FileManager.default.removeItem(at: cache.appendingPathComponent(photo.id.uuidString))
    }
    func stageRemoval(_ photo: LibraryPhoto) throws -> URL {
        if preparedPhoto?.id == photo.id { preparedPhoto = nil }
        let trash = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let target = trash.appendingPathComponent(photo.id.uuidString)
        let source = sourceURL(photo).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: source.path) {
            try FileManager.default.moveItem(at: source, to: target)
        }
        return target
    }
    func restore(_ staged: URL, photo: LibraryPhoto) throws {
        if FileManager.default.fileExists(atPath: staged.path) {
            try FileManager.default.moveItem(
                at: staged, to: sourceURL(photo).deletingLastPathComponent())
        }
    }
    func finishRemoval(_ staged: URL, photo: LibraryPhoto) {
        try? FileManager.default.removeItem(at: staged)
        try? FileManager.default.removeItem(at: cache.appendingPathComponent(photo.id.uuidString))
    }
    private static func thumbnail(_ source: CGImageSource, maximum: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maximum,
            ] as CFDictionary)
    }
    private static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private static func writeJPEG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = NSMutableData()
        guard
            let out = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.image }
        CGImageDestinationAddImage(
            out, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw Failure.image }
        try (data as Data).write(to: url, options: .atomic)
    }
}

/// Captures stay in Application Support until their library index commit succeeds.
nonisolated struct CameraInbox: Sendable {
    private static let supportedExtensions: Set<String> = ["dng", "heic", "jpg", "jpeg"]
    private static let sequenceLock = NSLock()
    private static let nextNumberKey = "camera.nextImageNumber"
    let directory: URL
    var unreadableDirectory: URL { directory.appendingPathComponent("Unreadable", isDirectory: true) }
    init(root: URL) { directory = root.appendingPathComponent("CameraInbox", isDirectory: true) }
    /// Canonical file URL that stays identical before and after file removal on physical iOS
    /// (`/private/var/mobile/...` vs `/var/mobile/...`) and macOS (`/private/tmp/...` vs `/tmp/...`).
    nonisolated static func canonicalURL(_ url: URL) -> URL {
        var path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix("/private/var/") {
            path.removeFirst("/private".count)
        } else if path.hasPrefix("/private/tmp/") {
            path.removeFirst("/private".count)
        }
        return URL(fileURLWithPath: path)
    }
    func store(_ data: Data, fileExtension: String = "dng") throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = Self.supportedExtensions.contains(fileExtension.lowercased())
            ? fileExtension.lowercased() : "dng"
        let url = nextAvailableURL(fileExtension: ext)
        try data.write(to: url, options: .atomic)
        return url
    }
    private func nextAvailableURL(fileExtension ext: String) -> URL {
        Self.sequenceLock.lock()
        defer { Self.sequenceLock.unlock() }
        var number = max(1, UserDefaults.standard.integer(forKey: Self.nextNumberKey))
        var candidate: URL
        repeat {
            let name = String(format: "IMG_%04d", number)
            candidate = directory.appendingPathComponent(name).appendingPathExtension(ext)
            number += 1
        } while FileManager.default.fileExists(atPath: candidate.path)
        UserDefaults.standard.set(number > 9999 ? 1 : number, forKey: Self.nextNumberKey)
        return candidate
    }
    func pending() throws -> [URL] {
        try listSupported(in: directory)
    }
    func unreadable() throws -> [URL] {
        try listSupported(in: unreadableDirectory)
    }
    private func listSupported(in folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )
        .filter { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return !isDir && Self.supportedExtensions.contains(url.pathExtension.lowercased())
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func quarantine(_ url: URL) throws -> URL {
        guard Self.canonicalURL(url.deletingLastPathComponent()) == Self.canonicalURL(directory),
            FileManager.default.fileExists(atPath: url.path)
        else { throw LibraryFiles.Failure.missing }
        try FileManager.default.createDirectory(at: unreadableDirectory, withIntermediateDirectories: true)
        var target = unreadableDirectory.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            target = unreadableDirectory.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(8))")
                .appendingPathExtension(ext)
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
    func remove(_ url: URL) throws {
        let parent = Self.canonicalURL(url.deletingLastPathComponent())
        guard parent == Self.canonicalURL(directory) || parent == Self.canonicalURL(unreadableDirectory)
        else {
            throw LibraryFiles.Failure.missing
        }
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
