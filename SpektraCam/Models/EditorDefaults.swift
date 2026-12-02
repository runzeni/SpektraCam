import Foundation

/// Preferences seed new edits; saved recipes and the reference model keep their own values.
nonisolated enum EditorDefaults {
    static let halationKey = "editor.default.halation"
    static let grainKey = "editor.default.grain"
    static let monochromeGrainKey = "editor.default.monochromeGrain"
    static let meteringKey = "editor.default.metering"
    static let filmKey = "editor.default.film"
    static let printKey = "editor.default.print"
    static let lutEffectsKey = "editor.default.lutEffects"
    static let compareUsesCropKey = "editor.compareUsesCrop"
    static let fallbackFilmID = "fujifilm_c200"
    static let fallbackPrintID = "fujifilm_crystal_archive_typeii"
    static let fallbackLUTEffectsID = "kodak_portra_400"

    private static func flag(_ key: String, fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }
    static var defaultFilmID: String {
        let stored = UserDefaults.standard.string(forKey: filmKey) ?? fallbackFilmID
        return FilmStock.films.contains(where: { $0.id == stored }) ? stored : fallbackFilmID
    }
    static var defaultPrintID: String {
        let stored = UserDefaults.standard.string(forKey: printKey) ?? fallbackPrintID
        return FilmStock.prints.contains(where: { $0.id == stored }) ? stored : fallbackPrintID
    }
    static var defaultLUTEffectsID: String {
        let stored = UserDefaults.standard.string(forKey: lutEffectsKey) ?? fallbackLUTEffectsID
        return FilmStock.films.contains(where: { $0.id == stored }) ? stored : fallbackLUTEffectsID
    }
    static var defaultMetering: EditRecipe.MeteringMode {
        guard let raw = UserDefaults.standard.string(forKey: meteringKey),
            let mode = EditRecipe.MeteringMode(rawValue: raw)
        else { return .asShot }
        return mode
    }
    static func originalRecipe(
        temperature _: Double? = nil, hasExposureCalibration: Bool = true
    ) -> EditRecipe {
        var recipe = EditRecipe()
        let film = FilmStock.films.first { $0.id == defaultFilmID }
        recipe.filmID = film?.id ?? fallbackFilmID
        recipe.printID = defaultPrintID
        recipe.scanFilm = film?.isPositive == true
        let lutEffects = defaultLUTEffectsID
        recipe.look.effectsStockID = lutEffects == fallbackLUTEffectsID ? nil : lutEffects
        recipe.look.enabled = false
        let chosenMetering = defaultMetering
        recipe.meteringMode = (!hasExposureCalibration && chosenMetering == .asShot)
            ? .centerWeighted : chosenMetering
        recipe.flags["film_render.halation.active"] = flag(halationKey, fallback: true)
        recipe.flags["film_render.grain.active"] = flag(grainKey, fallback: true)
        recipe.monochromeGrain = flag(monochromeGrainKey, fallback: false)
        recipe.removeDefaultOverrides()
        return recipe
    }
}
