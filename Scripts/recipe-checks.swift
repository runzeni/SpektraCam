import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import JavaScriptCore

@main struct RecipeChecks {
    static func main() throws {
        var neutral = EditRecipe()
        neutral.look.enabled = false
        let savedNeutral = try JSONEncoder().encode(neutral)
        let decodedNeutral = try JSONDecoder().decode(EditRecipe.self, from: savedNeutral)
        precondition(decodedNeutral.look.enabled == false)
        var legacy = try JSONSerialization.jsonObject(with: savedNeutral) as! [String: Any]
        var look = legacy["look"] as! [String: Any]
        look.removeValue(forKey: "enabled")
        legacy["look"] = look
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        let decodedLegacy = try JSONDecoder().decode(EditRecipe.self, from: legacyData)
        precondition(decodedLegacy.look.enabled,
            "An existing saved look must remain active")
        let all = ParameterDefinition.catalog
        precondition(Set(all.map(\.id)).count == all.count, "Duplicate parameter path")
        for field in all {
            if let value = field.defaultNumber {
                precondition(value.isFinite && field.step > 0)
                precondition(field.sliderRange.contains(value), "Default outside slider: " + field.id)
                precondition(
                    field.minimum.map { field.sliderRange.lowerBound >= $0 } ?? true,
                    "Slider below minimum: " + field.id)
                precondition(
                    field.maximum.map { field.sliderRange.upperBound <= $0 } ?? true,
                    "Slider above maximum: " + field.id)
            }
        }
        var recipe = EditRecipe()
        recipe.numbers["camera.exposure_compensation_ev"] = -2.25
        recipe.flags["film_render.grain.active"] = false
        recipe.numbers["film_render.grain.particle_area_um2"] = 0.8
        recipe.geometry.rotateLeft()
        recipe.crop.setAspect(.cinemaScope, imageAspect: 1.5)
        let processing = recipe.processingRecipe
        recipe.geometry.rotateLeft()
        recipe.crop = CropSelection()
        precondition(recipe.processingRecipe == processing, "Geometry invalidated film processing")
        recipe.temperature = 5600
        let portra = FilmStock.films.first { $0.id == "kodak_portra_400" }!
        let provia = FilmStock.films.first { $0.id == "fujifilm_provia_100f" }!
        let cinema = FilmStock.films.first { $0.id == "kodak_vision3_500t" }!
        var transition = EditRecipe()
        transition.printID = "kodak_2393"
        transition.selectFilm(provia)
        precondition(transition.scanFilm && transition.printID == "kodak_2393")
        transition.selectFilm(portra)
        precondition(
            !transition.scanFilm && transition.printID == "kodak_2393",
            "Reversal → negative retained direct scan or lost chosen print")
        transition.scanFilm = true
        transition.selectFilm(portra)
        precondition(transition.scanFilm, "Tapping the selected stock erased the explicit route")
        transition.selectFilm(cinema)
        precondition(!transition.scanFilm && cinema.category == .cinemaNegative)
        precondition(provia.category == .reversal && portra.category == .photoNegative)
        precondition(FilmStock.films.allSatisfy { FilmStock.Category.films.contains($0.category) })
        precondition(FilmStock.prints.allSatisfy { FilmStock.Category.prints.contains($0.category) })
        precondition(FilmStock.prints.filter { $0.category == .cinemaPrint }.count == 2)
        for ev in [-3.0, -1, 0, 1, 3] {
            transition.printExposureEV = ev
            precondition(abs(transition.number("enlarger.print_exposure") - pow(2, ev)) < 1e-12)
            precondition(abs(transition.printExposureEV - ev) < 1e-12)
        }
        let data = try JSONEncoder().encode(recipe)
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: data)
        precondition(decoded == recipe)
        precondition(!recipe.flag("film_render.grain.active"))
        precondition(recipe.number("film_render.grain.particle_area_um2") == 0.8)
        precondition(FilmStock.films.count == 20 && FilmStock.prints.count == 8)
        recipe.filmID = "fujifilm_provia_100f"
        recipe.scanFilm = true
        precondition(recipe.bypassesPrint)
        recipe.scanFilm = false
        precondition(!recipe.bypassesPrint, "Scan/print is an explicit route")
        precondition(EditRecipe().number("film_render.halation.halation_strength[0]") == 0.015)
        recipe.filmID = "kodak_gold_200"
        precondition(recipe.number("film_render.halation.halation_strength[0]") == 0.08)
        recipe.numbers["camera.exposure_compensation_ev"] = 0
        recipe.removeDefaultOverrides()
        precondition(recipe.numbers["camera.exposure_compensation_ev"] == nil)
        try checkParts()
        try checkFormula()
        try checkFormulaLink()
        print(
            "PASS: \(all.count) parameter components, physical UI bounds, stock routes, retained values, recipe round-trip, parts and formula files"
        )
    }

    /// A pasted part replaces that part and nothing else, whatever the target held before.
    static func checkParts() throws {
        typealias Part = EditRecipe.Part
        var source = EditRecipe()
        source.filmID = "kodak_gold_200"
        source.printID = "kodak_2393"
        source.look.mode = .lut
        source.look.first.id = String(repeating: "a", count: 64)
        source.tone.contrast = 1.2
        source.tone.exposureEV = 0.7
        source.tone.monochrome = true
        source.monochromeGrain = true
        source.mix = 0.5
        source.source = .init(exposureEV: 0.3, warmth: 12, tint: -4, saturation: 0.8)
        source.temperature = 4800
        source.numbers["film_render.grain.particle_area_um2"] = 0.8
        source.numbers["camera.exposure_compensation_ev"] = 1.5
        source.numbers["enlarger.y_filter_shift"] = 9
        source.numbers["enlarger.m_filter_shift"] = -6
        source.printExposureEV = 0.5
        source.flags["camera.auto_exposure"] = false
        source.choices["enlarger.illuminant"] = "x"
        var paper = PrintLayout()
        paper.paper = .eightByTen
        source.printLayout = paper
        source.filmEdgeSelection = FilmEdgeSelection()
        source.filmEdgeLayout = FilmEdgeLayout()
        source.geometry.rotateLeft()
        source.crop.setAspect(.cinemaScope, imageAspect: 1.5)

        var target = EditRecipe()
        target.filmID = "fujifilm_provia_100f"
        target.tone.exposureEV = -1
        target.tone.shadows = 0.4
        target.source.tint = 3
        target.temperature = 6100
        target.numbers["film_render.grain.particle_area_um2"] = 0.3
        target.numbers["film_render.halation.scatter_amount"] = 0.9  // Must not survive a new Look.
        target.numbers["enlarger.y_filter_shift"] = 2
        target.flags["film_render.grain.active"] = false
        target.geometry.rotateLeft()
        target.geometry.rotateLeft()
        target.crop.setAspect(.square, imageAspect: 1.5)

        precondition(target.taking([], from: source, rawTarget: true) == target, "No part changed the photo")

        let look = target.taking([.look], from: source, rawTarget: true)
        precondition(look.filmID == source.filmID && look.printID == source.printID && look.look == source.look)
        precondition(look.tone.contrast == 1.2 && look.tone.monochrome && look.tone.shadows == 0)
        precondition(look.tone.exposureEV == -1, "Look replaced the photo's exposure")
        precondition(look.source.saturation == 0.8 && look.source.tint == -4 && look.source.warmth == 0,
            "Look did not preserve source tint or leaked source warmth")
        precondition(look.temperature == 6100, "Look changed the RAW target's color temperature")
        precondition(look.numbers["film_render.grain.particle_area_um2"] == 0.8)
        precondition(look.numbers["film_render.halation.scatter_amount"] == nil, "The old look's override leaked")
        precondition(look.numbers["enlarger.y_filter_shift"] == 9 && look.numbers["enlarger.m_filter_shift"] == -6,
            "Look dropped the print balance adjustments")
        precondition(look.numbers["camera.exposure_compensation_ev"] == 1.5,
            "Look dropped film exposure compensation")
        precondition(abs(look.printExposureEV - 0.5) < 1e-12, "Look dropped print exposure")
        precondition(look.flags == source.flags && look.choices == source.choices)
        precondition(look.monochromeGrain && look.mix == 0.5)
        precondition(look.printLayout == nil && look.filmEdgeLayout == nil, "Look carried the Darkroom")
        precondition(look.crop == target.crop && look.geometry == target.geometry, "Look moved the framing")

        let exposure = target.taking([.exposure], from: source, rawTarget: true)
        precondition(exposure.filmID == target.filmID && exposure.look == target.look)
        precondition(exposure.tone.exposureEV == 0.7 && exposure.tone.shadows == 0.4)
        precondition(exposure.source.exposureEV == 0.3 && exposure.source.warmth == 12 && exposure.source.tint == 3,
            "Exposure did not carry warmth/exposure or overwrote Look tint")
        precondition(exposure.source.saturation == 1, "Saturation belongs to the Look")
        precondition(exposure.temperature == 4800)
        precondition(target.taking([.exposure], from: source, rawTarget: false).temperature == 6100,
            "A RAW white balance reached a rendered photo")
        var autoRAWSource = EditRecipe()
        autoRAWSource.tone.exposureEV = 0.4
        precondition(target.taking([.exposure], from: autoRAWSource, rawTarget: true).temperature == nil,
            "Auto RAW source exposure did not reset target RAW temperature to Auto WB")
        precondition(target.taking([.look], from: autoRAWSource, rawTarget: true).temperature == 6100,
            "Look-only changed the RAW target's color temperature")
        precondition(exposure.numbers["camera.exposure_compensation_ev"] == nil)
        precondition(exposure.numbers["enlarger.y_filter_shift"] == 2 && exposure.numbers["enlarger.m_filter_shift"] == nil)
        precondition(exposure.printExposureEV == 0)
        precondition(exposure.numbers["film_render.grain.particle_area_um2"] == 0.3)
        precondition(exposure.numbers["film_render.halation.scatter_amount"] == 0.9)
        precondition(exposure.flags == target.flags)

        let darkroom = target.taking([.darkroom], from: source, rawTarget: true)
        precondition(darkroom.printLayout == source.printLayout && darkroom.filmEdgeLayout == source.filmEdgeLayout)
        precondition(darkroom.filmEdgeSelection == source.filmEdgeSelection)
        precondition(darkroom.distress == source.distress)
        precondition(darkroom.processingRecipe == target.processingRecipe, "Darkroom changed the film render")
        precondition(darkroom.crop == target.crop && darkroom.geometry == target.geometry)

        // Clean-print distress travels strictly inside Part.darkroom and cleans up default .clean overrides.
        var distressedTarget = target
        var cleanLeak = FilmEdgeDistress.cleanPrintFallback
        cleanLeak.applyCleanPrintPreset(.leaky)
        distressedTarget.distress = cleanLeak
        precondition(distressedTarget.has(.darkroom))
        let copiedDistress = target.taking([.darkroom], from: distressedTarget, rawTarget: true)
        precondition(copiedDistress.distress == cleanLeak)
        precondition(copiedDistress.processingRecipe == target.processingRecipe, "Clean-print distress altered film processing")
        let clearedDistress = distressedTarget.taking([.darkroom], from: EditRecipe(), rawTarget: true)
        precondition(clearedDistress.distress == nil)
        var defaultClean = EditRecipe()
        defaultClean.distress = FilmEdgeDistress.cleanPrintFallback
        defaultClean.removeDefaultOverrides()
        precondition(defaultClean.distress == nil)

        // Frame carries only portable centered aspect ratio, never geometry or off-center pan.
        let frameOnly = target.taking([.frame], from: source, rawTarget: true)
        precondition(frameOnly.crop == CropSelection(normalizedRect: CropSelection.fullImage, aspect: .cinemaScope, orientation: .automatic),
            "Frame did not transfer portable centered aspect ratio")
        precondition(frameOnly.geometry == target.geometry && frameOnly.filmID == target.filmID,
            "Frame altered geometry or film look")

        // All parts together are the source with portable Frame and the target's geometry.
        var expected = source
        expected.crop = source.crop.portableFrame
        expected.geometry = target.geometry
        expected.removeDefaultOverrides()
        precondition(target.taking(Set(Part.allCases), from: source, rawTarget: true) == expected)
        // The four parts are independent: any order gives the same result.
        let stepwise = target.taking([.darkroom], from: source, rawTarget: true)
            .taking([.exposure], from: source, rawTarget: true)
            .taking([.frame], from: source, rawTarget: true)
            .taking([.look], from: source, rawTarget: true)
        precondition(stepwise == expected, "Parts overlap")

        precondition(EditRecipe().has(.look) && !EditRecipe().has(.frame) && !EditRecipe().has(.exposure) && !EditRecipe().has(.darkroom))
        precondition(source.has(.frame) && source.has(.exposure) && source.has(.darkroom))
        var freeCropped = EditRecipe()
        freeCropped.crop.aspect = .free
        precondition(!freeCropped.has(.frame), "Freeform crop must not be treated as a portable Frame")
        var balanced = EditRecipe()
        balanced.numbers["enlarger.m_filter_shift"] = 4
        precondition(!balanced.has(.exposure) && balanced.taking([.look], from: balanced, rawTarget: true).numbers["enlarger.m_filter_shift"] == 4,
            "Print balance belongs to the Look")
        var warmed = EditRecipe()
        warmed.look.enabled = false
        warmed.source.warmth = 10
        precondition(!warmed.hasEditedLook && warmed.has(.exposure),
            "Warmth belongs to Exposure & WB")
        let clip = LookClip(source)
        precondition(clip.recipe.crop == source.crop.portableFrame && clip.recipe.geometry.isIdentity, "A clip kept non-portable framing")
        precondition(clip.parts == Part.allCases)
        precondition(clip.removingLUTs(source.look.identifiers).recipe.look.first.id == nil)

        // Orthogonal scoped resets: Crop, Editor Edits, and Darkroom Edits never interfere with each other.
        let imageSize = CGSize(width: 3000, height: 2000)
        var unedited = EditRecipe()
        unedited.look.enabled = false
        unedited.removeDefaultOverrides()
        var composite = source
        composite.geometry.straightenDegrees = 3.5
        var db = DateBackConfig()
        db.enabled = true
        composite.dateBack = db
        precondition(composite.canResetCrop(imageSize: imageSize))
        precondition(composite.hasActiveEditorEdits)
        precondition(composite.hasAnyDarkroomEdits)

        let cropReset = composite.resettingCrop(imageSize: imageSize)
        precondition(!cropReset.canResetCrop(imageSize: imageSize), "Reset Crop left crop/geometry dirty")
        precondition(cropReset.geometry.isIdentity)
        precondition(cropReset.hasActiveEditorEdits && cropReset.filmID == composite.filmID,
                     "Reset Crop altered Editor edits")
        precondition(cropReset.hasAnyDarkroomEdits && cropReset.printLayout == composite.printLayout
                     && cropReset.filmEdgeLayout == composite.filmEdgeLayout,
                     "Reset Crop altered Darkroom edits")

        let editorReset = composite.resettingEditorEdits(unedited: unedited, isRAW: true)
        precondition(!editorReset.hasActiveEditorEdits, "Reset Editor Edits left Editor edits active")
        precondition(editorReset.crop == composite.crop && editorReset.geometry == composite.geometry,
                     "Reset Editor Edits altered Crop/Geometry")
        precondition(editorReset.hasAnyDarkroomEdits && editorReset.printLayout == composite.printLayout
                     && editorReset.filmEdgeLayout == composite.filmEdgeLayout
                     && editorReset.dateBack == composite.dateBack,
                     "Reset Editor Edits altered Darkroom edits")

        let darkroomReset = composite.resettingDarkroomEdits(isRAW: true, imageSize: imageSize)
        precondition(!darkroomReset.hasAnyDarkroomEdits && darkroomReset.printLayout == nil
                     && darkroomReset.filmEdgeLayout == nil && darkroomReset.dateBack == nil,
                     "Reset Darkroom Edits left Darkroom edits active")
        precondition(darkroomReset.crop == composite.crop && darkroomReset.geometry == composite.geometry,
                     "Reset Darkroom Edits altered Crop/Geometry")
        precondition(darkroomReset.hasActiveEditorEdits && darkroomReset.filmID == composite.filmID
                     && darkroomReset.tone == composite.tone,
                     "Reset Darkroom Edits altered Editor edits")

        let allThreeReset = composite
            .resettingCrop(imageSize: imageSize)
            .resettingEditorEdits(unedited: unedited, isRAW: true)
            .resettingDarkroomEdits(isRAW: true, imageSize: imageSize)
        precondition(!allThreeReset.hasAnyMeaningfulEdits(imageSize: imageSize),
                     "All three orthogonal resets should return to unedited state")
    }

    /// A formula file keeps only its parts, reads back the same, and survives a newer writer.
    static func checkFormula() throws {
        let lut = String(repeating: "b", count: 64)
        var edit = EditRecipe()
        edit.filmID = "kodak_gold_200"
        edit.look.mode = .lut
        edit.look.first.id = lut
        edit.tone.exposureEV = 0.7
        edit.tone.contrast = 1.2
        edit.numbers["enlarger.y_filter_shift"] = 9
        edit.numbers["film_render.grain.particle_area_um2"] = 0.8
        var paper = PrintLayout()
        paper.paper = .fiveBySeven
        edit.printLayout = paper
        edit.geometry.rotateLeft()
        let references = [Formula.LUT(id: lut, name: "Warm", size: 33), Formula.LUT(id: String(repeating: "c", count: 64), name: "Unused", size: 17)]

        let formula = try Formula(name: "  Tungsten night ", note: " f/8 ", parts: [.look, .darkroom], from: edit, luts: references)
        precondition(formula.name == "Tungsten night" && formula.note == "f/8")
        precondition(formula.parts == [.look, .darkroom] && formula.unreadable.isEmpty)
        precondition(formula.recipe.tone.exposureEV == 0,
            "A part the author left out was written to the file")
        precondition(formula.recipe.numbers["enlarger.y_filter_shift"] == 9,
            "Print balance was dropped from Look")
        precondition(formula.recipe.tone.contrast == 1.2 && formula.recipe.printLayout == paper)
        precondition(formula.recipe.geometry.isIdentity, "A formula kept framing")
        precondition(formula.luts.map(\.name) == ["Warm"], "Only LUTs the look uses are listed")
        precondition(formula.missingLUTs(installed: []).map(\.name) == ["Warm"] && formula.missingLUTs(installed: [lut]).isEmpty)
        precondition((try? Formula(name: " ", parts: [.look], from: edit, luts: [])) == nil, "An empty name was accepted")
        // Film-speed-safe name conflict disambiguation (_1, _2, ...) and 80-character clamping.
        let u0 = try Formula.uniqueName("Kodak", existing: [])
        let u1 = try Formula.uniqueName("Kodak", existing: ["Kodak"])
        let u2 = try Formula.uniqueName("kodak", existing: ["Kodak", "Kodak_1"])
        let u3 = try Formula.uniqueName("Kodak_1", existing: ["Kodak", "Kodak_1"])
        let u4 = try Formula.uniqueName("Portra_400", existing: ["Portra_400"])
        let u5 = try Formula.uniqueName("Portra_400_1", existing: ["Portra_400", "Portra_400_1"])
        precondition(u0 == "Kodak" && u1 == "Kodak_1" && u2 == "kodak_2" && u3 == "Kodak_2"
            && u4 == "Portra_400_1" && u5 == "Portra_400_2")
        let longName = String(repeating: "A", count: 80)
        let longUnique = try Formula.uniqueName(longName, existing: [longName])
        precondition(longUnique.count == 80 && longUnique.hasSuffix("_1"))

        // Frame-only and Look+Frame formulae round-trip cleanly and degrade gracefully on unknown aspect.
        var framedEdit = edit
        framedEdit.crop.setAspect(.panorama135, imageAspect: 4.0 / 3.0)
        let frameOnlyFormula = try Formula(name: "XPan Gate", parts: [.frame], from: framedEdit, luts: references)
        precondition(frameOnlyFormula.parts == [.frame] && frameOnlyFormula.recipe.crop == CropSelection(aspect: .panorama135))
        let frameDecoded = try Formula(data: try frameOnlyFormula.data())
        precondition(frameDecoded == frameOnlyFormula)
        let lookAndFrame = try Formula(name: "Cine XPan", parts: [.look, .frame], from: framedEdit, luts: references)
        var futureFrameObj = try JSONSerialization.jsonObject(with: try lookAndFrame.data()) as! [String: Any]
        var futureFrameRecipe = futureFrameObj["recipe"] as! [String: Any]
        futureFrameRecipe["crop"] = ["aspect": "65mm · Future", "normalizedRect": [[0, 0], [1, 1]], "orientation": "automatic"]
        futureFrameObj["recipe"] = futureFrameRecipe
        let futureFrameDecoded = try Formula(data: try JSONSerialization.data(withJSONObject: futureFrameObj))
        precondition(futureFrameDecoded.parts == [.look] && futureFrameDecoded.unreadable == ["frame"],
            "Unknown future CropAspect should degrade only Frame to unreadable")

        let lookOnly = try Formula(name: "Look", parts: [.look], from: edit, luts: references)
        precondition(lookOnly.recipe.printLayout == nil && lookOnly.parts == [.look])
        let darkroomOnly = try Formula(name: "Border", parts: [.darkroom], from: edit, luts: references)
        precondition(darkroomOnly.luts.isEmpty && darkroomOnly.missingLUTs(installed: []).isEmpty)
        precondition(darkroomOnly.recipe.processingRecipe == EditRecipe().processingRecipe)

        // Switching to Spektrafilm with a dormant LUT id retained in the slot must not export any
        // LUT metadata or require that LUT when the formula is saved or shared.
        var filmWithDormantLUT = edit
        filmWithDormantLUT.look.enabled = true
        filmWithDormantLUT.look.mode = .spektrafilm
        precondition(filmWithDormantLUT.look.activeSlots.isEmpty && filmWithDormantLUT.look.activeIdentifiers.isEmpty)
        let filmDormantFormula = try Formula(name: "Spektrafilm", parts: [.look], from: filmWithDormantLUT, luts: references)
        precondition(filmDormantFormula.luts.isEmpty && filmDormantFormula.missingLUTs(installed: []).isEmpty)
        precondition(filmDormantFormula.recipe.look.first.id == nil && filmDormantFormula.recipe.look.second.id == nil)

        // Original mode must also ignore dormant LUTs and unedited tones.
        var originalWithDormant = filmWithDormantLUT
        originalWithDormant.look.enabled = false
        originalWithDormant.tone = EditRecipe.Tone()
        precondition(!originalWithDormant.hasEditedLook)
        let originalFormula = try Formula(name: "Original", parts: [.look], from: originalWithDormant, luts: references)
        precondition(originalFormula.luts.isEmpty && originalFormula.recipe.look.first.id == nil)

        // A 0-mix secondary LUT slot is inactive and excluded from LUT requirements.
        let secondLUT = String(repeating: "d", count: 64)
        var singleActiveLUT = edit
        singleActiveLUT.look.enabled = true
        singleActiveLUT.look.mode = .lut
        singleActiveLUT.look.first.mix = 0.8
        singleActiveLUT.look.second = .init(id: secondLUT, mix: 0)
        precondition(singleActiveLUT.look.activeIdentifiers == [lut])
        let activeFormula = try Formula(
            name: "Single LUT", parts: [.look], from: singleActiveLUT,
            luts: references + [Formula.LUT(id: secondLUT, name: "Muted", size: 17)])
        precondition(activeFormula.luts.map(\.id) == [lut] && activeFormula.recipe.look.second.id == nil)
        precondition(activeFormula.missingLUTs(installed: [lut]).isEmpty)

        // Extended S-curve values (±10 -> 0.30...1.70) survive sanitization and FormulaLink round-trip.
        for extreme in [0.30, 1.70] {
            var wide = EditRecipe()
            wide.tone.contrast = extreme
            let f = try Formula(name: "Extreme", parts: [.look], from: wide, luts: [])
            let back = try Formula(data: try FormulaLink.file(from: try FormulaLink.url(for: f.data()).absoluteString))
            precondition(abs(back.recipe.tone.contrast - extreme) < 1e-9, "S-curve contrast was clipped: \(back.recipe.tone.contrast)")
        }

        // Unedited RAW camera temperature matches neutralTemperature and is not treated as an exposure edit.
        var rawRecipe = EditRecipe()
        rawRecipe.temperature = 5200
        rawRecipe.tone.exposureEV = 1.1
        rawRecipe.source.tint = -8
        rawRecipe.numbers["camera.exposure_compensation_ev"] = 0.5
        rawRecipe.numbers["enlarger.y_filter_shift"] = 6
        precondition(rawRecipe.hasEditedLook, "Tint/film exposure edit must mark Look as edited")
        var rawLookCheck = EditRecipe()
        rawLookCheck.temperature = 5200
        precondition(!rawLookCheck.has(.exposure, neutralTemperature: 5200))
        precondition(rawLookCheck.has(.exposure, neutralTemperature: 6500))
        let rawLookOnly = try Formula(
            name: "RAW Look", parts: [.look], from: rawRecipe, luts: [], neutralTemperature: 5200)
        precondition(rawLookOnly.recipe.temperature == nil && rawLookOnly.recipe.tone.exposureEV == 0,
            "Formula Look kept exposure or RAW color temperature")
        precondition(rawLookOnly.recipe.source.tint == -8
            && rawLookOnly.recipe.numbers["camera.exposure_compensation_ev"] == 0.5
            && rawLookOnly.recipe.numbers["enlarger.y_filter_shift"] == 6,
            "Formula Look dropped source tint, film exposure, or print balance")
        var secondRAW = EditRecipe()
        secondRAW.temperature = 6400
        secondRAW.tone.exposureEV = -0.5
        let appliedToSecond = secondRAW.taking(Set(rawLookOnly.parts), from: rawLookOnly.recipe, rawTarget: true)
        precondition(
            appliedToSecond.temperature == 6400 && appliedToSecond.tone.exposureEV == -0.5
                && appliedToSecond.source.tint == -8
                && appliedToSecond.numbers["camera.exposure_compensation_ev"] == 0.5
                && appliedToSecond.numbers["enlarger.y_filter_shift"] == 6,
            "Applying Formula Look altered target RAW temperature/exposure or lost Look settings")
        let rawAutoWBWithExposure = try Formula(
            name: "RAW Auto WB + Exposure", parts: [.look, .exposure], from: rawRecipe, luts: [],
            neutralTemperature: 5200)
        precondition(rawAutoWBWithExposure.recipe.temperature == nil && rawAutoWBWithExposure.recipe.tone.exposureEV == 1.1,
            "Untouched RAW temperature was not kept as Auto WB (nil)")
        let appliedAutoToSecond = secondRAW.taking(
            Set(rawAutoWBWithExposure.parts), from: rawAutoWBWithExposure.recipe, rawTarget: true)
        precondition(appliedAutoToSecond.temperature == nil && appliedAutoToSecond.tone.exposureEV == 1.1,
            "Applying Formula with Auto RAW WB did not keep target RAW on Auto WB (nil)")

        let data = try formula.data()
        let read = try Formula(data: data)
        precondition(read == formula, "A formula file did not read back the same")

        // A newer SpektraCam: a later Darkroom version, a paper this build cannot name, a part and
        // fields it has never heard of. The Look still applies and nothing is lost on rename.
        var file = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var versions = file["parts"] as! [String: Any]
        versions["darkroom"] = 2
        versions["framing"] = 1
        file["parts"] = versions
        file["futureField"] = ["kept": true]
        var stored = file["recipe"] as! [String: Any]
        var layout = stored["printLayout"] as! [String: Any]
        layout["paper"] = "sixteenByTwenty"
        stored["printLayout"] = layout
        file["recipe"] = stored
        let newer = try JSONSerialization.data(withJSONObject: file)
        let partial = try Formula(data: newer)
        precondition(partial.parts == [.look] && partial.unreadable == ["darkroom", "framing"])
        precondition(partial.recipe.printLayout == nil && partial.recipe.tone.contrast == 1.2)
        versions["darkroom"] = 1
        file["parts"] = versions
        let unnamed = try Formula(data: JSONSerialization.data(withJSONObject: file))
        precondition(unnamed.parts == [.look] && unnamed.unreadable.contains("darkroom"),
            "An unknown paper made the whole formula unreadable")
        let renamed = try Formula.renaming(newer, name: "Renamed", note: "")
        let kept = try JSONSerialization.jsonObject(with: renamed) as! [String: Any]
        precondition(kept["name"] as? String == "Renamed" && (kept["futureField"] as? [String: Any])?["kept"] as? Bool == true)
        precondition(((kept["recipe"] as! [String: Any])["printLayout"] as! [String: Any])["paper"] as? String == "sixteenByTwenty",
            "Renaming stripped settings this build cannot read")
        precondition(!PrintLayout.Paper.asImage.isRotatable && !PrintLayout.Paper.square.isRotatable)
        for paper in [PrintLayout.Paper.square, .fourByFive, .elevenByFourteen, .a4] {
            if paper != .square { precondition(paper.isRotatable, "Paper \(paper) should be rotatable") }
            var paperRecipe = EditRecipe()
            var paperLayout = PrintLayout()
            paperLayout.paper = paper
            paperRecipe.printLayout = paperLayout
            let paperData = try Formula(name: "Paper \(paper.rawValue)", parts: [.darkroom], from: paperRecipe, luts: []).data()
            let decodedPaper = try Formula(data: paperData)
            precondition(decodedPaper.unreadable.isEmpty && decodedPaper.recipe.printLayout?.paper == paper,
                "Paper \(paper.rawValue) failed Formula round-trip")
        }
        let copy = try Formula.duplicating(data, name: "Copy")
        let duplicate = try Formula(data: copy.data)
        precondition(duplicate.id == copy.id && duplicate.id != formula.id && duplicate.recipe == formula.recipe)

        // Tagged v1.0 Formula files keep v1 part semantics: Exposure owns tint & film/print overrides.
        var v1Target = EditRecipe()
        v1Target.source.tint = 3
        v1Target.numbers["enlarger.y_filter_shift"] = 5
        v1Target.temperature = 6100
        let v1ExposureJSON = Data("""
        {
          "created": "2026-11-20T00:00:00Z",
          "format": 1,
          "id": "11111111-1111-1111-1111-111111111111",
          "luts": [],
          "name": "v1 Exposure Only",
          "note": "",
          "parts": { "exposure": 1 },
          "recipe": {
            "numbers": { "enlarger.y_filter_shift": 12 },
            "source": { "exposureEV": 0, "saturation": 1, "tint": -8, "warmth": 0 },
            "version": 5
          }
        }
        """.utf8)
        let v1Exposure = try Formula(data: v1ExposureJSON)
        precondition(v1Exposure.partVersions == [.exposure: 1])
        let appliedV1Exposure = v1Exposure.applied(to: v1Target, rawTarget: true)
        precondition(appliedV1Exposure.source.tint == -8 && appliedV1Exposure.numbers["enlarger.y_filter_shift"] == 12,
            "v1.0 Exposure-only formula lost tint or yellow-balance override")
        precondition(appliedV1Exposure.temperature == 6100,
            "v1.0 Exposure-only formula without saved temperature cleared target RAW temperature")
        let v1ExposureRoundTrip = try Formula(data: try v1Exposure.data())
        precondition(v1ExposureRoundTrip.partVersions == [.exposure: 1],
            "Re-encoding a v1.0 formula bumped its stored part version")

        let v1LookJSON = Data("""
        {
          "created": "2026-11-20T00:00:00Z",
          "format": 1,
          "id": "22222222-2222-2222-2222-222222222222",
          "luts": [],
          "name": "v1 Look Only",
          "note": "",
          "parts": { "look": 1 },
          "recipe": {
            "filmID": "fujifilm_c200",
            "version": 5
          }
        }
        """.utf8)
        let v1Look = try Formula(data: v1LookJSON)
        precondition(v1Look.partVersions == [.look: 1])
        let appliedV1Look = v1Look.applied(to: v1Target, rawTarget: true)
        precondition(appliedV1Look.source.tint == 3 && appliedV1Look.numbers["enlarger.y_filter_shift"] == 5
            && appliedV1Look.filmID == "fujifilm_c200",
            "v1.0 Look-only formula overwrote target tint or yellow-balance override")
        precondition(formula.partVersions == [.look: 2, .darkroom: 1],
            "Newly saved v1.1 formula did not record part versions")

        // Files are untrusted: unknown paths go, values are held to each control's limits.
        stored = (try JSONSerialization.jsonObject(with: data) as! [String: Any])["recipe"] as! [String: Any]
        stored["numbers"] = ["made.up": 4.0, "film_render.grain.particle_area_um2": -50.0, "enlarger.print_exposure": 1e300]
        stored["mix"] = 7.0
        var look = stored["look"] as! [String: Any]
        look["first"] = ["id": "../../etc", "mix": 1.0]
        stored["look"] = look
        file = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        file["recipe"] = stored
        let hostile = try Formula(data: JSONSerialization.data(withJSONObject: file))
        precondition(hostile.recipe.numbers["made.up"] == nil && hostile.recipe.mix == 1)
        precondition(hostile.recipe.look.first.id == nil, "A LUT id that is not a hash was kept")
        let area = ParameterDefinition.byPath["film_render.grain.particle_area_um2"]!
        precondition(hostile.recipe.number("film_render.grain.particle_area_um2") >= (area.minimum ?? -.infinity))
        precondition(hostile.recipe.number("enlarger.print_exposure").isFinite)
        // A shared copy may carry its LUT files; the kept copy never does.
        let cube = Data("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n".utf8)
        let carried = try Formula.attaching(data, luts: [(name: "Warm", cube: cube)])
        let found = Formula.attachments(in: carried)
        precondition(found.count == 1 && found[0].cube == cube && found[0].id == Formula.hash(cube))
        let readCarried = try Formula(data: carried, limit: Formula.sharedLimit)
        let keptFile = try Formula.strippingAttachments(carried)
        let readKept = try Formula(data: keptFile)
        precondition(readCarried == formula && readKept == formula && Formula.attachments(in: keptFile).isEmpty)
        let untouched = try Formula.strippingAttachments(data)
        precondition(untouched == data, "A file without LUTs was rewritten")
        var forged = try JSONSerialization.jsonObject(with: carried) as! [String: Any]
        forged["attachments"] = [["id": lut, "name": "Warm", "cube": String(decoding: cube, as: UTF8.self)]]
        let forgedData = try JSONSerialization.data(withJSONObject: forged)
        precondition(Formula.attachments(in: forgedData).isEmpty, "A LUT that does not match its id was accepted")
        let other = Formula.LUT(id: Formula.hash(cube), name: "Other", size: 2)
        let relinked = try Formula(data: Formula.replacingLUT(data, lut, with: other))
        precondition(relinked.recipe.look.first.id == other.id && relinked.luts == [other])
        precondition(relinked.recipe.tone.contrast == 1.2 && relinked.id == formula.id)
        file["format"] = 2
        do {
            _ = try Formula(data: JSONSerialization.data(withJSONObject: file))
            preconditionFailure("A newer file format was read as if it were known")
        } catch Formula.Failure.newer {}
        precondition((try? Formula(data: Data("{}".utf8))) == nil && (try? Formula(data: Data("no".utf8))) == nil)
    }

    /// A link carries the whole formula file, including what this build cannot read, and
    /// nothing that is not a formula link is taken for one.
    static func checkFormulaLink() throws {
        // Registry completeness: append-only wire tables must cover every catalog path, stock, and enum case.
        precondition(
            FormulaLink.wireParameters == ParameterDefinition.catalog.map(\.id),
            "FormulaLink.wireParameters drifted from ParameterDefinition.catalog")
        precondition(
            Set(FormulaLink.wireFilms) == Set(FilmStock.films.map(\.id)),
            "FormulaLink.wireFilms missing or extra film stock")
        precondition(
            Set(FormulaLink.wirePrints) == Set(FilmStock.prints.map(\.id)),
            "FormulaLink.wirePrints missing or extra print stock")
        for field in ParameterDefinition.catalog where field.defaultChoice != nil {
            precondition(
                FormulaLink.wireChoices[field.id] == field.options,
                "FormulaLink.wireChoices mismatch for \(field.id)")
        }
        precondition(Set(FormulaLink.wirePapers) == Set(PrintLayout.Paper.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireBlades) == Set(Easel.Kind.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireEdgeTypes) == Set(FilmEdgeType.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireEdgeFormats) == Set(FilmEdgeLayout.Format.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireFrames35) == Set(FilmEdgeLayout.Frame35.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireSourcePerforations) == Set(FilmEdgeLayout.SourcePerforations.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireRollFrames) == Set(FilmEdgeLayout.RollFrame.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireRollGates) == Set(FilmEdgeLayout.RollGate.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireLeakKinds) == Set(FilmEdgeDistress.LeakKind.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireLeakShapes) == Set(FilmEdgeDistress.LeakShape.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireDateStyles) == Set(DateBackConfig.Style.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireDateContents) == Set(DateBackConfig.ContentMode.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireDualArrangements) == Set(DateBackConfig.DualArrangement.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireLEDTones) == Set(DateBackConfig.LEDTone.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireCorners) == Set(DateBackConfig.Corner.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireVerticalHolds) == Set(DateBackConfig.VerticalHold.allCases.map(\.rawValue)))
        precondition(Set(FormulaLink.wireAutoboyPhrases) == Set(DateBackConfig.AutoboyPhrase.allCases.map(\.rawValue)))
        precondition(FormulaLink.wireCropAspects == CropAspect.allCases.map(\.rawValue),
            "FormulaLink.wireCropAspects drifted from CropAspect.allCases")

        func qrSide(_ text: String, level: String) -> Int? {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(text.utf8)
            filter.correctionLevel = level
            guard let img = filter.outputImage else { return nil }
            return Int(img.extent.width) - 2
        }

        var edit = EditRecipe()
        edit.filmID = "fujifilm_c200"
        edit.printID = "fujifilm_crystal_archive_typeii"
        edit.tone.contrast = 1.15
        edit.numbers["film_render.grain.particle_area_um2"] = 0.8
        edit.printLayout = PrintLayout.enlargerDefault
        edit.filmEdgeLayout = FilmEdgeLayout.newDefault()
        let formula = try Formula(name: "夜のタングステン / Tungsten", note: "f/8 · 1/60", parts: [.look, .darkroom], from: edit, luts: [])
        var object = try JSONSerialization.jsonObject(with: formula.data()) as! [String: Any]
        object["futureField"] = ["kept": [1, 2, 3]]
        let file = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])

        let link = try FormulaLink.url(for: file).absoluteString
        precondition(link.hasPrefix("https://runzeni.github.io/spektracam/f#2."), "Unexpected link: " + link.prefix(60))
        let base36Payload = link.dropFirst(FormulaLink.page.count + 3)
        precondition(
            base36Payload.allSatisfy { $0.isASCII && ($0.isNumber || ("A"..."Z").contains($0)) },
            "Packing v2 payload must be pure uppercase Base36 (0-9A-Z)")
        let stdSide = qrSide(link, level: "M") ?? 999
        precondition(stdSide <= 93, "Standard film-edge formula exceeded coarseSide: \(stdSide)")

        func read(_ text: String) -> Data? { try? FormulaLink.file(from: text) }
        let back = try FormulaLink.file(from: "  " + link + "\n")
        let (sent, received) = (try Formula(data: file), try Formula(data: back))
        precondition(sent == received && received.parts == [.look, .darkroom], "A link changed the formula")
        var kept = try JSONSerialization.jsonObject(with: file) as! [String: Any]
        let storedBefore = kept["recipe"] as! [String: Any]
        precondition(FormulaLink.framing.allSatisfy { storedBefore[$0] != nil }, "The stored file no longer names its framing")
        FormulaLink.stripNonPortableFraming(&kept)
        let same = try JSONSerialization.jsonObject(with: back) as! NSDictionary
        precondition(same == kept as NSDictionary, "A link dropped fields this build cannot read")

        // Look + Frame (135 Panorama) + Darkroom preserves crop over #2. link & QR.
        var framedEdit = edit
        framedEdit.crop.setAspect(.panorama135, imageAspect: 4.0 / 3.0)
        let framedFormula = try Formula(
            name: "XPan Strip", note: "Centered 36x13 gate", parts: [.look, .frame, .darkroom],
            from: framedEdit, luts: [])
        let framedFile = try framedFormula.data()
        let framedLink = try FormulaLink.url(for: framedFile).absoluteString
        let framedBack = try FormulaLink.file(from: framedLink)
        let framedDecoded = try Formula(data: framedBack)
        precondition(
            framedDecoded == framedFormula && framedDecoded.parts == [.look, .frame, .darkroom]
                && framedDecoded.recipe.crop.aspect == .panorama135,
            "Frame part did not round-trip over #2. link")
        var framedExpected = try JSONSerialization.jsonObject(with: framedFile) as! [String: Any]
        FormulaLink.stripNonPortableFraming(&framedExpected)
        let framedBackDict = try JSONSerialization.jsonObject(with: framedBack) as! NSDictionary
        precondition(
            framedBackDict == (framedExpected as NSDictionary),
            "Frame formula JSON diverged over #2. link")

        // Case-insensitive Base36 paste tolerance.
        let lowerBack = try FormulaLink.file(from: link.lowercased())
        let lowerDict = try JSONSerialization.jsonObject(with: lowerBack) as! NSDictionary
        precondition(
            lowerDict == kept as NSDictionary,
            "Lowercased v2 link did not decode identically")

        // Legacy #1. link backward compatibility.
        let compactV1 = try JSONSerialization.data(withJSONObject: kept, options: [.sortedKeys])
        let deflatedV1 = try (compactV1 as NSData).compressed(using: .zlib) as Data
        let b64V1 = deflatedV1.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let v1Link = FormulaLink.page + "#1." + b64V1
        let v1Back = try FormulaLink.file(from: v1Link)
        let v1Formula = try Formula(data: v1Back)
        let v1Dict = try JSONSerialization.jsonObject(with: v1Back) as! NSDictionary
        precondition(v1Formula == sent, "Legacy #1. link failed to decode")
        precondition(v1Dict == kept as NSDictionary)

        // The app's own scheme, and the page with a trailing slash or in another case.
        let direct = try FormulaLink.url(for: file, opensApp: true).absoluteString
        precondition(direct.hasPrefix("spektracam://f#2.") && read(direct) == back)
        let payload = String(link.dropFirst(FormulaLink.page.count))
        precondition(read("https://Runzeni.github.io/SpektraCam/f/" + payload) == back)
        precondition(read("https://runzeni.github.io/spektracam/f/index.html" + payload) == back)

        // LUT files never ride in a link.
        let cube = Data("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n".utf8)
        let carried = try FormulaLink.file(from: FormulaLink.url(for: Formula.attaching(file, luts: [(name: "Warm", cube: cube)])).absoluteString)
        precondition(Formula.attachments(in: carried).isEmpty && carried == back)

        precondition(FormulaLink.claims(link) && FormulaLink.claims(direct))
        for other in ["https://example.com/f" + payload, "https://runzeni.github.io/", "https://runzeni.github.io/other" + payload, "file:///tmp/a.rnformula", ""] {
            precondition(!FormulaLink.claims(other) && read(other) == nil, "Taken for a formula link: " + other)
        }
        for broken in ["#1.", "#1.!!!!", "#1.AAAA", "#2.", "#2.!!!!", "#2.A", "#2.ZZZZZZZZZZZ", "#abc", "#" + payload.dropFirst(4)] {
            precondition(read(FormulaLink.page + broken) == nil, "A broken link was read: " + broken)
        }
        do {
            _ = try FormulaLink.file(from: FormulaLink.page + "#3." + payload.dropFirst(3))
            preconditionFailure("A newer packing was read as if it were known")
        } catch Formula.Failure.newer {}
        precondition(read(FormulaLink.page + "#2." + String(repeating: "A", count: FormulaLink.limit)) == nil)

        // Torture test: all 132 catalog params (including ULP slider float & arbitrary Float64) + Dual LUT + Darkroom + DateBack.
        let lut1 = String(repeating: "a1b2c3d4", count: 8)
        let lut2 = String(repeating: "f0e1d2c3", count: 8)
        var torture = EditRecipe()
        torture.look.mode = .lut
        torture.look.first = .init(id: lut1, mix: 0.85)
        torture.look.second = .init(id: lut2, mix: 0.1 + 0.2)  // ULP float: 0.30000000000000004
        torture.look.effectsStockID = "kodak_portra_800"
        torture.tone.contrast = 1.14
        torture.tone.pivot = 0.42
        torture.tone.shadows = 0.35
        torture.tone.highlights = -0.45
        torture.tone.exposureEV = 0.33
        torture.source = .init(exposureEV: -0.25, warmth: 8.5, tint: -4.2, saturation: 1.08)
        torture.temperature = 4750
        for (i, field) in ParameterDefinition.catalog.enumerated() {
            if let d = field.defaultNumber {
                torture.numbers[field.id] = i == 0 ? (1.0 / 3.0) : (d + Double((i % 7) + 1) * field.step)
            } else if let b = field.defaultFlag {
                torture.flags[field.id] = !b
            } else if let c = field.defaultChoice, let alt = field.options.first(where: { $0 != c }) {
                torture.choices[field.id] = alt
            }
        }
        var pl = PrintLayout.enlargerDefault
        pl.handSet = true; pl.margin = 0.045; pl.easelSeed = 987654321
        torture.printLayout = pl
        var fe = FilmEdgeLayout.newDefault(seed: 123456789)
        fe.distress.apply(.leaky)
        fe.distress.dust = 0.27
        torture.filmEdgeLayout = fe
        torture.filmEdgeSelection = FilmEdgeSelection()
        var db = DateBackConfig()
        db.enabled = true; db.dualDateAndCaption = true; db.content = .kanjiYYMMDD
        db.autoboyPhrase = .seasonsGreeting; db.intensity = 0.35; db.scale = 1.12
        torture.dateBack = db
        let tortureFormula = try Formula(
            name: "Torture 132 · 极限测试",
            note: "All 132 catalog parameters modified simultaneously + Dual 3D LUTs + custom Darkroom distress + dual Date Back.",
            parts: [.look, .exposure, .darkroom],
            from: torture,
            luts: [
                .init(id: lut1, name: "Kodak 2383 Print D65", size: 65),
                .init(id: lut2, name: "Highlight Softness", size: 33),
            ])
        let tortureFile = try tortureFormula.data()
        let tortureLink = try FormulaLink.url(for: tortureFile).absoluteString
        let tortureBack = try FormulaLink.file(from: tortureLink)
        var tortureExpected = try JSONSerialization.jsonObject(with: tortureFile) as! [String: Any]
        FormulaLink.stripNonPortableFraming(&tortureExpected)
        let tortureBackDict = try JSONSerialization.jsonObject(with: tortureBack) as! [String: Any]
        if (tortureBackDict as NSDictionary) != (tortureExpected as NSDictionary) {
            for k in Set(tortureBackDict.keys).union(tortureExpected.keys).sorted() {
                let a = tortureBackDict[k] as AnyObject?
                let b = tortureExpected[k] as AnyObject?
                if !(a?.isEqual(b) ?? (b == nil)) {
                    print("DIFF root.\(k):")
                    if let da = a as? [String: Any], let db = b as? [String: Any] {
                        for rk in Set(da.keys).union(db.keys).sorted() {
                            let ra = da[rk] as AnyObject?, rb = db[rk] as AnyObject?
                            if !(ra?.isEqual(rb) ?? (rb == nil)) {
                                print("  recipe.\(rk):\n    got: \(String(describing: ra))\n    exp: \(String(describing: rb))")
                            }
                        }
                    } else {
                        print("  got: \(String(describing: a))\n  exp: \(String(describing: b))")
                    }
                }
            }
            preconditionFailure("132-parameter torture formula did not round-trip bit-exactly")
        }
        let tortureSideL = qrSide(tortureLink, level: "L") ?? 999
        let tortureSideM = qrSide(tortureLink, level: "M") ?? 999
        precondition(tortureSideL <= 125 && tortureSideM <= 125,
            "132-parameter torture QR exceeded maxSide (125): L=\(tortureSideL), M=\(tortureSideM)")

        // Unknown future paper enum & unknown part survive #2. round-trip.
        var futureObj = try JSONSerialization.jsonObject(with: formula.data()) as! [String: Any]
        var futureParts = futureObj["parts"] as! [String: Any]
        futureParts["framing"] = 1
        futureObj["parts"] = futureParts
        var futureRecipe = futureObj["recipe"] as! [String: Any]
        var futurePL = futureRecipe["printLayout"] as! [String: Any]
        futurePL["paper"] = "sixteenByTwenty"
        futureRecipe["printLayout"] = futurePL
        futureObj["recipe"] = futureRecipe
        let futureFile = try JSONSerialization.data(withJSONObject: futureObj, options: [.sortedKeys])
        let futureLink = try FormulaLink.url(for: futureFile).absoluteString
        let futureBack = try FormulaLink.file(from: futureLink)
        let futureDecoded = try Formula(data: futureBack)
        precondition(futureDecoded.parts == [.look] && futureDecoded.unreadable == ["darkroom", "framing"],
            "Future paper/part formula did not preserve partial compatibility over #2.")

        // Partial handcrafted v1.0 JSON round-trips losslessly.
        let v1Handcrafted = Data("""
        {
          "created": "2026-11-20T00:00:00Z",
          "format": 1,
          "id": "11111111-1111-1111-1111-111111111111",
          "luts": [],
          "name": "v1 Exposure Only",
          "note": "",
          "parts": { "exposure": 1 },
          "recipe": {
            "numbers": { "enlarger.y_filter_shift": 12 },
            "source": { "exposureEV": 0, "saturation": 1, "tint": -8, "warmth": 0 },
            "version": 5
          }
        }
        """.utf8)
        let v1HandcraftedLink = try FormulaLink.url(for: v1Handcrafted).absoluteString
        let v1HandcraftedBack = try FormulaLink.file(from: v1HandcraftedLink)
        let v1HandcraftedBackDict = try JSONSerialization.jsonObject(with: v1HandcraftedBack) as! NSDictionary
        let v1HandcraftedExpectedDict = try JSONSerialization.jsonObject(with: v1Handcrafted) as! NSDictionary
        precondition(
            v1HandcraftedBackDict == v1HandcraftedExpectedDict,
            "Partial handcrafted JSON did not round-trip identically")

        // Swift <-> Site/f/index.html JavaScriptCore parity verification.
        try checkWebDecoderParity(links: [
            ("cjk+futureField", link),
            ("framedXPan", framedLink),
            ("torture132", tortureLink),
            ("futurePaper+part", futureLink),
            ("v1Handcrafted", v1HandcraftedLink),
        ])

        print(
            "formula link #2: \(file.count) B file -> \(link.utf8.count) chars (QR M=\(stdSide)); "
                + "torture132 -> \(tortureLink.utf8.count) chars (QR L=\(tortureSideL), M=\(tortureSideM))"
        )
    }

    /// Evaluates Site/f/index.html's actual JS decoder inside JavaScriptCore to verify 1:1 registry
    /// and `.rnformula` JSON parity with Swift's `FormulaLink`.
    static func checkWebDecoderParity(links: [(String, String)]) throws {
        let htmlURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Site/f/index.html")
        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        guard let openTag = html.range(of: "<script>"),
            let closeTag = html.range(of: "</script>", range: openTag.upperBound..<html.endIndex)
        else { preconditionFailure("Could not locate <script> in Site/f/index.html") }
        let script = String(html[openTag.upperBound..<closeTag.lowerBound])

        let ctx = JSContext()!
        var jsError: String?
        ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS exception" }
        ctx.evaluateScript(script)
        precondition(jsError == nil, "Site/f/index.html script failed to evaluate: \(jsError ?? "")")

        func jsArray(_ name: String) -> [String] {
            let val = ctx.evaluateScript("JSON.stringify(\(name))")!.toString()!
            return (try! JSONSerialization.jsonObject(with: Data(val.utf8)) as! [String])
        }
        precondition(jsArray("WIRE_FILMS") == FormulaLink.wireFilms, "Site WIRE_FILMS mismatch")
        precondition(jsArray("WIRE_PRINTS") == FormulaLink.wirePrints, "Site WIRE_PRINTS mismatch")
        precondition(jsArray("WIRE_PARAMS") == FormulaLink.wireParameters, "Site WIRE_PARAMS mismatch")
        precondition(jsArray("WIRE_PAPERS") == FormulaLink.wirePapers, "Site WIRE_PAPERS mismatch")
        precondition(jsArray("WIRE_ORIENTATIONS") == FormulaLink.wireOrientations, "Site WIRE_ORIENTATIONS mismatch")
        precondition(jsArray("WIRE_BLADES") == FormulaLink.wireBlades, "Site WIRE_BLADES mismatch")
        precondition(jsArray("WIRE_EDGE_MODES") == FormulaLink.wireEdgeModes, "Site WIRE_EDGE_MODES mismatch")
        precondition(jsArray("WIRE_EDGE_TYPES") == FormulaLink.wireEdgeTypes, "Site WIRE_EDGE_TYPES mismatch")
        precondition(jsArray("WIRE_EDGE_FORMATS") == FormulaLink.wireEdgeFormats, "Site WIRE_EDGE_FORMATS mismatch")
        precondition(jsArray("WIRE_FRAMES35") == FormulaLink.wireFrames35, "Site WIRE_FRAMES35 mismatch")
        precondition(jsArray("WIRE_SOURCE_PERFORATIONS") == FormulaLink.wireSourcePerforations, "Site WIRE_SOURCE_PERFORATIONS mismatch")
        precondition(jsArray("WIRE_ROLL_FRAMES") == FormulaLink.wireRollFrames, "Site WIRE_ROLL_FRAMES mismatch")
        precondition(jsArray("WIRE_ROLL_GATES") == FormulaLink.wireRollGates, "Site WIRE_ROLL_GATES mismatch")
        precondition(jsArray("WIRE_LEAK_KINDS") == FormulaLink.wireLeakKinds, "Site WIRE_LEAK_KINDS mismatch")
        precondition(jsArray("WIRE_LEAK_SHAPES") == FormulaLink.wireLeakShapes, "Site WIRE_LEAK_SHAPES mismatch")
        precondition(jsArray("WIRE_DATE_STYLES") == FormulaLink.wireDateStyles, "Site WIRE_DATE_STYLES mismatch")
        precondition(jsArray("WIRE_DATE_CONTENTS") == FormulaLink.wireDateContents, "Site WIRE_DATE_CONTENTS mismatch")
        precondition(jsArray("WIRE_DUAL_ARRANGEMENTS") == FormulaLink.wireDualArrangements, "Site WIRE_DUAL_ARRANGEMENTS mismatch")
        precondition(jsArray("WIRE_LED_TONES") == FormulaLink.wireLEDTones, "Site WIRE_LED_TONES mismatch")
        precondition(jsArray("WIRE_CORNERS") == FormulaLink.wireCorners, "Site WIRE_CORNERS mismatch")
        precondition(jsArray("WIRE_VERTICAL_HOLDS") == FormulaLink.wireVerticalHolds, "Site WIRE_VERTICAL_HOLDS mismatch")
        precondition(jsArray("WIRE_AUTOBOY_PHRASES") == FormulaLink.wireAutoboyPhrases, "Site WIRE_AUTOBOY_PHRASES mismatch")
        precondition(jsArray("WIRE_CROP_ASPECTS") == FormulaLink.wireCropAspects, "Site WIRE_CROP_ASPECTS mismatch")
        let jsChoicesStr = ctx.evaluateScript("JSON.stringify(WIRE_CHOICES)")!.toString()!
        let jsChoices = try JSONSerialization.jsonObject(with: Data(jsChoicesStr.utf8)) as! [String: [String]]
        precondition(jsChoices == FormulaLink.wireChoices, "Site WIRE_CHOICES mismatch")

        for (label, link) in links {
            let swiftData = try FormulaLink.file(from: link)
            let swiftDict = try JSONSerialization.jsonObject(with: swiftData) as! NSDictionary
            let payload = String(link.split(separator: "#")[1].dropFirst(2))
            ctx.setObject(payload, forKeyedSubscript: "__payload" as NSString)
            let wireJSON = ctx.evaluateScript("JSON.stringify(Array.from(decodeBase36(__payload)))")!.toString()!
            precondition(jsError == nil, "JS decodeBase36 threw on \(label): \(jsError ?? "")")
            let wireInts = try JSONSerialization.jsonObject(with: Data(wireJSON.utf8)) as! [Int]
            let wireBytes = wireInts.map { UInt8($0) }
            let rawTLV: Data
            if wireBytes[0] == 0 {
                rawTLV = Data(wireBytes.dropFirst())
            } else {
                precondition(wireBytes[0] == 1, "Unexpected compression mode on \(label)")
                rawTLV = try (Data(wireBytes.dropFirst()) as NSData).decompressed(using: .zlib) as Data
            }
            ctx.setObject(rawTLV.map { Int($0) }, forKeyedSubscript: "__raw" as NSString)
            let decodedStr = ctx.evaluateScript("JSON.stringify(unpackV2(new Uint8Array(__raw)))")!.toString()!
            precondition(jsError == nil, "JS unpackV2 threw on \(label): \(jsError ?? "")")
            let jsDict = try JSONSerialization.jsonObject(with: Data(decodedStr.utf8)) as! NSDictionary
            precondition(jsDict == swiftDict, "Site/f/index.html JS output diverged from Swift on \(label)")
        }
    }
}
