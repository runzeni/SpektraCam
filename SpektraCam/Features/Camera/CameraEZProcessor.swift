import CoreGraphics
import Foundation

nonisolated enum CameraEZSettings {
    static let enabledKey = "camera.ezEnabled"
    static let formulaIDKey = "camera.ezFormulaID"
    static let applyDarkroomKey = "camera.ezApplyDarkroom"
    static let storageKey = "camera.ezStorage"
    static let qualityKey = "camera.ezQuality"

    enum Storage: String, CaseIterable, Identifiable, Sendable {
        case keepInLibrary = "keep"
        case photosOnly = "photos_only"
        var id: Self { self }
        var title: String {
            switch self {
            case .keepInLibrary:
                String(localized: "camera.ez.storage.keep", defaultValue: "Keep negative in Library")
            case .photosOnly:
                String(localized: "camera.ez.storage.photos_only", defaultValue: "Export to Photos only")
            }
        }
    }

    enum ExportQuality: String, CaseIterable, Identifiable, Sendable {
        case full, high, low
        var id: Self { self }
        var title: String {
            switch self {
            case .full: String(localized: "camera.ez.quality.full", defaultValue: "Full (12 MP)")
            case .high: String(localized: "camera.ez.quality.high", defaultValue: "High (3072 px)")
            case .low: String(localized: "camera.ez.quality.low", defaultValue: "Low (2048 px)")
            }
        }
        var exportSize: PhotoExporter.Size {
            switch self {
            case .full: .original
            case .high: .longEdge(3072)
            case .low: .longEdge(2048)
            }
        }
        var jpegQuality: Double {
            switch self {
            case .full: 1.0
            case .high: 0.94
            case .low: 0.86
            }
        }
    }

    static var defaultApplyDarkroom: Bool {
        UserDefaults.standard.object(forKey: applyDarkroomKey) as? Bool ?? true
    }
    static var defaultStorage: Storage {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Storage.init(rawValue:)) ?? .keepInLibrary
    }
    static var defaultQuality: ExportQuality {
        UserDefaults.standard.string(forKey: qualityKey).flatMap(ExportQuality.init(rawValue:)) ?? .full
    }

    /// Recipe tailored for Camera EZ instant development: forces As-Shot exposure calibration
    /// and optionally omits Darkroom finishing when the user disables it.
    static func ezRecipe(
        from formula: Formula, applyDarkroom: Bool, imageSize: CGSize? = nil
    ) -> EditRecipe {
        var recipe = formula.applied(to: EditRecipe(), rawTarget: true)
        recipe.flags["camera.auto_exposure"] = false
        if !applyDarkroom {
            recipe.printLayout = nil
            recipe.filmEdgeSelection = nil
            recipe.filmEdgeLayout = nil
            recipe.distress = nil
            recipe.dateBack = nil
        }
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            recipe.constrainFilmEdgeCrop(imageSize: imageSize)
        }
        return recipe
    }

    /// Physical viewfinder brightline aspect ratio when EZ Mode + Apply Darkroom specify a film gate.
    static func brightlineAspect(for formula: Formula?, applyDarkroom: Bool) -> Double? {
        guard applyDarkroom, let formula, formula.parts.contains(.darkroom),
            let edge = formula.recipe.filmEdgeLayout
        else { return nil }
        switch edge.format {
        case .film35:
            switch edge.frame35 {
            case .full: return 36.0 / 24.0
            case .half: return 18.0 / 24.0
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
}

/// Serializes instant EZ Mode background develop + Photos exports so consecutive shots stay bounded.
actor CameraEZProcessor {
    private var tail: Task<Void, Never>?

    func enqueue(
        photo: LibraryPhoto,
        formula: Formula,
        applyDarkroom: Bool,
        storage: CameraEZSettings.Storage,
        quality: CameraEZSettings.ExportQuality,
        library: PhotoLibrary
    ) {
        let previous = tail
        let job = Task {
            await previous?.value
            await process(
                photo: photo, formula: formula, applyDarkroom: applyDarkroom,
                storage: storage, quality: quality, library: library)
        }
        tail = job
    }

    private func process(
        photo: LibraryPhoto,
        formula: Formula,
        applyDarkroom: Bool,
        storage: CameraEZSettings.Storage,
        quality: CameraEZSettings.ExportQuality,
        library: PhotoLibrary
    ) async {
        let size = CGSize(width: photo.metadata.width, height: photo.metadata.height)
        let recipe = CameraEZSettings.ezRecipe(
            from: formula, applyDarkroom: applyDarkroom, imageSize: size)
        let (directory, luts, resources, sourceURL) = await MainActor.run {
            (
                Bundle.main.resourceURL!,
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
                item, size: quality.exportSize, format: .jpeg, quality: quality.jpegQuality)
            defer { try? FileManager.default.removeItem(at: exportedURL) }
            let skipSystemPhotos = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-test-") }
            if !skipSystemPhotos {
                try await PhotoLibraryWriter.save(exportedURL)
            }
            if storage == .keepInLibrary {
                try await library.finishEditing(photo.id, recipe: recipe)
            } else {
                try? await library.purge([photo.id])
            }
        } catch {
            if storage == .keepInLibrary {
                try? await library.finishEditing(photo.id, recipe: recipe)
            }
        }
    }
}
