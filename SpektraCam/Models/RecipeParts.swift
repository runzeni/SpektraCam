import CoreGraphics
import Foundation

/// The parts of an edit that can travel from one photo to another. They follow the process:
/// the Look is the film, print, film exposure, tint and effects; Frame is the centered aspect
/// ratio; Exposure is what was corrected for one negative's scene; Darkroom is the paper,
/// film edge, distress and date back. Rotation and straighten belong to the photograph and
/// never travel.
nonisolated extension EditRecipe {
    enum Part: String, Codable, CaseIterable, Identifiable, Sendable {
        case look, frame, exposure, darkroom
        var id: Self { self }
        var title: String {
            switch self {
            case .look: String(localized: "part.look", defaultValue: "Look")
            case .frame: String(localized: "part.frame", defaultValue: "Frame")
            case .exposure: String(localized: "part.exposure", defaultValue: "Exposure")
            case .darkroom: String(localized: "part.darkroom", defaultValue: "Darkroom")
            }
        }
        var detail: String {
            switch self {
            case .look:
                String(
                    localized: "part.look.detail",
                    defaultValue: "Film, print, film exposure, tint, tone and effects")
            case .frame:
                String(
                    localized: "part.frame.detail",
                    defaultValue: "Centered aspect ratio")
            case .exposure:
                String(
                    localized: "part.exposure.detail",
                    defaultValue: "Scene exposure and color temperature")
            case .darkroom:
                String(
                    localized: "part.darkroom.detail",
                    defaultValue: "Paper, border, film edge, distress and date")
            }
        }
    }

    /// Numbers that belonged to Exposure in part v1 and moved to Look in part v2.
    static let legacyExposureNumbers: Set<String> = [
        "camera.exposure_compensation_ev", "enlarger.print_exposure",
        "enlarger.y_filter_shift", "enlarger.m_filter_shift",
    ]

    /// This recipe with the chosen parts replaced by `source`'s. A part is replaced whole:
    /// parameters hold only overrides of the stock's defaults, so a merge would leave the
    /// old look's overrides behind. Parts not chosen are untouched.
    ///
    /// The switch has no default on purpose. A new stored field does not compile until it
    /// is given to a part here, so later Darkroom settings cannot be left out by accident.
    func taking(
        _ parts: Set<Part>, from source: EditRecipe, rawTarget: Bool,
        partVersions: [Part: Int] = [:]
    ) -> EditRecipe {
        let look = parts.contains(.look)
        let frame = parts.contains(.frame)
        let exposure = parts.contains(.exposure)
        let darkroom = parts.contains(.darkroom)
        let lookVersion = partVersions[.look] ?? 2
        let exposureVersion = partVersions[.exposure] ?? 2
        let takeExposureOverrides = (exposure && exposureVersion == 1) || (look && lookVersion >= 2)
        var result = self
        for key in CodingKeys.allCases {
            switch key {
            case .look: if look { result.look = source.look }
            case .filmID: if look { result.filmID = source.filmID }
            case .printID: if look { result.printID = source.printID }
            case .scanFilm: if look { result.scanFilm = source.scanFilm }
            case .mix: if look { result.mix = source.mix }
            case .monochromeGrain: if look { result.monochromeGrain = source.monochromeGrain }
            case .flags: if look { result.flags = source.flags }
            case .choices: if look { result.choices = source.choices }
            case .tone:
                let stops = (exposure ? source : self).tone.exposureEV
                if look { result.tone = source.tone }
                result.tone.exposureEV = stops
            case .source:
                if look {
                    result.source.saturation = source.source.saturation
                }
                if exposure {
                    result.source.exposureEV = source.source.exposureEV
                    result.source.warmth = source.source.warmth
                }
                if takeExposureOverrides {
                    result.source.tint = source.source.tint
                }
            case .temperature:
                // A RAW white balance means nothing to a rendered file, and the reverse.
                // In v1, nil meant no temperature override was saved; in v2, nil means Auto WB.
                if exposure, rawTarget {
                    if exposureVersion == 1 {
                        if let kelvin = source.temperature { result.temperature = kelvin }
                    } else {
                        result.temperature = source.temperature
                    }
                }
            case .numbers:
                let lookNumbers = (look ? source : self).numbers.filter {
                    !Self.legacyExposureNumbers.contains($0.key)
                }
                let overrideNumbers = (takeExposureOverrides ? source : self).numbers.filter {
                    Self.legacyExposureNumbers.contains($0.key)
                }
                result.numbers = lookNumbers.merging(overrideNumbers) { _, new in new }
            case .printLayout: if darkroom { result.printLayout = source.printLayout }
            case .filmEdgeSelection:
                if darkroom { result.filmEdgeSelection = source.filmEdgeSelection }
            case .filmEdgeLayout: if darkroom { result.filmEdgeLayout = source.filmEdgeLayout }
            case .distress: if darkroom { result.distress = source.distress }
            case .dateBack: if darkroom { result.dateBack = source.dateBack?.portableCopy }
            case .appliedFormula: if look { result.appliedFormula = source.appliedFormula }
            case .crop:
                if frame { result.crop = source.crop.portableFrame }
            case .geometry: break  // The photograph's own orientation and straighten.
            case .version, .upstreamRevision: break  // The caller pastes within one film model.
            }
        }
        result.removeDefaultOverrides()
        return result
    }

    /// Whether Look itself has any active film/LUT, tonal, tint, saturation or monochrome edit.
    var hasEditedLook: Bool {
        look.enabled || tone.contrast != 1 || tone.shadows != 0 || tone.highlights != 0
            || tone.monochrome || source.tint != 0 || source.saturation != 1
    }

    /// Whether a part holds anything, so an empty part is not offered for pasting or saving.
    func has(_ part: Part, neutralTemperature: Double? = nil) -> Bool {
        switch part {
        case .look: return true
        case .frame: return crop.hasPortableFrame
        case .exposure:
            if tone.exposureEV != 0 || source.exposureEV != 0 || source.warmth != 0 { return true }
            guard let temperature else { return false }
            if let neutralTemperature { return abs(temperature - neutralTemperature) > 0.5 }
            return true
        case .darkroom:
            return printLayout != nil || filmEdgeLayout != nil || filmEdgeSelection != nil
                || activeCleanPrintDistress != nil || activeDateBack != nil
        }
    }
    func has(_ part: Part) -> Bool {
        has(part, neutralTemperature: nil)
    }

    /// Whether the photograph has any Crop, Straighten, Rotation, or Flip change relative to its
    /// natural (or active Film Edge gate-constrained) framing.
    func canResetCrop(imageSize: CGSize) -> Bool {
        let upright = geometry.quarterTurns % 2 == 0
            ? imageSize
            : CGSize(width: imageSize.height, height: imageSize.width)
        let defaultCrop: CropSelection
        if let edge = filmEdgeLayout, upright.width > 0, upright.height > 0 {
            defaultCrop = edge.constrainedCrop(CropSelection(), imageSize: upright)
        } else {
            defaultCrop = CropSelection()
        }
        return crop != defaultCrop || !geometry.isIdentity
    }

    /// Reset Crop and Geometry back to unedited framing, re-centering to an active Film Edge gate
    /// when present, while keeping Editor (Look/Adjust/Effects) and Darkroom edits intact.
    func resettingCrop(imageSize: CGSize) -> EditRecipe {
        var next = self
        next.geometry = ImageGeometry()
        if let edge = next.filmEdgeLayout, imageSize.width > 0, imageSize.height > 0 {
            next.crop = edge.constrainedCrop(CropSelection(), imageSize: imageSize)
        } else {
            next.crop = CropSelection()
        }
        next.removeDefaultOverrides()
        return next
    }

    /// Whether any Develop (Look/Film/LUT), Adjust (Exposure/WB/Tone), or Effects edit is active.
    var hasActiveEditorEdits: Bool {
        look.enabled || !tone.isIdentity || source != Source() || temperature != nil
    }

    /// Reset Develop, Adjust, and Effects back to `unedited`, leaving Crop/Geometry and Darkroom untouched.
    func resettingEditorEdits(unedited: EditRecipe, isRAW: Bool) -> EditRecipe {
        var next = taking([.look, .exposure], from: unedited, rawTarget: isRAW)
        next.temperature = unedited.temperature
        next.appliedFormula = nil
        next.removeDefaultOverrides()
        return next
    }

    /// Whether any Darkroom setting (paper, film edge, distress, date back) is present.
    var hasAnyDarkroomEdits: Bool {
        has(.darkroom)
    }

    /// Reset Darkroom edits (paper, film edge, distress, date back), leaving Crop/Geometry and Editor untouched.
    /// When a Film Edge gate was the only thing constraining Crop (no manual crop), removing Film Edge
    /// also clears that gate constraint back to the natural frame.
    func resettingDarkroomEdits(isRAW: Bool, imageSize: CGSize = .zero) -> EditRecipe {
        let hadDefaultFilmGateCrop: Bool
        if let edge = filmEdgeLayout, imageSize.width > 0, imageSize.height > 0 {
            let upright = geometry.quarterTurns % 2 == 0
                ? imageSize
                : CGSize(width: imageSize.height, height: imageSize.width)
            hadDefaultFilmGateCrop = crop == edge.constrainedCrop(CropSelection(), imageSize: upright)
        } else {
            hadDefaultFilmGateCrop = false
        }
        var next = taking([.darkroom], from: EditRecipe(), rawTarget: isRAW)
        if hadDefaultFilmGateCrop {
            next.crop = CropSelection()
        }
        next.removeDefaultOverrides()
        return next
    }

    /// Whether this recipe differs meaningfully from an untouched original in any of the 3 scopes.
    func hasAnyMeaningfulEdits(imageSize: CGSize) -> Bool {
        hasActiveEditorEdits || hasAnyDarkroomEdits || canResetCrop(imageSize: imageSize)
    }
}

/// A copied look: one whole recipe with portable framing stripped of per-photo pan/rotation.
nonisolated struct LookClip: Equatable, Sendable {
    let recipe: EditRecipe
    /// The library photo it was copied from, for showing where the look came from.
    let sourceID: UUID?

    init(_ recipe: EditRecipe, sourceID: UUID? = nil) {
        var copy = recipe
        copy.crop = copy.crop.portableFrame
        copy.geometry = ImageGeometry()
        copy.appliedFormula = nil
        copy.dateBack = copy.dateBack?.portableCopy
        self.recipe = copy
        self.sourceID = sourceID
    }
    func parts(neutralTemperature: Double? = nil) -> [EditRecipe.Part] {
        EditRecipe.Part.allCases.filter { recipe.has($0, neutralTemperature: neutralTemperature) }
    }
    var parts: [EditRecipe.Part] { parts(neutralTemperature: nil) }
    func removingLUTs(_ ids: Set<String>) -> Self { Self(recipe.removingLUTs(ids), sourceID: sourceID) }
}
