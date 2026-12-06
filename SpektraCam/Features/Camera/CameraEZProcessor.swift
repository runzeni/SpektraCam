import CoreGraphics
import Foundation

nonisolated enum CameraEZSettings {
    static let enabledKey = "camera.ezEnabled"
    static let formulaIDKey = "camera.ezFormulaID"
    static let applyFrameKey = "camera.ezApplyFrame"
    static let applyDarkroomKey = "camera.ezApplyDarkroom"
    static let applyDarkroomMigratedKey = "camera.ezApplyDarkroom.defaultOnV2"
    static let storageKey = "camera.ezStorage"
    static let sizeTierKey = "camera.ezSizeTier"

    private static let registeredLock = NSLock()
    nonisolated(unsafe) private static var registeredInstances: Set<ObjectIdentifier> = []

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        let shouldRegister = registeredLock.withLock {
            registeredInstances.insert(ObjectIdentifier(defaults)).inserted
        }
        if shouldRegister {
            defaults.register(defaults: [
                applyFrameKey: true,
                applyDarkroomKey: true,
            ])
        }
        if !defaults.bool(forKey: applyDarkroomMigratedKey) {
            defaults.set(true, forKey: applyDarkroomMigratedKey)
            defaults.removeObject(forKey: applyDarkroomKey)
        }
    }

    enum Storage: String, CaseIterable, Identifiable, Sendable {
        case photosOnly = "photos_only"
        case appOnly = "app_only"
        case both = "keep"
        var id: Self { self }
        var title: String {
            switch self {
            case .photosOnly:
                String(localized: "camera.ez.storage.photos_only", defaultValue: "Only save to Photos")
            case .appOnly:
                String(localized: "camera.ez.storage.app_only", defaultValue: "Save to App")
            case .both:
                String(localized: "camera.ez.storage.both", defaultValue: "Both")
            }
        }
        init?(storedValue: String) {
            if storedValue == "both" {
                self = .both
            } else {
                self.init(rawValue: storedValue)
            }
        }
    }

    static var defaultApplyFrame: Bool {
        registerDefaults()
        return UserDefaults.standard.object(forKey: applyFrameKey) as? Bool ?? true
    }
    static var defaultApplyDarkroom: Bool {
        registerDefaults()
        return UserDefaults.standard.object(forKey: applyDarkroomKey) as? Bool ?? true
    }
    static var defaultStorage: Storage {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Storage.init(storedValue:)) ?? .both
    }
    static var defaultSizeTier: PhotoExporter.SizeTier {
        if let stored = UserDefaults.standard.string(forKey: sizeTierKey),
           let tier = PhotoExporter.SizeTier(rawValue: stored) {
            return tier
        }
        UserDefaults.standard.removeObject(forKey: "camera.ezQuality")
        return .large
    }

    /// Recipe tailored for Camera EZ instant development: forces As-Shot exposure calibration
    /// and selectively applies portable Frame and Darkroom parts according to EZ toggles.
    static func ezRecipe(
        from formula: Formula, applyFrame: Bool = true, applyDarkroom: Bool,
        rawTarget: Bool = true, imageSize: CGSize? = nil
    ) -> EditRecipe {
        var allowed: Set<EditRecipe.Part> = [.look, .exposure]
        if applyFrame { allowed.insert(.frame) }
        if applyDarkroom { allowed.insert(.darkroom) }
        var recipe = formula.applied(to: EditRecipe(), parts: allowed, rawTarget: rawTarget)
        recipe.flags["camera.auto_exposure"] = false
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            recipe.constrainFilmEdgeCrop(imageSize: imageSize)
        }
        if recipe.appliedFormula != nil {
            let digest = recipe.formulaStateDigest
            recipe.appliedFormula?.baseDigest = digest
        }
        return recipe
    }

    /// Physical viewfinder brightline aspect ratio when EZ Mode specifies a film gate,
    /// portable Frame aspect ratio, or full-bleed fixed Clean Print paper ratio.
    static func brightlineAspect(
        for formula: Formula?, applyFrame: Bool = true, applyDarkroom: Bool
    ) -> Double? {
        guard let formula else { return nil }
        if applyDarkroom, formula.parts.contains(.darkroom),
            let edge = formula.recipe.filmEdgeLayout
        {
            switch edge.format {
            case .film35:
                switch edge.frame35 {
                case .full: return 36.0 / 24.0
                case .half: return 18.0 / 24.0
                case .panorama: return 36.0 / 13.0
                }
            case .roll120:
                switch edge.rollFrame {
                case .six45: return 56.0 / 41.5
                case .six6: return 1.0
                case .six7: return 70.0 / 56.0
                case .six9: return 84.0 / 56.0
                }
            }
        }
        if applyFrame, formula.parts.contains(.frame),
            formula.recipe.crop.hasPortableFrame,
            let ratio = formula.recipe.crop.aspect.ratio(imageAspect: 4.0 / 3.0)
        {
            let longOverShort = Double(max(ratio, 1.0 / ratio))
            return abs(longOverShort - 4.0 / 3.0) < 1e-3 ? nil : longOverShort
        }
        if applyDarkroom, formula.parts.contains(.darkroom),
            let layout = formula.recipe.printLayout, layout.fill,
            let s2l = layout.paper.shortToLong
        {
            let longOverShort = 1.0 / s2l
            return abs(longOverShort - 4.0 / 3.0) < 1e-3 ? nil : longOverShort
        }
        return nil
    }
}

/// Captured EZ Mode settings bound to a single shutter release.
nonisolated struct CameraEZSnapshot: Sendable {
    let formula: Formula
    let applyFrame: Bool
    let applyDarkroom: Bool
    let storage: CameraEZSettings.Storage
    let sizeTier: PhotoExporter.SizeTier
}

/// App-scoped coordinator retaining pending EZ capture snapshots and serial background exports
/// even when `CameraView` / `CameraModel` dismisses before ISP processing completes.
@MainActor final class CameraEZCoordinator {
    static let shared = CameraEZCoordinator()
    let processor = CameraEZProcessor()
    private var pendingByURL: [URL: CameraEZSnapshot] = [:]

    func register(_ snapshot: CameraEZSnapshot, for inboxURL: URL) {
        pendingByURL[CameraInbox.canonicalURL(inboxURL)] = snapshot
    }

    func take(for inboxURL: URL) -> CameraEZSnapshot? {
        pendingByURL.removeValue(forKey: CameraInbox.canonicalURL(inboxURL))
    }

    func resetForTesting() {
        pendingByURL.removeAll()
    }
}

/// Serializes instant EZ Mode background develop + Photos exports so consecutive shots stay bounded.
actor CameraEZProcessor {
    private var tail: Task<Void, Never>?

    func enqueue(
        photo: LibraryPhoto,
        formula: Formula,
        applyFrame: Bool = true,
        applyDarkroom: Bool,
        storage: CameraEZSettings.Storage,
        sizeTier: PhotoExporter.SizeTier,
        library: PhotoLibrary,
        skipSystemPhotos: Bool = false,
        onComplete: (@MainActor @Sendable () -> Void)? = nil
    ) {
        let previous = tail
        let job = Task {
            await previous?.value
            await process(
                photo: photo, formula: formula, applyFrame: applyFrame,
                applyDarkroom: applyDarkroom, storage: storage, sizeTier: sizeTier,
                library: library, skipSystemPhotos: skipSystemPhotos)
            if let onComplete {
                await MainActor.run { onComplete() }
            }
        }
        tail = job
    }

    private func process(
        photo: LibraryPhoto,
        formula: Formula,
        applyFrame: Bool,
        applyDarkroom: Bool,
        storage: CameraEZSettings.Storage,
        sizeTier: PhotoExporter.SizeTier,
        library: PhotoLibrary,
        skipSystemPhotos: Bool
    ) async {
        let size = CGSize(width: photo.metadata.width, height: photo.metadata.height)
        let recipe = CameraEZSettings.ezRecipe(
            from: formula, applyFrame: applyFrame, applyDarkroom: applyDarkroom,
            rawTarget: photo.isRAW, imageSize: size)
        if storage == .appOnly {
            try? await library.finishEditing(photo.id, recipe: recipe)
            return
        }
        if storage == .both {
            // Persist the EZ recipe immediately so opening SC Library never shows an unedited DNG
            // while the background JPEG export to Apple Photos finishes.
            try? await library.finishEditing(photo.id, recipe: recipe)
        }
        let (directory, luts, resources, sourceURL) = await MainActor.run {
            (
                library.images.resources.directory,
                library.luts.directory,
                library.images.resources,
                library.files.sourceURL(photo),
            )
        }
        let exporter = BatchPhotoExporter(directory: directory, luts: luts, resources: resources)
        let item = BatchExportItem(
            id: photo.id, name: photo.filename, source: sourceURL, recipe: recipe,
            width: photo.metadata.width, height: photo.metadata.height,
            date: photo.date, metadata: photo.metadata)
        do {
            let exportedURL = try await exporter.export(
                item, size: sizeTier.exportSize, format: .jpeg, quality: sizeTier.ezJPEGQuality,
                includeGPS: true)
            defer { try? FileManager.default.removeItem(at: exportedURL) }
            let skipsPhotos = skipSystemPhotos
                || ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-test-") }
            if !skipsPhotos {
                try await PhotoLibraryWriter.save(exportedURL)
            }
            if storage == .photosOnly {
                try? await library.purge([photo.id])
            }
        } catch {
            // If saving to Apple Photos fails (e.g. denied permission), preserve the shot in App Library.
            try? await library.finishEditing(photo.id, recipe: recipe)
        }
    }
}
