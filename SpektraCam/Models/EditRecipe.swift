import CryptoKit
import Foundation

/// Stable upstream parameter paths keep UI names separate from the physical model.
nonisolated struct EditRecipe: Codable, Equatable, Sendable {
    static let currentVersion = 5
    struct Source: Codable, Equatable, Sendable {
        var exposureEV = 0.0
        var warmth = 0.0
        var tint = 0.0
        var saturation = 1.0
    }
    /// RAW controls precede Develop. Whole-photo monochrome is applied at the output.
    struct Tone: Codable, Equatable, Sendable {
        var algorithm = 5
        var exposureEV = 0.0
        var contrast = 1.0
        var pivot = 0.35
        var shadows = 0.0
        var highlights = 0.0
        var monochrome = false
        var rawStage: Self {
            var copy = self
            copy.monochrome = false
            return copy
        }
        var outputStage: Self {
            var copy = Self()
            copy.monochrome = monochrome
            return copy
        }
        var isIdentity: Bool {
            exposureEV == 0 && contrast == 1 && shadows == 0 && highlights == 0 && !monochrome
        }
        init() {}
        enum CodingKeys: String, CodingKey {
            case algorithm, exposureEV, contrast, pivot, shadows, highlights, monochrome
        }
        init(from decoder: Decoder) throws {
            let v = try decoder.container(keyedBy: CodingKeys.self)
            algorithm = try v.decodeIfPresent(Int.self, forKey: .algorithm) ?? 1
            exposureEV = try v.decodeIfPresent(Double.self, forKey: .exposureEV) ?? 0
            contrast = try v.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
            pivot = try v.decodeIfPresent(Double.self, forKey: .pivot) ?? 0.35
            shadows = try v.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
            highlights = try v.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
            monochrome = try v.decodeIfPresent(Bool.self, forKey: .monochrome) ?? false
            guard (1...5).contains(algorithm) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .algorithm, in: v, debugDescription: "Unsupported tone algorithm")
            }
        }
    }
    enum LookMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case spektrafilm, lut
        var id: Self { self }
        var title: String { self == .spektrafilm ? "Spektrafilm" : "3D LUT" }
    }
    enum MeteringMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case asShot = "as_shot"
        case centerWeighted = "center_weighted"
        case matrix = "matrix"
        case multiZone = "multi_zone"
        case partial = "partial"
        case highlightWeighted = "highlight_weighted"
        case median = "median"
        case average = "average"
        var id: Self { self }
        static var autoMethods: [Self] {
            [.centerWeighted, .matrix, .multiZone, .partial, .highlightWeighted, .median, .average]
        }
        var title: String {
            switch self {
            case .asShot:
                String(localized: "option.metering.as_shot", defaultValue: "As Shot")
            case .centerWeighted:
                String(localized: "option.metering.center_weighted", defaultValue: "Center Weighted")
            case .matrix:
                String(localized: "option.metering.matrix", defaultValue: "Matrix")
            case .multiZone:
                String(localized: "option.metering.multi_zone", defaultValue: "Multi Zone")
            case .partial:
                String(localized: "option.metering.partial", defaultValue: "Partial")
            case .highlightWeighted:
                String(localized: "option.metering.highlight_weighted", defaultValue: "Highlight Weighted")
            case .median:
                String(localized: "option.metering.median", defaultValue: "Median")
            case .average:
                String(localized: "option.metering.average", defaultValue: "Average")
            }
        }
    }
    struct LUTSlot: Codable, Equatable, Sendable {
        var id: String? = nil
        var mix = 1.0
    }
    struct Look: Codable, Equatable, Sendable {
        // Model callers and legacy saved recipes retain their existing enabled look.
        // A new editor session explicitly starts with this disabled.
        var enabled = true
        var mode = LookMode.spektrafilm
        var first = LUTSlot()
        var second = LUTSlot(mix: 0)
        var effectsStockID: String? = nil
        var identifiers: Set<String> { Set([first.id, second.id].compactMap { $0 }) }
        var activeSlots: [LUTSlot] {
            guard enabled, mode == .lut else { return [] }
            return [first, second].filter { $0.id != nil && $0.mix > 0 }
        }
        var activeIdentifiers: Set<String> { Set(activeSlots.compactMap(\.id)) }
        init() {}
        enum CodingKeys: String, CodingKey { case enabled, mode, first, second, effectsStockID }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
            mode = try values.decodeIfPresent(LookMode.self, forKey: .mode) ?? .spektrafilm
            first = try values.decodeIfPresent(LUTSlot.self, forKey: .first) ?? LUTSlot()
            second = try values.decodeIfPresent(LUTSlot.self, forKey: .second) ?? LUTSlot(mix: 0)
            let rawEffects = try values.decodeIfPresent(String.self, forKey: .effectsStockID)
            effectsStockID = (rawEffects == "kodak_portra_400") ? nil : rawEffects
        }
    }
    struct AppliedFormula: Codable, Equatable, Sendable {
        let id: UUID
        var name: String
        var baseDigest: String
    }
    var look = Look()
    var tone = Tone()
    var monochromeGrain = false
    var source = Source()
    var mix = 1.0
    var version = Self.currentVersion
    var upstreamRevision = "3bb2c2d2801ff68b92019cf1dbcbb133d60832bc"
    var filmID = "kodak_portra_400"
    var printID = "kodak_portra_endura"
    var scanFilm = false
    var crop = CropSelection()
    var geometry = ImageGeometry()
    var printLayout: PrintLayout?
    var filmEdgeSelection: FilmEdgeSelection?
    var filmEdgeLayout: FilmEdgeLayout?
    var distress: FilmEdgeDistress?
    var dateBack: DateBackConfig?
    var appliedFormula: AppliedFormula?
    var temperature: Double?
    var numbers: [String: Double] = [:]
    var flags: [String: Bool] = [:]
    var choices: [String: String] = [:]

    init() {}
    enum CodingKeys: String, CodingKey, CaseIterable {
        case source, tone, look, monochromeGrain, mix, version, upstreamRevision, filmID, printID,
            scanFilm,
            crop,
            geometry, printLayout, filmEdgeSelection, filmEdgeLayout, distress, dateBack,
            appliedFormula, temperature,
            numbers,
            flags, choices
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        look = try values.decodeIfPresent(Look.self, forKey: .look) ?? Look()
        tone = try values.decodeIfPresent(Tone.self, forKey: .tone) ?? Tone()
        monochromeGrain = try values.decodeIfPresent(Bool.self, forKey: .monochromeGrain) ?? false
        source = try values.decodeIfPresent(Source.self, forKey: .source) ?? Source()
        mix = try values.decodeIfPresent(Double.self, forKey: .mix) ?? 1
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard (1...Self.currentVersion).contains(version) else {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: values, debugDescription: "Unsupported edit-recipe version")
        }
        version = Self.currentVersion  // Tone keeps its own algorithm for older grades.
        upstreamRevision =
            try values.decodeIfPresent(String.self, forKey: .upstreamRevision) ?? upstreamRevision
        filmID = try values.decodeIfPresent(String.self, forKey: .filmID) ?? filmID
        printID = try values.decodeIfPresent(String.self, forKey: .printID) ?? printID
        scanFilm = try values.decodeIfPresent(Bool.self, forKey: .scanFilm) ?? false
        crop = try values.decodeIfPresent(CropSelection.self, forKey: .crop) ?? CropSelection()
        geometry =
            try values.decodeIfPresent(ImageGeometry.self, forKey: .geometry) ?? ImageGeometry()
        printLayout = try values.decodeIfPresent(PrintLayout.self, forKey: .printLayout)
        filmEdgeSelection = try values.decodeIfPresent(FilmEdgeSelection.self, forKey: .filmEdgeSelection)
        filmEdgeLayout = try values.decodeIfPresent(FilmEdgeLayout.self, forKey: .filmEdgeLayout)
        distress = try values.decodeIfPresent(FilmEdgeDistress.self, forKey: .distress)
        dateBack = try values.decodeIfPresent(DateBackConfig.self, forKey: .dateBack)
        appliedFormula = try values.decodeIfPresent(AppliedFormula.self, forKey: .appliedFormula)
        temperature = try values.decodeIfPresent(Double.self, forKey: .temperature)
        numbers = try values.decodeIfPresent([String: Double].self, forKey: .numbers) ?? [:]
        flags = try values.decodeIfPresent([String: Bool].self, forKey: .flags) ?? [:]
        choices = try values.decodeIfPresent([String: String].self, forKey: .choices) ?? [:]
    }

    var lutEffectsStockID: String {
        look.effectsStockID ?? "kodak_portra_400"
    }
    func number(_ path: String) -> Double {
        numbers[path] ?? defaultNumber(path)
    }
    func defaultNumber(_ path: String) -> Double {
        StockDefaults.numbers[look.mode == .lut ? lutEffectsStockID : filmID]?[path]
            ?? ParameterDefinition.byPath[path]?.defaultNumber ?? 0
    }
    func flag(_ path: String) -> Bool {
        flags[path] ?? ParameterDefinition.byPath[path]?.defaultFlag ?? false
    }
    func choice(_ path: String) -> String {
        choices[path] ?? ParameterDefinition.byPath[path]?.defaultChoice ?? ""
    }
    mutating func removeDefaultOverrides() {
        if look.effectsStockID == "kodak_portra_400" { look.effectsStockID = nil }
        numbers = numbers.filter { defaultNumber($0.key) != $0.value }
        flags = flags.filter { ParameterDefinition.byPath[$0.key]?.defaultFlag != $0.value }
        choices = choices.filter { ParameterDefinition.byPath[$0.key]?.defaultChoice != $0.value }
        if filmEdgeLayout != nil || (distress?.hasCleanPrintEffects != true && distress?.scratchesInImage != true) {
            distress = nil
        }
        if dateBack?.enabled != true {
            dateBack = nil
        }
    }
    /// Switch the reference film stock used for grain & halation when in 3D LUT mode.
    mutating func selectLUTEffectsStock(_ stock: FilmStock) {
        let resolved = stock.id == "kodak_portra_400" ? nil : stock.id
        guard look.effectsStockID != resolved else { return }
        let resetKeys = numbers.keys.filter {
            $0.hasPrefix("film_render.grain.") || $0.hasPrefix("film_render.halation.")
        }
        for key in resetKeys { numbers.removeValue(forKey: key) }
        look.effectsStockID = resolved
    }
    /// A new stock uses its natural route; a print choice is retained for later printing.
    mutating func selectFilm(_ stock: FilmStock) {
        guard stock.id != filmID else { return }
        let resetKeys = Set(StockDefaults.numbers[filmID]?.keys.map { $0 } ?? []).union(
            stock.defaults.keys)
        filmID = stock.id
        for key in resetKeys { numbers.removeValue(forKey: key) }
        scanFilm = stock.isPositive
    }
    /// UI stops map to the upstream linear enlarger exposure multiplier.
    var printExposureEV: Double {
        get { log2(max(number("enlarger.print_exposure"), pow(2, -10))) }
        set { numbers["enlarger.print_exposure"] = pow(2, newValue) }
    }
    /// Geometry is applied after film rendering and must not invalidate its expensive cache.
    var processingRecipe: Self {
        var copy = self
        copy.crop = CropSelection()
        copy.geometry = ImageGeometry()
        copy.printLayout = nil
        copy.filmEdgeSelection = nil
        copy.filmEdgeLayout = nil
        copy.distress = nil
        copy.appliedFormula = nil
        if let active = activeDateBack, active.isActiveInFrame {
            copy.dateBack = active
            copy.crop = crop
            copy.geometry = geometry.orientationOnly
        } else {
            copy.dateBack = nil
        }
        return copy
    }
    var baseLookRecipe: Self {
        var copy = processingRecipe
        copy.dateBack = nil
        copy.crop = CropSelection()
        copy.geometry = ImageGeometry()
        return copy
    }
    var activeDateBack: DateBackConfig? {
        dateBack?.enabled == true ? dateBack : nil
    }
    /// Stable digest representing everything a saved Formula can alter, excluding per-shot scene
    /// exposure/white balance and per-photo crop offset/orientation.
    var formulaStateDigest: String {
        var normalized = self
        normalized.crop = normalized.crop.portableFrame
        normalized.geometry = ImageGeometry()
        normalized.appliedFormula = nil
        normalized.dateBack = normalized.dateBack?.portableCopy
        normalized.tone.exposureEV = 0
        normalized.source.exposureEV = 0
        normalized.source.warmth = 0
        normalized.temperature = nil
        normalized.removeDefaultOverrides()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(normalized) else { return "" }
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    var appliedFormulaLabel: String? {
        guard let applied = appliedFormula else { return nil }
        let modified = applied.baseDigest != formulaStateDigest
        return modified ? "\(applied.name) •" : applied.name
    }
    var withoutAppliedFormula: Self {
        var copy = self
        copy.appliedFormula = nil
        return copy
    }
    var activeCleanPrintDistress: FilmEdgeDistress? {
        filmEdgeLayout == nil ? distress.flatMap { $0.hasCleanPrintEffects ? $0 : nil } : nil
    }
    var needsDarkroomRender: Bool {
        filmEdgeLayout != nil || activeCleanPrintDistress != nil
    }
    var inputMode: LookMode { look.enabled ? look.mode : .lut }
    func removingLUTs(_ ids: Set<String>) -> Self {
        var copy = self
        if let id = copy.look.first.id, ids.contains(id) { copy.look.first.id = nil }
        if let id = copy.look.second.id, ids.contains(id) { copy.look.second.id = nil }
        return copy
    }
    var bypassesPrint: Bool { look.mode == .spektrafilm && scanFilm }
    var meteringMode: MeteringMode {
        get {
            guard flag("camera.auto_exposure") else { return .asShot }
            return MeteringMode(rawValue: choice("camera.auto_exposure_method")) ?? .centerWeighted
        }
        set {
            if newValue == .asShot {
                flags["camera.auto_exposure"] = false
            } else {
                flags["camera.auto_exposure"] = true
                choices["camera.auto_exposure_method"] = newValue.rawValue
            }
        }
    }
    var resolvedFilmEdgeType: FilmEdgeType {
        (filmEdgeSelection ?? FilmEdgeSelection()).resolvedType(for: self)
    }
}

nonisolated struct ParameterDefinition: Identifiable, Sendable {
    let id: String
    let title: String
    var defaultNumber: Double?
    var defaultFlag: Bool?
    var defaultChoice: String?
    var options: [String] = []
    var sliderRange: ClosedRange<Double> = 0...1
    var step: Double = 0.01
    var minimum: Double?
    var maximum: Double?
    var unit: String = ""

    static func number(
        _ id: String, _ title: String, _ value: Double, _ range: ClosedRange<Double>,
        step: Double, minimum: Double?, maximum: Double?, unit: String
    ) -> Self {
        .init(
            id: id, title: title, defaultNumber: value, sliderRange: range,
            step: step, minimum: minimum, maximum: maximum, unit: unit)
    }
    static func flag(_ id: String, _ title: String, _ value: Bool) -> Self {
        .init(id: id, title: title, defaultFlag: value)
    }
    static func choice(_ id: String, _ title: String, _ value: String, _ options: [String]) -> Self
    {
        .init(id: id, title: title, defaultChoice: value, options: options)
    }
    static let byGroup = Dictionary(grouping: catalog) { definition in
        definition.id.split(separator: ".").dropLast().joined(separator: ".")
    }
    var fieldName: String { String(id.split(separator: ".").last!.split(separator: "[").first!) }
    static let byPath = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
}
