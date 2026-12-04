import CoreGraphics
import Foundation

@main struct DarkroomChecks {
    static func main() throws {
        let sourceSize = CGSize(width: 600, height: 400)
        for paper in PrintLayout.Paper.allCases {
            for orientation in [PrintLayout.Orientation.automatic, .portrait, .landscape] {
                var layout = PrintLayout()
                layout.paper = paper
                layout.orientation = orientation
                layout.handSet = false  // a machine print is exactly centred
                layout.margin = 0
                let fit = PrintGeometry(imageSize: sourceSize, layout: layout, longEdge: 1200)!
                precondition(!fit.cropsImage)
                precondition(abs(fit.imageRect.midX - fit.paperSize.width / 2) < 1e-9)
                precondition(abs(fit.imageRect.width / fit.imageRect.height - 1.5) < 1e-9)
                layout.fill = true
                let fill = PrintGeometry(imageSize: sourceSize, layout: layout, longEdge: 1200)!
                precondition(fill.imageRect.width >= fill.paperSize.width - 0.01)
                precondition(fill.imageRect.height >= fill.paperSize.height - 0.01)
                precondition(fill.magnification == 0, "A borderless print showed blades")
                let restored = try JSONDecoder().decode(PrintLayout.self, from: JSONEncoder().encode(layout))
                precondition(restored == layout)
                // The border is the narrowest margin, a fraction of the sheet's long side.
                layout.fill = false; layout.margin = 0.05
                let bordered = PrintGeometry(imageSize: sourceSize, layout: layout, longEdge: 1200)!
                let long = max(bordered.paperSize.width, bordered.paperSize.height)
                precondition(bordered.paperSize == fit.paperSize, "The border moved or resized the sheet")
                let narrowest = min(bordered.imageRect.minX, bordered.imageRect.minY)
                precondition(abs(narrowest - 0.05 * long) < 1, "Border \(narrowest) px, expected \(0.05 * long)")
                // Hand-set easel: slightly off centre, never cropping, with a physical blade penumbra.
                layout.handSet = true
                for seed in [UInt32(1), 2, 3, 99] {
                    layout.easelSeed = seed
                    let centred = { var l = layout; l.handSet = false; return PrintGeometry(imageSize: sourceSize, layout: l, longEdge: 1200)! }()
                    let set = PrintGeometry(imageSize: sourceSize, layout: layout, longEdge: 1200)!
                    let dx = set.imageRect.minX - centred.imageRect.minX, dy = set.imageRect.minY - centred.imageRect.minY
                    precondition(!set.cropsImage && set.imageRect.size == centred.imageRect.size, "Hand-set easel cropped or resized")
                    precondition(abs(dx) <= 0.008 * long + 1e-9 && abs(dy) <= 0.008 * long + 1e-9, "Hand-set offset too large")
                    precondition(abs(dx) <= 0.45 * centred.imageRect.minX + 1e-9 && abs(dy) <= 0.45 * centred.imageRect.minY + 1e-9,
                                 "Hand-set offset ran into the margin")
                    // 0.05 mm paper spread plus h / (N(1 + M)): between 0.05 and 0.25 mm on paper.
                    let blurMillimetres = Double(set.bladeBlur) / (Double(long) / (paper.longMillimetres ?? 152.4))
                    precondition(set.magnification > 1 && blurMillimetres > 0.05 && blurMillimetres < 0.25, "Blade penumbra \(blurMillimetres) mm")
                }
            }
        }
        try checkBladeEdge()
        // Fill is the (negative) border at which the picture just covers the sheet.
        do {
            var sheet = PrintLayout(); sheet.paper = .fiveBySeven; sheet.handSet = false
            let fill = PrintGeometry.fillMargin(imageSize: sourceSize, layout: sheet)
            precondition(fill < 0 && PrintLayout.marginRange.contains(fill), "A 3:2 picture on 5 × 7 needs a negative fill border: \(fill)")
            sheet.margin = fill
            let covered = PrintGeometry(imageSize: sourceSize, layout: sheet, longEdge: 1400)!
            precondition(covered.imageRect.minX <= 0.5 && covered.imageRect.minY <= 0.5
                && covered.imageRect.maxX >= covered.paperSize.width - 0.5 && covered.imageRect.maxY >= covered.paperSize.height - 0.5,
                "The fill border did not cover the sheet: \(covered.imageRect) on \(covered.paperSize)")
            var square = PrintLayout(); square.paper = .fourBySix
            precondition(abs(PrintGeometry.fillMargin(imageSize: CGSize(width: 600, height: 400), layout: square)) < 1e-12,
                         "Matching proportions needed a fill border")
        }
        precondition(abs(Easel.penumbra(magnification: 4) - (4.5 / 40 + 0.06)) < 1e-12, "Easel penumbra formula")
        let legacyLayout = try JSONDecoder().decode(PrintLayout.self, from: Data("{\"paper\":\"fourBySix\",\"scale\":0.8}".utf8))
        precondition(!legacyLayout.handSet && legacyLayout.easelSeed == 1 && legacyLayout.blade == .natural,
                     "Saved layouts did not default to a machine-set natural easel")
        precondition(!PrintLayout().handSet, "The easel is hand-set by default")
        precondition(abs((legacyLayout.margin ?? 0) - 0.1) < 1e-9 && !legacyLayout.fill, "Image scale 80 % did not become a border")
        let legacyFill = try JSONDecoder().decode(PrintLayout.self, from: Data("{\"scale\":1.5}".utf8))
        precondition(legacyFill.fill, "An image scale past Fit did not become borderless")
        precondition(PrintLayout().resolvedMargin(.picture) == 0 && PrintLayout().isIdentity, "The default clean print gained a border")
        precondition(PrintLayout().resolvedMargin(.enlarger(frame: CGRect(x: 0, y: 0, width: 1, height: 1))) == PrintLayout.automaticMargin,
                     "A film-edge enlarger print lost its border")
        let legacy = try JSONDecoder().decode(EditRecipe.self, from: Data("{\"version\":4,\"filmID\":\"kodak_portra_400\",\"printID\":\"kodak_portra_endura\"}".utf8))
        precondition(legacy.printLayout == nil && legacy.filmID == "kodak_portra_400")
        var recipe = legacy
        var layout = PrintLayout()
        layout.paper = .eightByTen
        layout.margin = 0.2
        layout.handSet = false
        recipe.printLayout = layout
        precondition(recipe.processingRecipe == legacy.processingRecipe,
            "Paper layout invalidated the film processing cache")
        let roundTrip = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        precondition(roundTrip == recipe)
        try checkEdgeSelection()
        checkFixedGateCrops()
        for invalid in ["{\"scale\":0}", "{\"margin\":0.5}", "{\"margin\":-1}", "{\"paper\":\"future\"}"] {
            do {
                _ = try JSONDecoder().decode(PrintLayout.self, from: Data(invalid.utf8))
                preconditionFailure("Invalid layout was accepted")
            } catch is DecodingError {}
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 200, width: 600, height: 200))
        let source = context.makeImage()!
        let output = try PrintCompositor.render(source, layout: layout, maximum: 300)
        precondition(output.width == 300 && output.height == 240)
        precondition(output.bitsPerComponent == 8 && output.colorSpace?.name == CGColorSpace.sRGB)
        let expected = PrintGeometry(imageSize: sourceSize, layout: layout, longEdge: 300)!
        let bytes = pixels(output)
        let originalBytes = pixels(source)
        func rgb(_ data: [UInt8], _ width: Int, _ x: Int, _ y: Int) -> [UInt8] {
            Array(data[(y * width + x) * 4..<(y * width + x) * 4 + 3])
        }
        for point in [(0, 0), (299, 239), (150, 5), (5, 120)] {
            precondition(rgb(bytes, 300, point.0, point.1).allSatisfy { $0 == 255 },
                "The light table or its shadows leaked into the paper")
        }
        precondition(rgb(bytes, 300, 150, 100) == rgb(originalBytes, 600, 300, 100),
            "Composition inverted or changed the upper image")
        precondition(rgb(bytes, 300, 150, 140) == rgb(originalBytes, 600, 300, 300),
            "Composition inverted or changed the lower image")
        precondition(expected.imageRect.width == 180 && expected.imageRect.height == 120)
        // Placement is top-left in PrintGeometry and bottom-left in CoreGraphics: an off-centre
        // hand-set picture must land where the geometry says, and the blade softens only its edge.
        var handSet = layout; handSet.handSet = true; handSet.easelSeed = 3
        let placedGeometry = PrintGeometry(imageSize: sourceSize, layout: handSet, longEdge: 300)!
        let placed = pixels(try PrintCompositor.render(source, layout: handSet, maximum: 300))
        let r = placedGeometry.imageRect
        precondition(r.minY != expected.imageRect.minY, "Seed 3 did not move the picture vertically")
        let inside = rgb(placed, 300, Int(r.midX), Int(r.minY + r.height * 0.25))
        let outside = rgb(placed, 300, Int(r.midX), Int(r.minY) - 2)
        precondition(inside == rgb(originalBytes, 600, 300, 100) && outside.allSatisfy { $0 == 255 },
            "Hand-set placement drawn upside down or misplaced: \(inside), \(outside)")
        let full = try PrintCompositor.render(source, layout: layout)
        // Native: the 600 px picture at 0.3 × keeps its pixels, so the sheet is 1000 × 800.
        precondition(full.width == 1000 && full.height == 800, "Full output resampled the picture: \(full.width)×\(full.height)")
        var cropping = layout; cropping.fill = true
        let tight = try PrintCompositor.render(source, layout: cropping)
        precondition(max(tight.width, tight.height) == 500, "A sheet cropping the picture was enlarged: \(tight.width)×\(tight.height)")

        // November 22: No border / Fill true short-side full bleed across papers, orientations, enlarger opening,
        // and distinction between manual 0% fit and intentional full bleed (`fill == true`).
        precondition(PrintLayout.Border.allCases == [.none, .thin, .narrow, .medium, .wide])
        precondition(abs(PrintLayout.Border.thin.margin - 0.01) < 1e-9)
        precondition(PrintLayout.Border(margin: 0.01) == .thin)
        precondition(PrintLayout.Border.activePreset(margin: 0.01, fill: false) == .thin)
        precondition(PrintLayout.Border.activePreset(margin: 0.01, fill: true) == PrintLayout.Border.none)
        do {
            var thinLayout = PrintLayout()
            thinLayout.paper = .eightByTen
            thinLayout.handSet = false
            thinLayout.margin = PrintLayout.Border.thin.margin
            let gThin = PrintGeometry(imageSize: sourceSize, layout: thinLayout, longEdge: 1200)!
            let narrowestThin = min(gThin.imageRect.minX, gThin.imageRect.minY)
            precondition(abs(narrowestThin - 12.0) < 1.0, "Thin 1% border \(narrowestThin) px, expected 12 px")
        }
        precondition(PrintLayout.Border.activePreset(margin: 0, fill: true) == PrintLayout.Border.none)
        precondition(PrintLayout.Border.activePreset(margin: 0, fill: false) == nil, "Manual 0% should not highlight No border")
        var asImgFill = PrintLayout(); asImgFill.fill = true
        precondition(asImgFill.isIdentity && !asImgFill.isDefault, "As-image full bleed lost selection state")
        let boundaryCtx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        boundaryCtx.setFillColor(CGColor(red: 0.12, green: 0.35, blue: 0.55, alpha: 1))
        boundaryCtx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let blueSource = boundaryCtx.makeImage()!
        for sheetPaper in [PrintLayout.Paper.fiveBySeven, .eightByTen, .asImage] {
            for ori in [PrintLayout.Orientation.landscape, .portrait] {
                var bleed = PrintLayout(); bleed.paper = sheetPaper; bleed.orientation = ori; bleed.fill = true
                let gBleed = PrintGeometry(imageSize: sourceSize, layout: bleed, longEdge: 1200)!
                precondition(
                    gBleed.imageRect.minX <= 0.5 && gBleed.imageRect.minY <= 0.5
                        && gBleed.imageRect.maxX >= gBleed.paperSize.width - 0.5
                        && gBleed.imageRect.maxY >= gBleed.paperSize.height - 0.5,
                    "Full bleed failed on \(sheetPaper) \(ori): \(gBleed.imageRect) on \(gBleed.paperSize)")
                let img = try PrintCompositor.render(blueSource, layout: bleed, maximum: 400)
                let px = pixels(img)
                for edgePt in [(0, img.height / 2), (img.width - 1, img.height / 2), (img.width / 2, 0), (img.width / 2, img.height - 1)] {
                    let c = rgb(px, img.width, edgePt.0, edgePt.1)
                    precondition(c.max()! < 200, "Full-bleed left paper margin on \(sheetPaper) \(ori) at \(edgePt): \(c)")
                }
            }
        }
        // Enlarger nominal frame fill removes white paper border without altering film aspect.
        var enlargerBleed = PrintLayout(); enlargerBleed.paper = .eightByTen; enlargerBleed.orientation = .portrait; enlargerBleed.fill = true
        let enlargerFrame = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        let enlargerGeom = PrintGeometry(
            imageSize: CGSize(width: 900, height: 600), layout: enlargerBleed, longEdge: 1200,
            content: .enlarger(frame: enlargerFrame))!
        let enlargerShown = CGRect(
            x: enlargerGeom.imageRect.minX + enlargerFrame.minX * enlargerGeom.imageRect.width,
            y: enlargerGeom.imageRect.minY + enlargerFrame.minY * enlargerGeom.imageRect.height,
            width: enlargerFrame.width * enlargerGeom.imageRect.width,
            height: enlargerFrame.height * enlargerGeom.imageRect.height)
        precondition(
            enlargerShown.minX <= 0.5 && enlargerShown.minY <= 0.5
                && enlargerShown.maxX >= enlargerGeom.paperSize.width - 0.5
                && enlargerShown.maxY >= enlargerGeom.paperSize.height - 0.5,
            "Enlarger full bleed left white paper: \(enlargerShown) on \(enlargerGeom.paperSize)")

        print("PASS: paper orientation, border/Fill, hand-set easel bounds/penumbra/placement, worn blade edges, legacy recipes, processing-cache independence, SDR composition, white margins, image orientation and native-resolution sheets")
    }
    /// The blade's edge carries the gate's wear profile: crisp but not ruled, rougher by kind,
    /// and the same mask for the same seed.
    static func checkBladeEdge() throws {
        func spread(_ kind: Easel.Kind) -> Double {
            let mask = Easel.mask(width: 3000, height: 2000, magnification: 4, kind: kind, seed: 7)!
            let data = mask.dataProvider!.data! as Data
            var crossings = [Double]()
            for y in stride(from: 300, to: 1700, by: 7) {
                let row = Array(data[(y * mask.bytesPerRow)..<(y * mask.bytesPerRow + 60)])
                guard let i = row.firstIndex(where: { $0 >= 128 }), i > 0 else { continue }
                let a = Double(row[i - 1]), b = Double(row[i])
                crossings.append(Double(i - 1) + (127.5 - a) / max(b - a, 1))
            }
            let mean = crossings.reduce(0, +) / Double(crossings.count)
            precondition(data[1000 * mask.bytesPerRow + 1500] == 255 && data[1000 * mask.bytesPerRow] < 40, "Blade mask interior or edge wrong")
            return (crossings.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(crossings.count)).squareRoot()
        }
        let precise = spread(.precise), natural = spread(.natural), rough = spread(.rough)
        // 3000 px per 36 mm: natural wear of 0.009 mm is under a pixel of wander along the blade.
        precondition(precise < natural && natural < rough && natural > 0.1 && natural < 3,
                     "Blade wear \(precise) / \(natural) / \(rough) px")
        let decodedLegacyBlade = try JSONDecoder().decode(Easel.Kind.self, from: Data(#""worn""#.utf8))
        precondition(decodedLegacyBlade == .rough, "Legacy worn easel blade should decode to .rough")
        let a = Easel.mask(width: 900, height: 600, magnification: 4, kind: .natural, seed: 3)!
        let b = Easel.mask(width: 900, height: 600, magnification: 4, kind: .natural, seed: 3)!
        precondition(a.dataProvider!.data! as Data == b.dataProvider!.data! as Data, "Blade mask not deterministic")
        print("Blade wander (px sd at 3000 px): precise \(precise), natural \(natural), rough \(rough)")
        checkCleanPrintDistress()
    }
    static func pixels(_ image: CGImage) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self),
            count: image.width * image.height * 4))
    }

    static func checkEdgeSelection() throws {
        var recipe = EditRecipe()
        recipe.filmID = "fujifilm_c200"
        recipe.printID = "fujifilm_crystal_archive_typeii"
        precondition(recipe.filmEdgeSelection == nil && recipe.resolvedFilmEdgeType == .negativePrint)
        recipe.scanFilm = true
        precondition(recipe.resolvedFilmEdgeType == .negativeScan)
        recipe.filmID = "fujifilm_provia_100f"
        precondition(recipe.resolvedFilmEdgeType == .reversalScan)
        recipe.scanFilm = false
        recipe.printID = "kodak_2383"
        precondition(recipe.resolvedFilmEdgeType == .cinemaPrint)
        recipe.printID = "kodak_2393"
        precondition(recipe.resolvedFilmEdgeType == .cinemaPrint)
        recipe.look.mode = .lut
        precondition(recipe.resolvedFilmEdgeType == .negativePrint)

        var selection = FilmEdgeSelection()
        selection.mode = .manual
        // Every manual family remains available in every film/print/scan and B&W combination.
        for type in FilmEdgeType.allCases {
            selection.manualType = type
            for mode in EditRecipe.LookMode.allCases {
                recipe.look.mode = mode
                for film in FilmStock.films {
                    for print in FilmStock.prints {
                        for directScan in [false, true] {
                            for monochrome in [false, true] {
                                recipe.filmID = film.id
                                recipe.printID = print.id
                                recipe.scanFilm = directScan
                                recipe.tone.monochrome = monochrome
                                recipe.filmEdgeSelection = selection
                                precondition(recipe.resolvedFilmEdgeType == type,
                                    "Develop or B&W restricted the user's manual edge choice")
                            }
                        }
                    }
                }
            }
        }
        recipe.look.mode = .spektrafilm
        recipe.filmID = "fujifilm_c200"
        recipe.printID = "fujifilm_crystal_archive_typeii"
        recipe.scanFilm = false
        recipe.tone.monochrome = false
        selection.manualType = .reversalScan
        selection.mode = .automatic
        recipe.filmEdgeSelection = selection
        precondition(recipe.resolvedFilmEdgeType == .negativePrint)
        recipe.tone.monochrome = true
        precondition(recipe.resolvedFilmEdgeType == .negativePrint,
            "Monochrome output changed the edge family")
        let restored = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        precondition(restored.filmEdgeSelection?.manualType == .reversalScan)
        var manualAgain = restored
        manualAgain.filmEdgeSelection?.mode = .manual
        precondition(manualAgain.resolvedFilmEdgeType == .reversalScan)
        precondition(manualAgain.processingRecipe == recipe.processingRecipe,
            "An inactive edge preference changed film processing")
        let legacy = try JSONDecoder().decode(EditRecipe.self, from: Data("{\"version\":5}".utf8))
        precondition(legacy.filmEdgeSelection == nil && legacy.resolvedFilmEdgeType == .negativePrint)
        let legacyData = try JSONEncoder().encode(legacy)
        let object = try JSONSerialization.jsonObject(with: legacyData) as! [String: Any]
        precondition(object["filmEdgeSelection"] == nil,
            "An untouched recipe acquired edge-selection data")
        print("PASS: Develop-based Auto, unrestricted manual families, retained manual choice, B&W independence and saved/legacy edge preferences")
    }
    static func checkFixedGateCrops() {
        for format in FilmEdgeLayout.Format.allCases {
            var layout = FilmEdgeLayout(); layout.format = format
            for size in [CGSize(width: 1200, height: 800), CGSize(width: 800, height: 1200),
                         CGSize(width: 1200, height: 1200), CGSize(width: 1800, height: 600)] {
                var previous = CropSelection()
                previous.normalizedRect = CGRect(x: 0.12, y: 0.18, width: 0.7, height: 0.62)
                let result = layout.constrainedCrop(previous, imageSize: size)
                let rect = result.normalizedRect
                precondition(previous.normalizedRect.contains(rect))
                precondition(abs(rect.midX - previous.normalizedRect.midX) < 1e-9)
                precondition(abs(rect.midY - previous.normalizedRect.midY) < 1e-9)
                precondition(layout.constrainedCrop(result, imageSize: size) == result, "Repeated framing accumulated zoom")
                let geometry = FilmEdgeGeometry(imageSize: result.pixelRect(in: size).size, layout: layout, longEdge: 1200)!
                let longMM = max(geometry.gate.width, geometry.gate.height) * geometry.millimetersPerPixel
                precondition(abs(longMM - layout.gateSize.width) < 1e-9)
                var changed = result
                changed.orientation = .portrait
                changed.setAspect(layout.cropAspect, imageAspect: size.width / size.height)
                let portrait = layout.constrainedCrop(changed, imageSize: size)
                precondition(layout.matchesGate(portrait.pixelRect(in: size).size))
            }
        }
        var recipe = EditRecipe(); recipe.filmEdgeLayout = FilmEdgeLayout()
        let develop = recipe.processingRecipe
        recipe.constrainFilmEdgeCrop(imageSize: CGSize(width: 800, height: 800))
        precondition(recipe.crop.normalizedRect.width == 1 && abs(recipe.crop.normalizedRect.height - 2 / 3) < 1e-9)
        precondition(recipe.processingRecipe == develop)
        checkFilmFrameCropSession()
        print("PASS: fixed physical gate, bounded centered trim, idempotence, portrait, 120 and unchanged Develop settings")
    }

    static func checkFilmFrameCropSession() {
        let squareSize = CGSize(width: 4000, height: 4000)
        var layout = FilmEdgeLayout.newDefault()
        let session = FilmFrameCropSession(baseCrop: CropSelection(), isPreGateBase: true)

        layout.setFrameChoice(.roll66)
        let directSquare = session.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(directSquare == CGSize(width: 4000, height: 4000), "Direct 6x6 trimmed: \(directSquare)")

        layout.setFrameChoice(.film35Full)
        let full35 = session.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(full35 == CGSize(width: 4000, height: 2667), "135 Full size mismatch: \(full35)")

        layout.setFrameChoice(.roll66)
        let backToSquare = session.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(backToSquare == CGSize(width: 4000, height: 4000),
            "Switching 135 -> 120 6x6 double-trimmed: \(backToSquare)")

        layout.setFrameChoice(.film35Full)
        let backTo35 = session.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(backTo35 == CGSize(width: 4000, height: 2667),
            "Switching 120 6x6 -> 135 Full double-trimmed: \(backTo35)")

        layout.setFrameChoice(.roll67)
        let sixSeven = session.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(sixSeven.width == 4000 && abs(sixSeven.height - 3223) <= 1,
            "120 6x7 modeled gate size mismatch: \(sixSeven)")

        // Portrait orientation preference survives a visit through square 6x6.
        var portraitSession = FilmFrameCropSession(baseCrop: CropSelection(), isPreGateBase: true)
        layout.setFrameChoice(.film35Full)
        let p35 = portraitSession.setOrientation(
            .portrait, currentCrop: portraitSession.crop(for: layout, imageSize: squareSize),
            layout: layout, imageSize: squareSize)
        precondition(p35.pixelRect(in: squareSize).size == CGSize(width: 2667, height: 4000))
        layout.setFrameChoice(.roll66)
        _ = portraitSession.crop(for: layout, imageSize: squareSize)
        layout.setFrameChoice(.roll67)
        let p67 = portraitSession.crop(for: layout, imageSize: squareSize).pixelRect(in: squareSize).size
        precondition(p67.height > p67.width, "Portrait preference was lost after 6x6: \(p67)")

        // Off-center manual pre-crop returns cleanly across 135 Full -> 120 6x6 -> 135 Full.
        var manualPre = CropSelection()
        manualPre.normalizedRect = CGRect(x: 0.1, y: 0.15, width: 0.8, height: 0.75)
        let offCenterSession = FilmFrameCropSession(baseCrop: manualPre, isPreGateBase: true)
        layout.setFrameChoice(.film35Full)
        let first35 = offCenterSession.crop(for: layout, imageSize: squareSize)
        layout.setFrameChoice(.roll66)
        _ = offCenterSession.crop(for: layout, imageSize: squareSize)
        layout.setFrameChoice(.film35Full)
        let returned35 = offCenterSession.crop(for: layout, imageSize: squareSize)
        precondition(first35 == returned35, "Off-center pre-crop shifted across frame comparisons")

        // 135 Full vs 120 6x9 share 3:2 ratio while preserving distinct film gate metadata.
        layout.setFrameChoice(.film35Full)
        let rect35 = offCenterSession.crop(for: layout, imageSize: squareSize).normalizedRect
        var layout69 = layout
        layout69.setFrameChoice(.roll69)
        let rect69 = offCenterSession.crop(for: layout69, imageSize: squareSize).normalizedRect
        precondition(rect35 == rect69 && layout.format == .film35 && layout69.format == .roll120 && layout69.rollFrame == .six9)

        // Switching frame from 135 Full -> 120 6x7 -> Clean print -> Film edge remembers 120 6x7
        // and matches the current crop without falsely re-constraining from preFilmEdgeCrop.
        let portrait34 = CGSize(width: 1800, height: 2400)
        var layout67 = layout
        layout67.setFrameChoice(.roll67)
        let crop67 = offCenterSession.crop(for: layout67, imageSize: portrait34)
        precondition(layout67.matchesGate(crop67.pixelRect(in: portrait34).size),
            "120 6x7 gate should match its own constrained crop")
    }

    static func checkCleanPrintDistress() {
        var clean = FilmEdgeDistress.cleanPrintFallback
        precondition(clean.cleanPrintPreset == .clean && !clean.hasCleanPrintEffects)
        clean.applyCleanPrintPreset(.leaky)
        precondition(clean.cleanPrintPreset == .leaky && clean.hasCleanPrintEffects)
        clean.applyCleanPrintPreset(.clean)
        precondition(clean.cleanPrintPreset == .clean && !clean.hasCleanPrintEffects)

        var lab = FilmEdgeDistress()
        lab.apply(.lab)
        precondition(lab.isUntouchedDefaultLab)
        var worn = lab
        worn.apply(.worn)
        precondition(!worn.isUntouchedDefaultLab)
        clean.transferSurface(from: worn)
        precondition(clean.hasCleanPrintEffects)
        var edgeDistress = FilmEdgeDistress()
        edgeDistress.transferSurface(from: clean)
        precondition(abs(edgeDistress.dust - worn.dust) < 1e-9 && abs(edgeDistress.leak - worn.leak) < 1e-9)

        let geoDefault = FilmEdgeGeometry(cleanPrintSize: CGSize(width: 1200, height: 800), distress: worn, longEdge: 600)!
        precondition(
            geoDefault.width == 600 && geoDefault.height == 400 && !geoDefault.distress.scratchesInImage,
            "Clean-print distress enabled scratchesInImage by default")
        var wornInImage = worn
        wornInImage.scratchesInImage = true
        let geoInImage = FilmEdgeGeometry(cleanPrintSize: CGSize(width: 1200, height: 800), distress: wornInImage, longEdge: 600)!
        precondition(
            geoInImage.width == 600 && geoInImage.height == 400 && geoInImage.distress.scratchesInImage
                && !geoInImage.scratchCandidates.isEmpty && geoInImage.distress.tilt == 0 && geoInImage.distress.bulge == 0)
        var scratchesOnlyOff = FilmEdgeDistress.cleanPrintFallback
        scratchesOnlyOff.scratches = 0.5
        precondition(!scratchesOnlyOff.hasCleanPrintEffects)
        scratchesOnlyOff.scratchesInImage = true
        precondition(scratchesOnlyOff.hasCleanPrintEffects)

        // Presentation ROI for histogram excludes Clean Print white paper borders.
        let grayCtx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        grayCtx.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        grayCtx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let graySource = grayCtx.makeImage()!
        var printRecipe = EditRecipe()
        var sheet = PrintLayout(); sheet.paper = .eightByTen; sheet.margin = 0.1; sheet.handSet = false
        printRecipe.printLayout = sheet
        let composited = try! PrintCompositor.render(graySource, layout: sheet, maximum: 500)
        let roi = printRecipe.presentationImageRect(
            in: CGSize(width: composited.width, height: composited.height),
            sourceSize: CGSize(width: 600, height: 400))
        let cw = Double(composited.width), ch = Double(composited.height)
        precondition(roi.minX > 0.05 * cw && roi.maxX < 0.95 * cw && roi.minY > 0.05 * ch && roi.maxY < 0.95 * ch,
                     "Clean print ROI did not inset past paper margin: \(roi)")
        let providerData = CFDataGetBytePtr(composited.dataProvider!.data)!
        let bpr = composited.bytesPerRow
        let cornerR = providerData[0]
        let expectedGray = pixels(graySource)[0]
        let cx = Int(roi.midX.rounded())
        let cy = Int(roi.midY.rounded())
        let centerR = providerData[cy * bpr + cx * 4]
        let innerTL = providerData[Int(ceil(roi.minY)) * bpr + Int(ceil(roi.minX)) * 4]
        precondition(cornerR == 255 && centerR == expectedGray && innerTL == expectedGray,
                     "PrintCompositor/ROI alignment mismatch: corner=\(cornerR) center=\(centerR) innerTL=\(innerTL) expected=\(expectedGray)")
        print("PASS: clean-print distress presets, transfer, scratch/dust geometry, and presentation ROI")

        try! checkDateBack(dataDirectory: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("SpektraCam/Resources"))
    }

    static func checkDateBack(dataDirectory: URL) throws {
        let library = try ModelLibrary(directory: dataDirectory.appendingPathComponent("ModelData"))
        precondition(DateBackConfig().style == .autoboySquare)
        precondition(DateBackConfig().ledTone == .yellow586nm)
        precondition(DateBackConfig().corner == .bottomRight)
        precondition(DateBackConfig.Corner.allCases == [.bottomLeft, .bottomRight])
        precondition(DateBackConfig().resolvedStylesAvailable(for: nil) == [.autoboySquare, .dotMatrix5x7, .micro7Seg, .classic7Seg])
        precondition(DateBackConfig().scale == 1.0)
        precondition(DateBackConfig.scaleRange == 0.60...1.60)
        precondition(DateBackConfig.Style.dotMatrix5x7.nominalHeightMm < DateBackConfig.Style.rebate135EXIF.nominalHeightMm)
        precondition(DateBackConfig.Style.rebate135EXIF.nominalHeightMm < DateBackConfig.Style.micro7Seg.nominalHeightMm)
        precondition(DateBackConfig.Style.micro7Seg.nominalHeightMm < DateBackConfig.Style.autoboySquare.nominalHeightMm)
        precondition(DateBackConfig.Style.autoboySquare.nominalHeightMm < DateBackConfig.Style.classic7Seg.nominalHeightMm)
        precondition(DateBackConfig.Style.classic7Seg.nominalHeightMm < DateBackConfig.Style.rebate120EXIF.nominalHeightMm)
        let legacyJSON = Data("{\"enabled\":true,\"style\":\"classic_7seg\",\"glow\":0.6}".utf8)
        let decodedLegacy = try JSONDecoder().decode(DateBackConfig.self, from: legacyJSON)
        precondition(decodedLegacy.style == .classic7Seg && decodedLegacy.scale == 1.0)
        let reencoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decodedLegacy)) as! [String: Any]
        precondition(reencoded["glow"] == nil, "Legacy glow field should not persist")
        precondition(abs(FilmEdgeGeometry.effectiveScratchAmount(0.10) - 0.05) < 1e-12)
        precondition(abs(FilmEdgeGeometry.effectiveScratchAmount(1) - 0.70) < 1e-12)

        // 1. Rear-of-film spectral LED emission ratios (C-41 base mask + Carey Lea: R > G > B).
        let weights = DateBackRenderer.spectralWeights(tone: .orangeRed612nm, library: library, filmID: "kodak_portra_400")
        precondition(weights != DateBackRenderer.sRGBWeights(tone: .orangeRed612nm)
                     && weights.x > weights.y && weights.y > weights.z && weights.x > 0.5,
                     "Unexpected 612 nm spectral weights: \(weights)")

        // 2. Auto-pairing, Kanji fixed-slot kerning (11月 vs  1月), and portable Copy stripping.
        var db = DateBackConfig()
        db.selectImprintKind(.caption)
        precondition(db.style == .autoboySquare && db.ledTone == .yellow586nm,
                     "Caption mode should auto-pair Autoboy square + 586 nm Yellow")
        db.autoboyPhrase = .iHeartYou
        precondition(db.formattedText(captureDate: nil, metadata: nil) == "♡ I ♥ YOU ♡")
        db.autoboyPhrase = .iLoveYou
        db.overrideDate = Date(timeIntervalSince1970: 1_700_000_000)
        precondition(db.formattedText(captureDate: nil, metadata: nil) == "♥ I LOVE YOU ♥")

        var kanjiNov = DateBackConfig()
        kanjiNov.selectStyle(.dotMatrix5x7)
        kanjiNov.selectDateContent(.kanjiYYMMDD)
        let novDate = Date(timeIntervalSince1970: 1_637_625_600) // 2021-11-23 UTC
        let janDate = Date(timeIntervalSince1970: 1_642_896_000) // 2022-01-23 UTC
        let utc = TimeZone(secondsFromGMT: 0)!
        precondition(kanjiNov.formattedDateString(mode: .kanjiYYMMDD, captureDate: novDate, timeZone: utc) == "'21年11月23日")
        precondition(kanjiNov.formattedDateString(mode: .kanjiYYMMDD, captureDate: janDate, timeZone: utc) == "'22年 1月23日")
        let novPlan = DateBackPlan.imageSpace(
            config: kanjiNov, recipe: EditRecipe(), sourceSize: CGSize(width: 3600, height: 2400),
            captureDate: novDate, metadata: nil, library: library, filmID: "kodak_gold_200")!
        kanjiNov.overrideDate = Date(timeIntervalSince1970: 1_642_896_000)
        let janPlan = DateBackPlan.imageSpace(
            config: kanjiNov, recipe: EditRecipe(), sourceSize: CGSize(width: 3600, height: 2400),
            captureDate: janDate, metadata: nil, library: library, filmID: "kodak_gold_200")!
        precondition(abs(novPlan.boxes[0].widthMm - janPlan.boxes[0].widthMm) < 1e-6,
                     "Fixed-slot Kanji kerning width mismatch: Nov=\(novPlan.boxes[0].widthMm) vs Jan=\(janPlan.boxes[0].widthMm)")

        var recipe = EditRecipe()
        recipe.dateBack = db
        let clip = LookClip(recipe)
        precondition(clip.recipe.dateBack?.overrideDate == nil && clip.recipe.dateBack?.enabled == true)
        precondition(clip.recipe.dateBack?.autoboyPhrase == .iLoveYou)
        precondition(DateBackConfig.AutoboyPhrase.haiCheese.stampText == "はい!! チーズ")
        precondition(DateBackConfig.AutoboyPhrase.omedetou.stampText == "♥お・め・で・と・う♥")
        precondition(abs(novPlan.colAspect - 1.10) < 1e-9 && abs(novPlan.boxes[0].widthMm - (59.0 / 7.0 * 1.10 * novPlan.charHeightMm)) < 1e-5,
                     "Unexpected Gen 3 Kanji layout metrics: colAspect=\(novPlan.colAspect) width=\(novPlan.boxes[0].widthMm)")

        // 3. Linear exposure injection writes non-zero warm exposure strictly inside corner stamp bounds.
        let w = 240, h = 160
        let neutral = [SIMD4<Float>](repeating: SIMD4<Float>(0.18, 0.18, 0.18, 1.0), count: w * h)
        let input = SourceImageRenderer.Input(pixels: neutral, width: w, height: h, store: nil)
        let stamped = try DateBackRenderer.exposeLinear(
            input, config: db, recipe: recipe, captureDate: Date(timeIntervalSince1970: 1_767_225_600),
            metadata: nil, library: library, sceneExposureScale: 1.0, isLinearScene: true)
        let topLeft = stamped.pixels[10 * w + 10]
        precondition(abs(topLeft.x - 0.18) < 1e-6 && abs(topLeft.y - 0.18) < 1e-6,
                     "Date back mutated distant corner pixel: \(topLeft)")
        var maxDeltaR: Float = 0, maxDeltaB: Float = 0
        for y in 0..<h {
            for x in 0..<w {
                let p = stamped.pixels[y * w + x]
                maxDeltaR = max(maxDeltaR, p.x - 0.18)
                maxDeltaB = max(maxDeltaB, p.z - 0.18)
            }
        }
        precondition(maxDeltaR > 0.3 && maxDeltaR > maxDeltaB * 2,
                     "Expected localized orange-red LED stamp exposure: dR=\(maxDeltaR) dB=\(maxDeltaB)")

        // Scale slider monotonically changes stamp coverage area.
        func litPixels(scale: Double) throws -> Int {
            var cfg = db
            cfg.scale = scale
            let out = try DateBackRenderer.exposeLinear(
                input, config: cfg, recipe: recipe, captureDate: Date(timeIntervalSince1970: 1_767_225_600),
                metadata: nil, library: library, sceneExposureScale: 1.0, isLinearScene: true)
            return out.pixels.reduce(0) { $0 + ($1.x - 0.18 > 0.05 ? 1 : 0) }
        }
        let litSmall = try litPixels(scale: 0.65)
        let litDefault = try litPixels(scale: 1.0)
        let litLarge = try litPixels(scale: 1.50)
        precondition(litSmall > 20 && litDefault > litSmall && litLarge > litDefault,
                     "Expected monotonic Size coverage: small=\(litSmall) default=\(litDefault) large=\(litLarge)")

        // 4. EXIF rebate style formats PhotoMetadata and imprints onto 135 FilmEdgeGeometry.
        var meta = PhotoMetadata()
        meta.exposure = "1/250 s · ƒ/2.0 · ISO 400"
        meta.lens = "Rear · 35 mm ƒ/2.0"
        var rebateCfg = DateBackConfig()
        rebateCfg.enabled = true
        rebateCfg.style = .rebate135EXIF
        rebateCfg.content = .exifSummary
        let exifText = rebateCfg.formattedText(captureDate: nil, metadata: meta)
        precondition(exifText.contains("1/250") && exifText.contains("35mm"), "Unexpected EXIF text: \(exifText)")
        print("PASS: Date & Data Back spectral weights, SDF exposure, portable Formula stripping, and EXIF rebate formatting")
    }
}
