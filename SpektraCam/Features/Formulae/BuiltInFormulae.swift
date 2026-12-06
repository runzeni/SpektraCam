import Foundation

/// Curated read-only starter presets distributed with SpektraCam.
nonisolated enum BuiltInFormulae {
    static func includesBuiltIns(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        !(arguments.contains("--ui-test-library") && !arguments.contains("--ui-test-builtins"))
    }

    static let all: [Formula] = [
        rxnCaption(),
        rxnBW(),
    ]

    static let ids: Set<UUID> = Set(all.map(\.id))

    static func isBuiltIn(_ id: UUID) -> Bool {
        ids.contains(id)
    }

    private static func rxnCaption() -> Formula {
        var r = EditRecipe()
        r.look.enabled = true
        r.look.mode = .spektrafilm
        r.filmID = "fujifilm_c200"
        r.printID = "fujifilm_crystal_archive_typeii"
        r.scanFilm = false
        r.mix = 1.0
        r.monochromeGrain = false
        r.flags["camera.auto_exposure"] = false
        r.numbers["camera.exposure_compensation_ev"] = 1.0
        r.numbers["film_render.grain.particle_scale[0]"] = 0.38671375341713438
        r.numbers["film_render.grain.particle_scale[1]"] = 0.73852165475487719
        r.numbers["film_render.grain.particle_scale[2]"] = 2.1163843417167665
        r.numbers["film_render.halation.halation_amount"] = 2.0128913223743439
        r.source = EditRecipe.Source(
            exposureEV: 0, warmth: 0, tint: -9.3001842498779297, saturation: 1)
        r.tone.algorithm = 5
        r.tone.exposureEV = 0
        r.tone.contrast = 0.94399999999999995
        r.tone.pivot = 0.35
        r.tone.shadows = 0
        r.tone.highlights = -0.20257830619812012
        r.tone.monochrome = false
        r.crop = CropSelection(
            normalizedRect: CropSelection.fullImage, aspect: .threeTwo, orientation: .automatic)
        var pl = PrintLayout()
        pl.paper = .asImage
        pl.orientation = .automatic
        pl.blade = .natural
        pl.fill = true
        pl.handSet = false
        pl.easelSeed = 1
        r.printLayout = pl
        var db = DateBackConfig()
        db.enabled = true
        db.style = .autoboySquare
        db.content = .kanjiYYMMDD
        db.autoboyPhrase = .haiCheese
        db.dualDateAndCaption = true
        db.ledTone = .yellow586nm
        db.intensity = 0.1
        db.scale = 0.9
        db.verticalHold = .gripTop
        db.corner = .bottomRight
        db.randomPhrase = true
        r.dateBack = db
        r.removeDefaultOverrides()
        return Formula(
            builtInID: UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!,
            name: "rxnCaption",
            note: "#1",
            parts: [.look, .frame, .darkroom],
            recipe: r)
    }

    private static func rxnBW() -> Formula {
        var r = EditRecipe()
        r.look.enabled = true
        r.look.mode = .spektrafilm
        r.look.effectsStockID = "fujifilm_c200"
        r.filmID = "fujifilm_c200"
        r.printID = "kodak_ultra_endura"
        r.scanFilm = false
        r.mix = 1.0
        r.monochromeGrain = false
        r.flags["camera.auto_exposure"] = false
        r.numbers["camera.exposure_compensation_ev"] = -1.5
        r.numbers["film_render.grain.blur"] = 0.8267955780029297
        r.numbers["film_render.grain.particle_area_um2"] = 0.3931767991185188
        r.numbers["film_render.halation.halation_amount"] = 8.0
        r.source = EditRecipe.Source(exposureEV: 0, warmth: 0, tint: 0, saturation: 1)
        r.tone.algorithm = 5
        r.tone.exposureEV = 0
        r.tone.contrast = 1.0
        r.tone.pivot = 0.35
        r.tone.shadows = 0
        r.tone.highlights = 0
        r.tone.monochrome = true
        r.crop = CropSelection(
            normalizedRect: CropSelection.fullImage, aspect: .threeTwo, orientation: .automatic)
        var pl = PrintLayout()
        pl.paper = .asImage
        pl.orientation = .automatic
        pl.blade = .natural
        pl.fill = true
        pl.handSet = false
        pl.easelSeed = 1
        r.printLayout = pl
        var edge = FilmEdgeLayout()
        edge.format = .film35
        edge.frame35 = .full
        edge.apertureScale = 1.04
        edge.printZoom = 0.935
        edge.distress.revision = 5
        edge.distress.seed = 991606008
        edge.distress.tilt = 0.1
        edge.distress.bulge = 0.21
        edge.distress.holeVariation = 0.15
        edge.distress.edgeFog = 0.2
        edge.distress.scratches = 0.1
        r.filmEdgeLayout = edge
        var db = DateBackConfig()
        db.enabled = true
        db.style = .dotMatrix5x7
        db.content = .yyMMDD
        db.autoboyPhrase = .vieleGruesse
        db.randomPhrase = true
        db.dualDateAndCaption = false
        db.ledTone = .amber592nm
        db.intensity = 0.0
        db.scale = 0.9
        db.verticalHold = .gripTop
        db.corner = .bottomRight
        r.dateBack = db
        r.removeDefaultOverrides()
        return Formula(
            builtInID: UUID(uuidString: "A1000002-0000-4000-8000-000000000002")!,
            name: "rxnBW",
            note: "#2",
            parts: [.look, .frame, .darkroom],
            recipe: r)
    }
}
