import Foundation

/// Curated read-only starter presets distributed with SpektraCam.
nonisolated enum BuiltInFormulae {
    static func includesBuiltIns(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        !(arguments.contains("--ui-test-library") && !arguments.contains("--ui-test-builtins"))
    }

    static let all: [Formula] = [
        portraEveryday(),
        daylightCine250D(),
        nightTungsten500T(),
        fujiClassic400(),
        autoboy98QD(),
        triXStreetBW(),
    ]

    static let ids: Set<UUID> = Set(all.map(\.id))

    static func isBuiltIn(_ id: UUID) -> Bool {
        ids.contains(id)
    }

    private static func makeRecipe(
        filmID: String, printID: String, scan: Bool = false,
        bw: Bool = false, contrast: Double = 1.0,
        halation: Bool = true, grain: Bool = true, monoGrain: Bool = false,
        filmEdge: FilmEdgeLayout? = nil, dateBack: DateBackConfig? = nil
    ) -> EditRecipe {
        var r = EditRecipe()
        r.look.enabled = true
        r.look.mode = .spektrafilm
        r.filmID = filmID
        r.printID = printID
        r.scanFilm = scan
        r.tone.monochrome = bw
        r.tone.contrast = contrast
        r.flags["film_render.halation.active"] = halation
        r.flags["film_render.grain.active"] = grain
        r.monochromeGrain = monoGrain
        r.filmEdgeLayout = filmEdge
        r.dateBack = dateBack
        r.removeDefaultOverrides()
        return r
    }

    private static func portraEveryday() -> Formula {
        let recipe = makeRecipe(
            filmID: "kodak_portra_400", printID: "kodak_portra_endura",
            contrast: 1.0, halation: true, grain: true)
        return Formula(
            builtInID: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!,
            name: "Portra Everyday",
            note: "Warm skin tones & balanced latitude.",
            parts: [.look], recipe: recipe)
    }

    private static func daylightCine250D() -> Formula {
        let recipe = makeRecipe(
            filmID: "kodak_vision3_250d", printID: "kodak_2383",
            contrast: 1.06, halation: true, grain: true)
        return Formula(
            builtInID: UUID(uuidString: "A1000002-0000-4000-8000-000000000002")!,
            name: "250D Daylight Cine",
            note: "Cinema negative printed on K·2383.",
            parts: [.look], recipe: recipe)
    }

    private static func nightTungsten500T() -> Formula {
        var recipe = makeRecipe(
            filmID: "kodak_vision3_500t", printID: "kodak_2383",
            contrast: 1.04, halation: true, grain: true)
        recipe.numbers["film_render.halation.halation_strength[0]"] = 0.14
        recipe.numbers["film_render.halation.halation_strength[1]"] = 0.03
        return Formula(
            builtInID: UUID(uuidString: "A1000003-0000-4000-8000-000000000003")!,
            name: "500T Night Tungsten",
            note: "Tungsten highlights with cinema halation.",
            parts: [.look], recipe: recipe)
    }

    private static func fujiClassic400() -> Formula {
        let recipe = makeRecipe(
            filmID: "fujifilm_pro_400h", printID: "fujifilm_crystal_archive_typeii",
            contrast: 0.98, halation: true, grain: true)
        return Formula(
            builtInID: UUID(uuidString: "A1000004-0000-4000-8000-000000000004")!,
            name: "Fuji Classic 400",
            note: "Soft pastel greens on F·CA II paper.",
            parts: [.look], recipe: recipe)
    }

    private static func autoboy98QD() -> Formula {
        var edge = FilmEdgeLayout.newDefault()
        edge.setFrameChoice(.film35Full)
        var db = DateBackConfig()
        db.enabled = true
        db.style = .classic7Seg
        db.content = .yyMMDD
        db.ledTone = .orangeRed612nm
        db.glow = 0.6
        let recipe = makeRecipe(
            filmID: "kodak_ultramax_400", printID: "kodak_portra_endura",
            contrast: 1.08, halation: true, grain: true,
            filmEdge: edge, dateBack: db)
        return Formula(
            builtInID: UUID(uuidString: "A1000005-0000-4000-8000-000000000005")!,
            name: "Autoboy '98 QD",
            note: "135 consumer color negative with LED date back.",
            parts: [.look, .darkroom], recipe: recipe)
    }

    private static func triXStreetBW() -> Formula {
        let recipe = makeRecipe(
            filmID: "kodak_portra_400", printID: "kodak_portra_endura",
            bw: true, contrast: 1.18, halation: false, grain: true, monoGrain: true)
        return Formula(
            builtInID: UUID(uuidString: "A1000006-0000-4000-8000-000000000006")!,
            name: "Tri-X Street B&W",
            note: "High-contrast monochrome print with tactile grain.",
            parts: [.look], recipe: recipe)
    }
}
