import Foundation

/// Preferences seed new edits; saved recipes and the reference model keep their own values.
nonisolated enum EditorDefaults {
    static let halationKey = "editor.default.halation"
    static let grainKey = "editor.default.grain"
    static let monochromeGrainKey = "editor.default.monochromeGrain"
    static let meteringKey = "editor.default.metering"
    static let compareUsesCropKey = "editor.compareUsesCrop"

    private static func flag(_ key: String, fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }
    static var defaultMetering: EditRecipe.MeteringMode {
        guard let raw = UserDefaults.standard.string(forKey: meteringKey),
            let mode = EditRecipe.MeteringMode(rawValue: raw)
        else { return .asShot }
        return mode
    }
    static func originalRecipe(temperature _: Double? = nil) -> EditRecipe {
        var recipe = EditRecipe()
        recipe.filmID = "fujifilm_c200"
        recipe.printID = "fujifilm_crystal_archive_typeii"
        recipe.look.enabled = false
        recipe.meteringMode = defaultMetering
        recipe.flags["film_render.halation.active"] = flag(halationKey, fallback: true)
        recipe.flags["film_render.grain.active"] = flag(grainKey, fallback: true)
        recipe.monochromeGrain = flag(monochromeGrainKey, fallback: false)
        recipe.removeDefaultOverrides()
        return recipe
    }
}
