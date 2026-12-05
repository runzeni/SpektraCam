import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exports the stored original bytes without decoding, developing, or re-encoding them.
actor OriginalFileExporter {
    private let source: URL?
    private let data: Data?
    private let filename: String?
    private let type: String?
    private let width: Int, height: Int
    private var folder: URL?

    init(data: Data, filename: String?, type: String?, width: Int, height: Int) {
        source = nil
        self.data = data
        self.filename = filename
        self.type = type
        self.width = width
        self.height = height
    }
    init(source: URL, filename: String?) {
        self.source = source
        data = nil
        self.filename = filename ?? source.lastPathComponent
        type = PhotoSource.typeHint(for: source)
        width = 0
        height = 0
    }
    func export() throws -> (URL, Int, Int) {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RAW-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let originalName = filename.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Original"
            var name = originalName.isEmpty ? "Original" : originalName
            if URL(fileURLWithPath: name).pathExtension.isEmpty {
                name += "." + (type.flatMap { UTType($0)?.preferredFilenameExtension } ?? "dng")
            }
            let output = directory.appendingPathComponent(name)
            if let source {
                try FileManager.default.copyItem(at: source, to: output)
            } else if let data {
                try data.write(to: output, options: .atomic)
            } else { throw PhotoExporter.Failure.render }
            try Task.checkCancellation()
            if let folder { try? FileManager.default.removeItem(at: folder) }
            folder = directory
            if width > 0 && height > 0 { return (output, width, height) }
            let info = (try? Data(contentsOf: output, options: .mappedIfSafe)).flatMap {
                PhotoSource.describe($0, typeHint: type)
            }
            return (output, info?.width ?? 0, info?.height ?? 0)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
    func discard() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }
}

typealias OriginalRAWExporter = OriginalFileExporter

/// Full-resolution SDR geometry export. Film processing must supply its own renderer.
nonisolated enum PhotoExporter {
    static let formatStorageKey = "export.format"
    static let sizeStorageKey = "export.size"
    static let qualityStorageKey = "export.quality"
    static let namingStorageKey = "export.naming"
    static let hideLocationStorageKey = "export.hideLocation"

    /// Unified global size tiers used across Single Export, Batch Export, Settings, and EZ Auto-Save.
    enum SizeTier: String, CaseIterable, Identifiable, Sendable {
        case full, large, medium, small
        var id: Self { self }

        var shortTitle: String {
            switch self {
            case .full: String(localized: "export.tier.full", defaultValue: "Full")
            case .large: "L"
            case .medium: "M"
            case .small: "S"
            }
        }

        var settingsTitle: String {
            switch self {
            case .full: String(localized: "export.tier.full_detail", defaultValue: "Full (Original)")
            case .large: "L (3840 px)"
            case .medium: "M (2560 px)"
            case .small: "S (1080 px)"
            }
        }

        var exportSize: Size {
            switch self {
            case .full: .original
            case .large: .longEdge(3840)
            case .medium: .longEdge(2560)
            case .small: .longEdge(1080)
            }
        }

        /// Economic 4:2:0 JPEG quantization keeping EZ L within 3–5 MB even on grainy 12 MP frames.
        var ezJPEGQuality: Double {
            switch self {
            case .full: 0.88
            case .large: 0.86
            case .medium: 0.84
            case .small: 0.82
            }
        }
    }

    enum QualityPreset: Double, CaseIterable, Identifiable, Sendable {
        case maximum = 0.94
        case high = 0.88
        case standard = 0.80
        var id: Self { self }

        var title: String {
            switch self {
            case .maximum: String(localized: "export.maximum", defaultValue: "Maximum")
            case .high: String(localized: "export.high", defaultValue: "High")
            case .standard: String(localized: "export.standard", defaultValue: "Standard")
            }
        }

        static func nearest(to raw: Double) -> Self {
            if raw >= 0.91 { return .maximum }
            if raw >= 0.84 { return .high }
            return .standard
        }
    }
    enum ExportNamingMode: String, CaseIterable, Identifiable, Sendable {
        case spektraCam, original
        var id: Self { self }
        var title: String {
            switch self {
            case .spektraCam:
                String(localized: "export.naming.spektracam", defaultValue: "SpektraCam (SC_Date)")
            case .original:
                String(localized: "export.naming.original", defaultValue: "Original filename")
            }
        }
    }
    private static let sequenceLock = NSLock()
    private static let nextSequenceKey = "export.nextSequenceNumber"
    static func defaultFormat() -> Format {
        UserDefaults.standard.string(forKey: formatStorageKey).flatMap(Format.init(rawValue:)) ?? .jpeg
    }
    static func defaultQuality() -> Double {
        guard let stored = UserDefaults.standard.object(forKey: qualityStorageKey) as? Double else {
            return QualityPreset.high.rawValue
        }
        return min(max(stored, 0.5), 0.94)
    }
    static func defaultNamingMode() -> ExportNamingMode {
        UserDefaults.standard.string(forKey: namingStorageKey).flatMap(ExportNamingMode.init(rawValue:))
            ?? .spektraCam
    }
    static func defaultHideLocation() -> Bool {
        UserDefaults.standard.bool(forKey: hideLocationStorageKey)
    }
    static func spektraCamFilename(
        captureDate: Date? = nil, sourceData: Data? = nil, typeHint: String? = nil
    ) -> String {
        let resolvedDate = captureDate ?? exifCaptureDate(from: sourceData, typeHint: typeHint) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: resolvedDate)
        let sequence = nextSequenceNumber()
        return String(format: "SC_%@_%03d", stamp, sequence)
    }
    private static func nextSequenceNumber() -> Int {
        sequenceLock.lock()
        defer { sequenceLock.unlock() }
        let current = UserDefaults.standard.integer(forKey: nextSequenceKey)
        let assigned = current > 0 ? current : 1
        let next = assigned >= 999 ? 1 : assigned + 1
        UserDefaults.standard.set(next, forKey: nextSequenceKey)
        return assigned
    }
    private static func exifCaptureDate(from data: Data?, typeHint: String?) -> Date? {
        guard let data else { return nil }
        let options = typeHint.map { [kCGImageSourceTypeIdentifierHint: $0] } as CFDictionary?
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return nil }
        let raw = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
        guard let raw else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return parser.date(from: raw)
    }
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case jpeg = "JPEG", png = "PNG"
        var id: Self { self }
        var type: UTType { self == .jpeg ? .jpeg : .png }
        var suffix: String { self == .jpeg ? "jpg" : "png" }
    }
    enum Failure: LocalizedError {
        case decode, render, encode
        var errorDescription: String? {
            switch self {
            case .decode:
                String(
                    localized: "export.error.decode",
                    defaultValue: "The original photo could not be decoded.")
            case .render:
                String(
                    localized: "export.error.render",
                    defaultValue: "The full-resolution image could not be rendered.")
            case .encode:
                String(
                    localized: "export.error.file",
                    defaultValue: "The export file could not be created.")
            }
        }
    }
    /// Output size, as in professional editors: resolved against the picture's native size
    /// (crop, film edge and paper at one source pixel per output pixel) and never enlarged.
    enum Size: Hashable, Sendable, RawRepresentable {
        /// Every native pixel of what is shown. On paper the picture keeps its own resolution.
        case original
        /// Long edge in pixels.
        case longEdge(Int)
        /// Percentage of the native size.
        case percent(Int)
        /// A paper layout at this many pixels per inch of the sheet.
        case print(ppi: Int)
        static let full = Self.original, large = Self.longEdge(3840), medium = Self.longEdge(2560), small = Self.longEdge(1080)
        static let longEdgePresets = [6000, 4096, 3000, 2048, 1440]
        static let percentPresets = [75, 50, 25]
        static let ppiPresets = [360, 300, 240]

        var tier: SizeTier? {
            switch self {
            case .original: .full
            case .longEdge(3840): .large
            case .longEdge(2560): .medium
            case .longEdge(1080): .small
            default: nil
            }
        }

        /// The longest output edge for a picture whose native long edge is `native`; nil keeps
        /// it native. `paperLongInches` is the sheet's long side for `.print`, if there is one.
        func longEdge(native: Int, paperLongInches: Double? = nil) -> Int? {
            let target: Int?
            switch self {
            case .original: target = nil
            case .longEdge(let pixels): target = pixels
            case .percent(let percent): target = Int((Double(native) * Double(percent) / 100).rounded())
            case .print(let ppi): target = paperLongInches.map { Int(($0 * Double(ppi)).rounded()) }
            }
            guard let target, target > 0, target < native else { return nil }
            return target
        }
        /// A fixed cap that does not depend on the picture (`.longEdge` only).
        var maximum: Int? {
            if case .longEdge(let pixels) = self { return pixels }
            return nil
        }
        var rawValue: String {
            switch self {
            case .original: "original"
            case .longEdge(let pixels): "long:\(pixels)"
            case .percent(let percent): "percent:\(percent)"
            case .print(let ppi): "print:\(ppi)"
            }
        }
        init?(rawValue: String) {
            let parts = rawValue.split(separator: ":")
            let value = parts.count == 2 ? Int(parts[1]) : nil
            switch (parts.first, value) {
            case ("original", _): self = .original
            case ("long", let v?) where (64...65_536).contains(v): self = .longEdge(v)
            case ("percent", let v?) where (1...100).contains(v): self = .percent(v)
            case ("print", let v?) where (72...1200).contains(v): self = .print(ppi: v)
            default: return nil
            }
        }
    }
    static func sourceDimensions(_ data: Data, sourceType: String? = nil) throws -> CGSize {
        guard let info = PhotoSource.describe(data, typeHint: sourceType) else {
            throw Failure.decode
        }
        return CGSize(width: info.width, height: info.height)
    }
    static func decodeSource(_ data: Data, maximum: Int? = nil, sourceType: String? = nil) throws
        -> CGImage
    {
        guard let info = PhotoSource.describe(data, typeHint: sourceType),
            let image = PhotoSource.preview(
                data, description: info,
                maximum: maximum ?? max(info.width, info.height))
        else { throw Failure.decode }
        return image
    }
    static func renderOriginal(
        _ data: Data, crop: CropSelection, geometry: ImageGeometry, maximum: Int? = nil,
        sourceType: String? = nil
    ) throws -> CGImage {
        let upright = try decodeSource(data, maximum: maximum, sourceType: sourceType)
        // Export has an explicit SDR sRGB contract; source bytes remain untouched.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: upright.width, height: upright.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.render }
        context.interpolationQuality = .high
        context.draw(upright, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height))
        guard let bitmap = context.makeImage(),
            let transformed = GeometryRenderer.render(bitmap, geometry: geometry),
            let result = transformed.cropping(
                to: crop.pixelRect(in: CGSize(width: transformed.width, height: transformed.height))
            )
        else { throw Failure.render }
        return result
    }
    static func write(
        _ image: CGImage, format: Format, quality: Double = QualityPreset.high.rawValue,
        directory: URL = FileManager.default.temporaryDirectory,
        sourceData: Data? = nil, sourceType: String? = nil, sourceFilename: String? = nil,
        namingMode: ExportNamingMode? = nil, captureDate: Date? = nil,
        includeGPS: Bool? = nil
    ) throws -> URL {
        let outputImage: CGImage
        if image.bitsPerComponent == 8 && image.colorSpace?.name == CGColorSpace.sRGB {
            outputImage = image
        } else {
            let input = PhotoSource.toSDR(CIImage(cgImage: image))
            guard
                let converted = CIContext(options: [.cacheIntermediates: false]).createCGImage(
                    input, from: input.extent, format: .RGBA8,
                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            else { throw Failure.render }
            outputImage = converted
        }
        let folder = directory.appending(path: "Spektrafilm-Exports", directoryHint: .isDirectory)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let resolvedNaming = namingMode ?? defaultNamingMode()
        let stem: String
        switch resolvedNaming {
        case .spektraCam:
            stem = spektraCamFilename(
                captureDate: captureDate, sourceData: sourceData, typeHint: sourceType)
        case .original:
            let originalStem = sourceFilename.map {
                URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
            }
            stem = originalStem?.isEmpty == false ? originalStem! : "Image"
        }
        let url = folder.appendingPathComponent(stem + "." + format.suffix)
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw Failure.encode }
        var options: [CFString: Any] =
            format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.5), 0.95)] : [:]
        let shouldIncludeGPS = includeGPS ?? !defaultHideLocation()
        if let sourceData {
            options.merge(
                PhotoSource.exportProperties(
                    sourceData, typeHint: sourceType, includeGPS: shouldIncludeGPS)
            ) {
                _, new in new
            }
        }
        options[kCGImagePropertyOrientation] = 1
        options[kCGImagePropertyPixelWidth] = outputImage.width
        options[kCGImagePropertyPixelHeight] = outputImage.height
        CGImageDestinationAddImage(destination, outputImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw Failure.encode
        }
        return url
    }

    /// Update only the GPS dictionary of an already-encoded export file without re-running the
    /// render pipeline or re-compressing pixels. Removes the old temp file once the new one lands.
    static func rewritingGPS(
        at url: URL, format: Format, quality: Double = QualityPreset.high.rawValue,
        sourceData: Data? = nil, sourceType: String? = nil, includeGPS: Bool
    ) throws -> URL {
        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Failure.encode
        }
        let folder = url.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        var copied = false
        if let destination = CGImageDestinationCreateWithURL(
            target as CFURL, format.type.identifier as CFString, 1, nil)
        {
            var metadata: [CFString: Any] = [
                kCGImageDestinationMergeMetadata: true,
            ]
            if includeGPS {
                if let sourceData,
                    let gps = PhotoSource.exportProperties(
                        sourceData, typeHint: sourceType, includeGPS: true)[
                        kCGImagePropertyGPSDictionary]
                {
                    metadata[kCGImagePropertyGPSDictionary] = gps
                }
            } else {
                metadata[kCGImagePropertyGPSDictionary] = kCFNull
            }
            var copyError: Unmanaged<CFError>?
            copied = CGImageDestinationCopyImageSource(
                destination, imageSource, metadata as CFDictionary, &copyError)
            copyError?.release()
        }
        if copied {
            try? FileManager.default.removeItem(at: url)
            return target
        }
        try? FileManager.default.removeItem(at: target)
        // Fallback when the container (e.g. certain PNG streams) does not accept in-place metadata copy.
        guard let decoded = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
            let destination = CGImageDestinationCreateWithURL(
                target as CFURL, format.type.identifier as CFString, 1, nil)
        else {
            try? FileManager.default.removeItem(at: folder)
            throw Failure.encode
        }
        var options: [CFString: Any] =
            format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.5), 0.95)] : [:]
        if let sourceData {
            options.merge(
                PhotoSource.exportProperties(
                    sourceData, typeHint: sourceType, includeGPS: includeGPS)
            ) { _, new in new }
        }
        options[kCGImagePropertyOrientation] = 1
        options[kCGImagePropertyPixelWidth] = decoded.width
        options[kCGImagePropertyPixelHeight] = decoded.height
        CGImageDestinationAddImage(destination, decoded, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: folder)
            throw Failure.encode
        }
        try? FileManager.default.removeItem(at: url)
        return target
    }
}

/// Export an untouched library item without applying the editor's default film look.
actor OriginalPhotoExporter {
    private let source: URL
    private let sourceFilename: String?
    private var size: PhotoExporter.Size?
    private var image: CGImage?
    private var output: URL?
    init(source: URL, sourceFilename: String? = nil) {
        self.source = source
        self.sourceFilename = sourceFilename
    }
    func dimensions() throws -> CGSize {
        try PhotoExporter.sourceDimensions(
            Data(contentsOf: source), sourceType: PhotoSource.typeHint(for: source))
    }
    func export(
        size: PhotoExporter.Size, format: PhotoExporter.Format, quality: Double,
        includeGPS: Bool? = nil
    ) throws -> (
        URL, Int, Int
    ) {
        try Task.checkCancellation()
        if self.size != size || image == nil {
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            let dimensions = try PhotoExporter.sourceDimensions(
                data, sourceType: PhotoSource.typeHint(for: source))
            let maximum = size.longEdge(native: Int(max(dimensions.width, dimensions.height)))
            let scale = min(1, Double(maximum ?? Int.max) / max(dimensions.width, dimensions.height))
            try PhotoSource.checkDevelopmentMemory(
                width: max(1, Int(ceil(dimensions.width * scale))),
                height: max(1, Int(ceil(dimensions.height * scale))))
            image = try PhotoExporter.renderOriginal(
                data, crop: CropSelection(), geometry: ImageGeometry(), maximum: maximum,
                sourceType: PhotoSource.typeHint(for: source))
            self.size = size
        }
        try Task.checkCancellation()
        guard let image else { throw PhotoExporter.Failure.render }
        let url = try PhotoExporter.write(
            image, format: format, quality: quality,
            sourceData: Data(contentsOf: source, options: .mappedIfSafe),
            sourceType: PhotoSource.typeHint(for: source), sourceFilename: sourceFilename,
            includeGPS: includeGPS)
        self.image = nil
        if let output { try? FileManager.default.removeItem(at: output) }
        output = url
        return (url, image.width, image.height)
    }
    func discard() {
        image = nil
        size = nil
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
    }
}
