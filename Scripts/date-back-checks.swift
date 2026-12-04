import CoreGraphics
import Foundation
import ImageIO

/// Verifies Preview ↔ Export parity AND native Loupe / Zoom Detail tile parity across every
/// render route (Spektrafilm, Original, 3D LUT, Mix < 1, Clean Print + Distress, 135 & 120 Film Edge,
/// B&W, Negative Scan polarity, and Size scale).
@main struct DateBackChecks {
    static func pixels(_ image: CGImage) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self),
                                         count: image.width * image.height * 4))
    }

    static func peakDifference(_ a: CGImage, _ b: CGImage) -> Int {
        precondition(a.width == b.width && a.height == b.height,
                     "Size mismatch: \(a.width)x\(a.height) vs \(b.width)x\(b.height)")
        let lhs = pixels(a), rhs = pixels(b)
        var maximum = 0
        for i in lhs.indices where i % 4 != 3 {
            maximum = max(maximum, abs(Int(lhs[i]) - Int(rhs[i])))
        }
        return maximum
    }

    static func peakChromaDiff(_ image: CGImage) -> Int {
        let px = pixels(image)
        var maxDiff = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let d1 = abs(Int(px[i]) - Int(px[i + 1]))
            let d2 = abs(Int(px[i + 1]) - Int(px[i + 2]))
            let d3 = abs(Int(px[i]) - Int(px[i + 2]))
            maxDiff = max(maxDiff, max(d1, max(d2, d3)))
        }
        return maxDiff
    }

    static func signedDeltaStats(_ stamped: CGImage, against plain: CGImage) -> (bright: Int, dark: Int) {
        let a = pixels(stamped), b = pixels(plain)
        var maxBright = 0, maxDark = 0
        for i in a.indices where i % 4 != 3 {
            let d = Int(a[i]) - Int(b[i])
            if d > maxBright { maxBright = d }
            if -d > maxDark { maxDark = -d }
        }
        return (maxBright, maxDark)
    }

    static func timeMask() throws {
        for w in [720, 2160, 4032] {
            let h = w * 3 / 4
            let input = SourceImageRenderer.Input(pixels: Array(repeating: SIMD4<Float>(0.1, 0.1, 0.1, 1), count: w * h),
                                                   width: w, height: h)
            for style in [DateBackConfig.Style.micro7Seg, .dotMatrix5x7] {
                var config = DateBackConfig()
                config.enabled = true
                config.style = style
                config.content = style == .dotMatrix5x7 ? .autoboyCaption : .yyMMDD
                let date = Date(timeIntervalSince1970: 1_700_000_000)
                var samples = [Double]()
                for _ in 0..<4 {
                    let start = ProcessInfo.processInfo.systemUptime
                    let stamped = try DateBackRenderer.exposeLinear(input, config: config, recipe: EditRecipe(),
                        captureDate: date, metadata: nil, library: nil, sceneExposureScale: 1, isLinearScene: false)
                    samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                    precondition(stamped.pixels.count == w * h)
                }
                print("Mask + array copy ms, \(w)×\(h), \(style.rawValue), cold + three warm: \(samples)")
            }
        }
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = root.appendingPathComponent("SpektraCam/Resources/ModelData")
        if ProcessInfo.processInfo.environment["SPEKTRACAM_DATE_BENCHMARK"] == "1" {
            try timeMask()
        }
        let w = 1440, h = 960, maximum = 720
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.22, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let source = ctx.makeImage()!
        let encoded = NSMutableData()
        let dest = CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, source, nil)
        precondition(CGImageDestinationFinalize(dest))
        let resources = FilmRenderResources(directory: directory)
        let photoDate = Date(timeIntervalSince1970: 1_700_000_000)
        var metadata = PhotoMetadata()
        metadata.exposure = "1/250 s · ƒ/2.0 · ISO 400"
        metadata.lens = "Rear · 35 mm ƒ/2.0"
        let worker = PhotoRenderer(source: source, directory: directory, data: encoded as Data,
            previewMaximum: maximum, resources: resources, captureDate: photoDate, metadata: metadata)

        var stamp = DateBackConfig()
        stamp.enabled = true
        stamp.content = .autoboyCaption
        stamp.style = .dotMatrix5x7

        // 1. Preview ↔ Export parity across Original, LUT, Film, and partial Mix (0.5).
        for mode in ["Original", "LUT", "Film", "FilmMix50"] {
            var recipe = EditRecipe()
            recipe.look.enabled = mode != "Original"
            recipe.look.mode = mode == "LUT" ? .lut : .spektrafilm
            recipe.mix = mode == "FilmMix50" ? 0.5 : 1.0
            for flag in ["camera.auto_exposure", "film_render.grain.active", "print_render.glare.active",
                         "camera.diffusion_filter.active", "enlarger.diffusion_filter.active", "film_render.halation.active"] {
                recipe.flags[flag] = false
            }
            let plain = try await worker.renderPresentation(recipe, maximum: maximum)
            recipe.dateBack = stamp
            let preview = try await worker.renderPresentation(recipe, maximum: maximum)
            let exported = try await worker.export(recipe, size: .longEdge(maximum), format: .png, quality: 1)
            defer { try? FileManager.default.removeItem(at: exported.0) }
            let file = CGImageSourceCreateWithURL(exported.0 as CFURL, nil)!
            let saved = CGImageSourceCreateImageAtIndex(file, 0, nil)!
            let visible = peakDifference(plain, preview), savedDelta = peakDifference(plain, saved)
            let parity = peakDifference(preview, saved)
            print("\(mode): preview imprint \(visible), saved imprint \(savedDelta), preview/export peak \(parity)/255")
            precondition(visible > 32 && savedDelta > 32 && parity <= 2,
                         "The displayed imprint must survive PNG export in every Look mode (mode=\(mode))")
            recipe.dateBack = nil
            let restored = try await worker.renderPresentation(recipe, maximum: maximum)
            precondition(peakDifference(restored, plain) == 0)
            print("\(mode): stamp-off peak \(peakDifference(restored, plain))/255")
        }

        // 2. Native Loupe / Zoom Detail tile parity across all routes (nil fallback NO LONGER used for supported routes).
        func renderLoupeCanvas(_ r: EditRecipe) async throws -> CGImage {
            if r.filmEdgeLayout != nil {
                return try await worker.renderFilmEdge(r, maximum: nil)
            }
            if r.activeCleanPrintDistress != nil {
                return try await worker.renderDistressedPrint(r, maximum: nil)
            }
            return try await worker.renderPresentation(r, maximum: w)
        }

        func verifyDetailTile(
            label: String, recipe: EditRecipe, visible: CGRect, includeFinishing: Bool,
            checkBWMono: Bool = false, checkNegativePolarity: Bool = false
        ) async throws {
            let t0 = ProcessInfo.processInfo.systemUptime
            guard let tile = try await worker.renderDetail(
                recipe, visible: visible, longEdge: w, includeFinishing: includeFinishing)
            else {
                preconditionFailure("\(label): expected native Loupe/Zoom Detail tile, got nil")
            }
            let tileMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
            let full = try await renderLoupeCanvas(recipe)
            let cropRect = CGRect(
                x: Int((tile.rect.minX * Double(full.width)).rounded()),
                y: Int((tile.rect.minY * Double(full.height)).rounded()),
                width: tile.image.width, height: tile.image.height)
            guard let fullCropped = full.cropping(to: cropRect) else {
                preconditionFailure("\(label): failed to crop full image to \(cropRect) in \(full.width)x\(full.height)")
            }
            let tileParity = peakDifference(tile.image, fullCropped)
            var unstamped = recipe
            unstamped.dateBack = nil
            let plainFull = try await renderLoupeCanvas(unstamped)
            let plainCropped = plainFull.cropping(to: cropRect)!
            let tileSignal = peakDifference(tile.image, plainCropped)
            let presented = try await worker.renderPresentation(recipe, maximum: w)
            let export = try await worker.export(recipe, size: .longEdge(w), format: .png, quality: 1)
            defer { try? FileManager.default.removeItem(at: export.0) }
            let file = CGImageSourceCreateWithURL(export.0 as CFURL, nil)!
            let saved = CGImageSourceCreateImageAtIndex(file, 0, nil)!
            let exportParity = peakDifference(presented, saved)
            let maxParity = (recipe.scanFilm || recipe.resolvedFilmEdgeType == .negativeScan) ? 6 : 3
            print("\(label): tile \(tile.image.width)×\(tile.image.height) in \(String(format: "%.1f", tileMs)) ms, tile/full peak \(tileParity)/255, PNG peak \(exportParity)/255, imprint \(tileSignal)/255")
            precondition(tileParity <= maxParity && exportParity <= 2 && tileSignal > 25,
                         "\(label): tileParity=\(tileParity) exportParity=\(exportParity) tileSignal=\(tileSignal)")
            if checkBWMono {
                let chroma = peakChromaDiff(tile.image)
                precondition(chroma <= 1, "\(label): B&W rebate leaked color chroma=\(chroma)")
            }
            if checkNegativePolarity {
                let stats = signedDeltaStats(tile.image, against: plainCropped)
                precondition(stats.dark > stats.bright && stats.dark > 20,
                             "\(label): expected dark negative dye density on orange mask, got bright=\(stats.bright) dark=\(stats.dark)")
            }
        }

        func baseDeterministicRecipe(look: Bool = true, mode: EditRecipe.LookMode = .spektrafilm) -> EditRecipe {
            var r = EditRecipe()
            r.look.enabled = look
            r.look.mode = mode
            r.dateBack = stamp
            for flag in ["camera.auto_exposure", "film_render.grain.active", "print_render.glare.active",
                         "camera.diffusion_filter.active", "enlarger.diffusion_filter.active", "film_render.halation.active"] {
                r.flags[flag] = false
            }
            return r
        }

        let cornerVisible = CGRect(x: 0.65, y: 0.78, width: 0.33, height: 0.20)
        try await verifyDetailTile(
            label: "Photo Spektrafilm Loupe",
            recipe: baseDeterministicRecipe(look: true, mode: .spektrafilm),
            visible: cornerVisible, includeFinishing: false)
        try await verifyDetailTile(
            label: "Photo Original Loupe",
            recipe: baseDeterministicRecipe(look: false, mode: .spektrafilm),
            visible: cornerVisible, includeFinishing: false)
        try await verifyDetailTile(
            label: "Photo LUT (optical-free) Loupe",
            recipe: baseDeterministicRecipe(look: true, mode: .lut),
            visible: cornerVisible, includeFinishing: false)

        var distressRecipe = baseDeterministicRecipe(look: false, mode: .spektrafilm)
        var damage = FilmEdgeDistress()
        damage.dust = 0.4
        distressRecipe.distress = damage
        try await verifyDetailTile(
            label: "Clean Print + Distress Original Loupe",
            recipe: distressRecipe, visible: cornerVisible, includeFinishing: true)

        var edge135Caption = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        edge135Caption.filmEdgeLayout = FilmEdgeLayout.newDefault(seed: 1)
        try await verifyDetailTile(
            label: "135 Film Edge + In-Frame Caption Loupe",
            recipe: edge135Caption, visible: CGRect(x: 0.55, y: 0.68, width: 0.38, height: 0.28),
            includeFinishing: true)

        var edge135CaptionOriginal = edge135Caption
        edge135CaptionOriginal.look.enabled = false
        try await verifyDetailTile(
            label: "135 Composed Original + In-Frame Caption Loupe",
            recipe: edge135CaptionOriginal, visible: CGRect(x: 0.55, y: 0.68, width: 0.38, height: 0.28),
            includeFinishing: true)

        var edge135Rebate = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        edge135Rebate.filmEdgeLayout = FilmEdgeLayout.newDefault(seed: 1)
        edge135Rebate.dateBack = {
            var db = DateBackConfig()
            db.selectStyle(.rebate135EXIF)
            db.content = .exifSummary
            return db
        }()
        try await verifyDetailTile(
            label: "135 Rebate EXIF Loupe",
            recipe: edge135Rebate, visible: CGRect(x: 0.86, y: 0.18, width: 0.14, height: 0.64),
            includeFinishing: true)

        var edge135RebateBW = edge135Rebate
        edge135RebateBW.tone.monochrome = true
        try await verifyDetailTile(
            label: "135 Rebate EXIF B&W Loupe",
            recipe: edge135RebateBW, visible: CGRect(x: 0.86, y: 0.18, width: 0.14, height: 0.64),
            includeFinishing: true, checkBWMono: true)

        var edge135RebateNegScanMatched = edge135Rebate
        edge135RebateNegScanMatched.scanFilm = true
        try await verifyDetailTile(
            label: "135 Rebate EXIF Negative Scan (Matched) Loupe",
            recipe: edge135RebateNegScanMatched, visible: CGRect(x: 0.86, y: 0.18, width: 0.14, height: 0.64),
            includeFinishing: true, checkNegativePolarity: true)

        var edge135RebateNegScanComposed = edge135Rebate
        var negScanSelection = FilmEdgeSelection()
        negScanSelection.mode = .manual
        negScanSelection.manualType = .negativeScan
        edge135RebateNegScanComposed.filmEdgeSelection = negScanSelection
        try await verifyDetailTile(
            label: "135 Rebate EXIF Negative Scan (Composed Margin) Loupe",
            recipe: edge135RebateNegScanComposed, visible: CGRect(x: 0.968, y: 0.20, width: 0.032, height: 0.60),
            includeFinishing: true, checkNegativePolarity: true)

        var edge120_645 = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var layout645 = FilmEdgeLayout.newDefault(seed: 1)
        layout645.setFrameChoice(.roll645)
        edge120_645.filmEdgeLayout = layout645
        edge120_645.constrainFilmEdgeCrop(imageSize: CGSize(width: w, height: h))
        edge120_645.dateBack = {
            var db = DateBackConfig()
            db.selectStyle(.rebate120EXIF)
            db.content = .exifSummary
            return db
        }()
        try await verifyDetailTile(
            label: "120 6x4.5 Rebate EXIF Bottom Inter-Frame Loupe",
            recipe: edge120_645, visible: CGRect(x: 0.15, y: 0.88, width: 0.70, height: 0.12),
            includeFinishing: true)

        var edge120_67 = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var layout67 = FilmEdgeLayout.newDefault(seed: 1)
        layout67.setFrameChoice(.roll67)
        edge120_67.filmEdgeLayout = layout67
        edge120_67.constrainFilmEdgeCrop(imageSize: CGSize(width: w, height: h))
        edge120_67.dateBack = edge120_645.dateBack
        try await verifyDetailTile(
            label: "120 6x7 Rebate EXIF Right Inter-Frame Loupe",
            recipe: edge120_67, visible: CGRect(x: 0.88, y: 0.15, width: 0.12, height: 0.70),
            includeFinishing: true)

        // 3. Simultaneous Dual Imprint (Date Left + Caption Right): both Left & Right Loupe parity.
        var dualRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        dualRecipe.filmID = "kodak_gold_200"
        var dualDB = DateBackConfig()
        dualDB.selectStyle(.autoboySquare)
        dualDB.selectImprintKind(.dateAndCaption)
        dualDB.content = .kanjiYYMMDD
        dualDB.autoboyPhrase = .haiCheese
        dualDB.dualArrangement = .dateLeftCaptionRight
        dualRecipe.dateBack = dualDB
        try await verifyDetailTile(
            label: "Dual Imprint (Kanji Left + はい!! チーズ Right) Left Corner",
            recipe: dualRecipe, visible: CGRect(x: 0.02, y: 0.80, width: 0.36, height: 0.18),
            includeFinishing: false)
        try await verifyDetailTile(
            label: "Dual Imprint (Kanji Left + はい!! チーズ Right) Right Corner",
            recipe: dualRecipe, visible: CGRect(x: 0.62, y: 0.80, width: 0.36, height: 0.18),
            includeFinishing: false)

        // 4. Native 135 Panorama (36 x 13 mm) full-frame default (36 x 24 mm w/ bars) + optional crop + Scan rebate parity.
        let loadedLib = try await resources.load().0
        for isCropped in [false, true] {
            var panoRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
            panoRecipe.scanFilm = true
            var panoLayout = FilmEdgeLayout.newDefault(seed: 1)
            panoLayout.setFrameChoice(.film35Panorama)
            panoLayout.panoramaCropped = isCropped
            panoRecipe.filmEdgeLayout = panoLayout
            panoRecipe.constrainFilmEdgeCrop(imageSize: CGSize(width: w, height: h))
            var panoDB = DateBackConfig()
            panoDB.selectStyle(.autoboySquare)
            panoDB.selectImprintKind(.caption)
            panoDB.autoboyPhrase = .kawaii
            panoRecipe.dateBack = panoDB
            guard let panoGeo = FilmEdgeGeometry(
                imageSize: panoRecipe.crop.pixelRect(in: CGSize(width: w, height: h)).size,
                layout: panoRecipe.renderedFilmEdgeLayout!, longEdge: w),
                  let panoPlan = DateBackPlan.filmStrip(
                    config: panoDB, recipe: panoRecipe, geometry: panoGeo,
                    captureDate: photoDate, metadata: metadata,
                    library: loadedLib, filmID: "kodak_gold_200")
            else {
                preconditionFailure("Failed to construct 135 Panorama FilmEdgeGeometry / DateBackPlan (cropped=\(isCropped))")
            }
            precondition(abs(panoPlan.boxes[0].centerMm.y) < 6.5 - 0.5,
                         "135 Panorama date must be lifted inside 13 mm gate: y=\(panoPlan.boxes[0].centerMm.y)")
            if isCropped {
                precondition(panoGeo.width > panoGeo.height * 2,
                             "Expected cropped 36x13 panorama canvas, got \(panoGeo.width)x\(panoGeo.height)")
            } else {
                let ratio = Double(panoGeo.width) / Double(panoGeo.height)
                precondition(abs(ratio - 1.5) < 0.05,
                             "Expected default full-frame 3:2 canvas with panorama bars, got \(panoGeo.width)x\(panoGeo.height)")
            }
            let panoVisible = isCropped
                ? CGRect(x: 0.60, y: 0.68, width: 0.34, height: 0.26)
                : CGRect(x: 0.60, y: 0.54, width: 0.34, height: 0.24)
            try await verifyDetailTile(
                label: "135 Panorama (\(isCropped ? "Cropped 36x13" : "Full-Frame Default")) + Lifted かわいい!! Loupe",
                recipe: panoRecipe, visible: panoVisible, includeFinishing: true)
        }

        // 4b. Portrait physical camera kinematics (90 deg CCW grip-up) + 135 Half-Frame native portrait gate.
        let portraitSize = CGSize(width: 2400, height: 3600)
        var portRightDB = DateBackConfig()
        portRightDB.enabled = true
        portRightDB.corner = .bottomRight
        let portRightPlan = DateBackPlan.imageSpace(
            config: portRightDB, recipe: EditRecipe(), sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(portRightPlan.boxes[0].centerMm.x > 0 && portRightPlan.boxes[0].centerMm.y < 0,
                     "Portrait 90° CCW grip-up: landscape Bottom Right must sit in Upper-Right, got \(portRightPlan.boxes[0].centerMm)")
        precondition(abs(portRightPlan.axisX.y + 1.0) < 1e-6 && abs(portRightPlan.axisY.x - 1.0) < 1e-6,
                     "Portrait 90° CCW grip-up axes mismatch: axisX=\(portRightPlan.axisX) axisY=\(portRightPlan.axisY)")

        var portLeftDB = DateBackConfig()
        portLeftDB.enabled = true
        portLeftDB.corner = .bottomLeft
        let portLeftPlan = DateBackPlan.imageSpace(
            config: portLeftDB, recipe: EditRecipe(), sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(portLeftPlan.boxes[0].centerMm.x > 0 && portLeftPlan.boxes[0].centerMm.y > 0,
                     "Portrait 90° CCW grip-up: landscape Bottom Left must sit in Bottom-Right, got \(portLeftPlan.boxes[0].centerMm)")

        var portDualRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var portDualDB = DateBackConfig()
        portDualDB.selectImprintKind(.dateAndCaption)
        portDualDB.dualArrangement = .dateLeftCaptionRight
        portDualRecipe.dateBack = portDualDB
        let portDualPlan = DateBackPlan.imageSpace(
            config: portDualDB, recipe: portDualRecipe, sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(portDualPlan.boxes.count == 2
                     && portDualPlan.boxes[0].centerMm.y > 0
                     && portDualPlan.boxes[1].centerMm.y < 0,
                     "Portrait Dual Date Left + Caption Right must place Date Bottom-Right and Caption Upper-Right")

        // Portrait photo Loupe parity at Upper-Right corner.
        let pCtx = CGContext(data: nil, width: 960, height: 1440, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        pCtx.setFillColor(CGColor(gray: 0.22, alpha: 1))
        pCtx.fill(CGRect(x: 0, y: 0, width: 960, height: 1440))
        let pSource = pCtx.makeImage()!
        let pData = NSMutableData()
        let pDest = CGImageDestinationCreateWithData(pData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(pDest, pSource, nil)
        precondition(CGImageDestinationFinalize(pDest))
        let pWorker = PhotoRenderer(source: pSource, directory: directory, data: pData as Data,
            previewMaximum: 720, resources: resources, captureDate: photoDate, metadata: metadata)
        var pRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        pRecipe.dateBack = portRightDB
        let pTile = try await pWorker.renderDetail(
            pRecipe, visible: CGRect(x: 0.72, y: 0.02, width: 0.25, height: 0.34), longEdge: 1440, includeFinishing: false)!
        let pFull = try await pWorker.renderPresentation(pRecipe, maximum: 1440)
        var pPlainRecipe = pRecipe; pPlainRecipe.dateBack = nil
        let pPlain = try await pWorker.renderPresentation(pPlainRecipe, maximum: 1440)
        let pCropRect = CGRect(
            x: Int((pTile.rect.minX * Double(pFull.width)).rounded()),
            y: Int((pTile.rect.minY * Double(pFull.height)).rounded()),
            width: pTile.image.width, height: pTile.image.height)
        let pParity = peakDifference(pTile.image, pFull.cropping(to: pCropRect)!)
        let pSignal = peakDifference(pTile.image, pPlain.cropping(to: pCropRect)!)
        precondition(pParity <= 3 && pSignal > 25,
                     "Portrait Upper-Right Loupe parity failed: parity=\(pParity) signal=\(pSignal)")
        print("Portrait Upper-Right Loupe (960x1440): parity \(pParity)/255, signal \(pSignal)/255")

        // Portrait Grip Bottom (90 deg CW), Horizontal level, & legacy Codable vertical rotation compat.
        var gripBottomDB = DateBackConfig()
        gripBottomDB.enabled = true
        gripBottomDB.verticalHold = .gripBottom
        gripBottomDB.corner = .bottomRight
        let gripBottomRightPlan = DateBackPlan.imageSpace(
            config: gripBottomDB, recipe: EditRecipe(), sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(gripBottomRightPlan.boxes[0].centerMm.x < 0 && gripBottomRightPlan.boxes[0].centerMm.y > 0,
                     "Portrait 90° CW grip-bottom: landscape Bottom Right must sit in Lower-Left, got \(gripBottomRightPlan.boxes[0].centerMm)")
        let detCW = gripBottomRightPlan.axisX.x * gripBottomRightPlan.axisY.y - gripBottomRightPlan.axisX.y * gripBottomRightPlan.axisY.x
        precondition(abs(gripBottomRightPlan.axisX.y - 1.0) < 1e-6
                     && abs(gripBottomRightPlan.axisY.x + 1.0) < 1e-6
                     && abs(detCW - 1.0) < 1e-6,
                     "Portrait 90° CW grip-bottom axes mismatch: axisX=\(gripBottomRightPlan.axisX) axisY=\(gripBottomRightPlan.axisY)")

        gripBottomDB.corner = .bottomLeft
        let gripBottomLeftPlan = DateBackPlan.imageSpace(
            config: gripBottomDB, recipe: EditRecipe(), sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(gripBottomLeftPlan.boxes[0].centerMm.x < 0 && gripBottomLeftPlan.boxes[0].centerMm.y < 0,
                     "Portrait 90° CW grip-bottom: landscape Bottom Left must sit in Upper-Left, got \(gripBottomLeftPlan.boxes[0].centerMm)")

        var gripBottomDualDB = DateBackConfig()
        gripBottomDualDB.selectImprintKind(.dateAndCaption)
        gripBottomDualDB.verticalHold = .gripBottom
        gripBottomDualDB.dualArrangement = .dateLeftCaptionRight
        var gripBottomDualRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        gripBottomDualRecipe.dateBack = gripBottomDualDB
        let gripBottomDualPlan = DateBackPlan.imageSpace(
            config: gripBottomDualDB, recipe: gripBottomDualRecipe, sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(gripBottomDualPlan.boxes.count == 2
                     && gripBottomDualPlan.boxes[0].centerMm.x < 0 && gripBottomDualPlan.boxes[0].centerMm.y < 0
                     && gripBottomDualPlan.boxes[1].centerMm.x < 0 && gripBottomDualPlan.boxes[1].centerMm.y > 0,
                     "Portrait Grip Bottom Dual Date Left + Caption Right must place Date Upper-Left and Caption Lower-Left")

        var horizPortraitDB = DateBackConfig()
        horizPortraitDB.enabled = true
        horizPortraitDB.verticalHold = .horizontal
        let horizPortraitPlan = DateBackPlan.imageSpace(
            config: horizPortraitDB, recipe: EditRecipe(), sourceSize: portraitSize,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(abs(horizPortraitPlan.axisX.x - 1.0) < 1e-6
                     && abs(horizPortraitPlan.axisY.y - 1.0) < 1e-6
                     && horizPortraitPlan.boxes[0].centerMm.y > 0,
                     "Portrait VerticalHold.horizontal must keep horizontal axes at bottom edge")

        let legacyFlat = try JSONDecoder().decode(
            DateBackConfig.self, from: Data("{\"enabled\":true,\"cameraFixedVerticalRotation\":false}".utf8))
        precondition(legacyFlat.verticalHold == .horizontal && !legacyFlat.cameraFixedVerticalRotation,
                     "Legacy cameraFixedVerticalRotation=false must decode to .horizontal")
        let legacyRotated = try JSONDecoder().decode(
            DateBackConfig.self, from: Data("{\"enabled\":true,\"cameraFixedVerticalRotation\":true}".utf8))
        precondition(legacyRotated.verticalHold == .gripTop && legacyRotated.cameraFixedVerticalRotation,
                     "Legacy cameraFixedVerticalRotation=true must decode to .gripTop")

        // Portrait photo Loupe parity at Lower-Left corner for VerticalHold.gripBottom.
        var pBottomRecipe = pRecipe
        pBottomRecipe.dateBack?.verticalHold = .gripBottom
        let pbTile = try await pWorker.renderDetail(
            pBottomRecipe, visible: CGRect(x: 0.02, y: 0.64, width: 0.25, height: 0.34), longEdge: 1440, includeFinishing: false)!
        let pbFull = try await pWorker.renderPresentation(pBottomRecipe, maximum: 1440)
        let pbCropRect = CGRect(
            x: Int((pbTile.rect.minX * Double(pbFull.width)).rounded()),
            y: Int((pbTile.rect.minY * Double(pbFull.height)).rounded()),
            width: pbTile.image.width, height: pbTile.image.height)
        let pbParity = peakDifference(pbTile.image, pbFull.cropping(to: pbCropRect)!)
        let pbSignal = peakDifference(pbTile.image, pPlain.cropping(to: pbCropRect)!)
        precondition(pbParity <= 3 && pbSignal > 25,
                     "Portrait Lower-Left (Grip Bottom) Loupe parity failed: parity=\(pbParity) signal=\(pbSignal)")

        // 135 Half-Frame (18x24 mm): Portrait is horizontal hold (no rotation); Landscape is 90° turned.
        var halfLayout = FilmEdgeLayout.newDefault(seed: 1)
        halfLayout.setFrameChoice(.film35Half)
        var halfRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        halfRecipe.filmEdgeLayout = halfLayout
        let halfPortGeo = FilmEdgeGeometry(imageSize: CGSize(width: 1800, height: 2400), layout: halfLayout, longEdge: 2400)!
        let halfPortPlan = DateBackPlan.filmStrip(
            config: portRightDB, recipe: halfRecipe, geometry: halfPortGeo,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(abs(halfPortPlan.axisX.x - 1.0) < 1e-6 && halfPortPlan.boxes[0].centerMm.y > 0,
                     "135 Half-Frame portrait is normal camera hold (bottom horizontal), got axisX=\(halfPortPlan.axisX) center=\(halfPortPlan.boxes[0].centerMm)")
        let halfLandGeo = FilmEdgeGeometry(imageSize: CGSize(width: 2400, height: 1800), layout: halfLayout, longEdge: 2400)!
        let halfLandPlan = DateBackPlan.filmStrip(
            config: portRightDB, recipe: halfRecipe, geometry: halfLandGeo,
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(abs(halfLandPlan.axisX.y + 1.0) < 1e-6 && halfLandPlan.boxes[0].centerMm.y < 0,
                     "135 Half-Frame landscape turns camera 90° CCW (Upper-Right), got axisX=\(halfLandPlan.axisX) center=\(halfLandPlan.boxes[0].centerMm)")

        // 4c. 3600x2400 Film Edge Loupe region decode parity & timing check (longEdge: 3200).
        let hiCtx = CGContext(data: nil, width: 3600, height: 2400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        hiCtx.setFillColor(CGColor(red: 0.25, green: 0.30, blue: 0.36, alpha: 1))
        hiCtx.fill(CGRect(x: 0, y: 0, width: 3600, height: 2400))
        hiCtx.setFillColor(CGColor(red: 0.65, green: 0.42, blue: 0.28, alpha: 1))
        hiCtx.fill(CGRect(x: 1800, y: 1200, width: 1700, height: 1100))
        let hiImg = hiCtx.makeImage()!
        let hiData = NSMutableData()
        let hiDest = CGImageDestinationCreateWithData(hiData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(hiDest, hiImg, nil)
        precondition(CGImageDestinationFinalize(hiDest))
        let hiWorker = PhotoRenderer(source: hiImg, directory: directory, data: hiData as Data,
            previewMaximum: 720, resources: resources, captureDate: photoDate, metadata: metadata)
        var hiRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var hiEdge = FilmEdgeLayout.newDefault(seed: 1)
        hiEdge.distress.tilt = 0.25
        hiRecipe.filmEdgeLayout = hiEdge
        hiRecipe.constrainFilmEdgeCrop(imageSize: CGSize(width: 3600, height: 2400))
        let tRegion = ProcessInfo.processInfo.systemUptime
        let hiTile = try await hiWorker.renderDetail(
            hiRecipe, visible: CGRect(x: 0.62, y: 0.68, width: 0.30, height: 0.24),
            longEdge: 3200, includeFinishing: true)!
        let hiTileMs = (ProcessInfo.processInfo.systemUptime - tRegion) * 1000
        let hiFull = try await hiWorker.renderFilmEdge(hiRecipe, maximum: 3200)
        let hiCrop = CGRect(
            x: Int((hiTile.rect.minX * Double(hiFull.width)).rounded()),
            y: Int((hiTile.rect.minY * Double(hiFull.height)).rounded()),
            width: hiTile.image.width, height: hiTile.image.height)
        let hiParity = peakDifference(hiTile.image, hiFull.cropping(to: hiCrop)!)
        precondition(hiParity <= 4, "3600x2400 Loupe region decode parity failed: \(hiParity)/255")
        print(String(format: "3600x2400 Film Edge Loupe (@3200 cap): %dx%d in %.1f ms, parity %d/255",
                     hiTile.image.width, hiTile.image.height, hiTileMs, hiParity))

        // 5. High-resolution Hollow-Square central electrode dip vs compact Round dot peak.
        let hiW = 7200, hiH = 4800
        var cleanRecipe = EditRecipe()
        var cleanD = FilmEdgeDistress()
        cleanD.amount = 0
        cleanRecipe.distress = cleanD
        var hollowCfg = DateBackConfig()
        hollowCfg.selectStyle(.autoboySquare)
        hollowCfg.selectImprintKind(.caption)
        hollowCfg.autoboyPhrase = .kawaii
        let hollowPlan = DateBackPlan.imageSpace(
            config: hollowCfg, recipe: cleanRecipe, sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        let hollowBox = hollowPlan.boxes[0]
        let pitchY = hollowPlan.charHeightMm / 7.0
        let pitchX = pitchY * hollowPlan.colAspect
        // First glyph "か", row 0, col 1 (lit): exact pixel centers (- 0.5 compensates for +0.5 inside coverage()).
        let dotCxMm = hollowBox.centerMm.x - hollowBox.widthMm * 0.5 + 1.5 * pitchX
        let dotCyMm = hollowBox.centerMm.y - hollowPlan.charHeightMm * 0.5 + 0.5 * pitchY
        let cxPx = Int(((0.5 + dotCxMm / 36.0) * Double(hiW) - 0.5).rounded())
        let cyPx = Int(((0.5 + dotCyMm / 24.0) * Double(hiH) - 0.5).rounded())
        let midHolePx = Int(((0.5 + (dotCxMm + pitchY * 0.395 * 0.38) / 36.0) * Double(hiW) - 0.5).rounded())
        let rimPx = Int(((0.5 + (dotCxMm + pitchY * 0.315) / 36.0) * Double(hiW) - 0.5).rounded())
        let centerCov = hollowPlan.coverage(globalX: cxPx, globalY: cyPx, fullWidth: hiW, fullHeight: hiH)
        let midHoleCov = hollowPlan.coverage(globalX: midHolePx, globalY: cyPx, fullWidth: hiW, fullHeight: hiH)
        let rimCov = hollowPlan.coverage(globalX: rimPx, globalY: cyPx, fullWidth: hiW, fullHeight: hiH)
        precondition(rimCov > 0.85 && centerCov > 0.08 && centerCov < 0.22 && midHoleCov < 0.30,
                     "Expected prominent hollow square planar LED electrode dip (~88%): center=\(centerCov) midHole=\(midHoleCov) rim=\(rimCov)")

        var roundCfg = hollowCfg
        roundCfg.selectStyle(.dotMatrix5x7)
        let roundPlan = DateBackPlan.imageSpace(
            config: roundCfg, recipe: cleanRecipe, sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        let roundBox = roundPlan.boxes[0]
        let rPitchY = roundPlan.charHeightMm / 7.0
        let rPitchX = rPitchY * roundPlan.colAspect
        let rCxMm = roundBox.centerMm.x - roundBox.widthMm * 0.5 + 1.5 * rPitchX
        let rCyMm = roundBox.centerMm.y - roundPlan.charHeightMm * 0.5 + 0.5 * rPitchY
        let rCxPx = Int(((0.5 + rCxMm / 36.0) * Double(hiW) - 0.5).rounded())
        let rCyPx = Int(((0.5 + rCyMm / 24.0) * Double(hiH) - 0.5).rounded())
        let roundCenterCov = roundPlan.coverage(globalX: rCxPx, globalY: rCyPx, fullWidth: hiW, fullHeight: hiH)
        precondition(roundCenterCov > 0.88,
                     "Expected solid compact round dot center peak > 0.88, got \(roundCenterCov)")
        print("Morphology @ 7200px: Autoboy square center=\(String(format: "%.3f", centerCov)) midHole=\(String(format: "%.3f", midHoleCov)) rim=\(String(format: "%.3f", rimCov)); Round dot center=\(String(format: "%.3f", roundCenterCov))")

        // 5b. Film Curl coupling (Lab Scan ±20..30%, Old camera ±50..80%, 3.0x in-frame multiplier), Analytical Edge Defocus, & +-6% LED Variance.
        let defaultBorderlessPlan = DateBackPlan.imageSpace(
            config: hollowCfg, recipe: EditRecipe(), sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        precondition(abs(defaultBorderlessPlan.resolvedBulgeForTesting - FilmEdgeDistress.labBulge(seed: 1)) < 1e-9,
                     "Untouched borderless recipe must default to Lab Scan curl, got \(defaultBorderlessPlan.resolvedBulgeForTesting)")
        precondition(abs(defaultBorderlessPlan.effectiveStampBulgeForTesting - FilmEdgeDistress.labBulge(seed: 1) * DateBackPlan.inFrameCurlMultiplier) < 1e-9,
                     "Expected 3.0x in-frame curl multiplier on default Lab Scan plan, got \(defaultBorderlessPlan.effectiveStampBulgeForTesting)")
        precondition(abs(hollowPlan.resolvedBulgeForTesting) < 1e-9,
                     "Clean distress (amount=0) must resolve zero curl, got \(hollowPlan.resolvedBulgeForTesting)")
        var wornCleanRecipe = EditRecipe()
        var wornD = FilmEdgeDistress()
        wornD.applyCleanPrintPreset(.worn)
        wornCleanRecipe.distress = wornD
        let wornCleanPlan = DateBackPlan.imageSpace(
            config: hollowCfg, recipe: wornCleanRecipe, sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        precondition(abs(wornCleanPlan.resolvedBulgeForTesting - FilmEdgeDistress.wornBulge(seed: 1)) < 1e-9,
                     "Old camera Clean Print preset must resolve seeded ±50..80% curl, got \(wornCleanPlan.resolvedBulgeForTesting)")
        precondition(abs(wornCleanPlan.effectiveStampBulgeForTesting - FilmEdgeDistress.wornBulge(seed: 1) * DateBackPlan.inFrameCurlMultiplier) < 1e-9,
                     "Old camera in-frame stamp curl should scale 3.0x")

        var negBulgeEdgeRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var negBulgeLayout = FilmEdgeLayout.newDefault(seed: 1)
        negBulgeLayout.distress.bulge = -0.75
        negBulgeEdgeRecipe.filmEdgeLayout = negBulgeLayout
        let negBulgeGeo = FilmEdgeGeometry(imageSize: CGSize(width: w, height: h), layout: negBulgeLayout, longEdge: w)!
        let negBulgeStripPlan = DateBackPlan.filmStrip(
            config: hollowCfg, recipe: negBulgeEdgeRecipe, geometry: negBulgeGeo,
            captureDate: photoDate, metadata: nil, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(abs(negBulgeStripPlan.resolvedBulgeForTesting - (-0.75)) < 1e-9,
                     "Film Edge manual curl -0.75 must propagate to filmStrip plan, got \(negBulgeStripPlan.resolvedBulgeForTesting)")
        var rebateCfg = DateBackConfig()
        rebateCfg.selectStyle(.rebate135EXIF)
        let rebateCurlPlan = DateBackPlan.filmStrip(
            config: rebateCfg, recipe: negBulgeEdgeRecipe, geometry: negBulgeGeo,
            captureDate: photoDate, metadata: nil, library: loadedLib, filmID: "kodak_gold_200")!
        precondition(abs(rebateCurlPlan.effectiveStampBulgeForTesting - (-0.75)) < 1e-9,
                     "Rebate EXIF stamps must stay 1.0x locked to the curved gate, got \(rebateCurlPlan.effectiveStampBulgeForTesting)")

        // Verify analytical edge defocus flux drop & 3.0x parabolic curl centroid shift @ 4800x3200.
        let optW = 4800, optH = 3200
        var heavyCurlRecipe = EditRecipe()
        var heavyCurlD = FilmEdgeDistress()
        heavyCurlD.bulge = 0.80
        heavyCurlRecipe.distress = heavyCurlD
        let cleanOptPlan = DateBackPlan.imageSpace(
            config: roundCfg, recipe: cleanRecipe, sourceSize: CGSize(width: optW, height: optH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        let heavyCurlOptPlan = DateBackPlan.imageSpace(
            config: roundCfg, recipe: heavyCurlRecipe, sourceSize: CGSize(width: optW, height: optH),
            captureDate: photoDate, metadata: nil, library: nil, filmID: "kodak_gold_200")!
        func sampleStampStats(_ plan: DateBackPlan) -> (peak: Float, centroidY: Double) {
            let b = plan.localPixelBoundsPerBox(bufferWidth: optW, bufferHeight: optH, origin: (0, 0), fullSize: (optW, optH))[0]
            var peak: Float = 0
            var wSum = 0.0, ySum = 0.0
            for y in b.y0...b.y1 {
                for x in b.x0...b.x1 {
                    let c = plan.coverage(globalX: x, globalY: y, fullWidth: optW, fullHeight: optH)
                    if c > peak { peak = c }
                    if c > 0.05 { wSum += Double(c); ySum += Double(c) * Double(y) }
                }
            }
            return (peak, ySum / max(wSum, 1e-6))
        }
        let cleanStats = sampleStampStats(cleanOptPlan)
        let heavyStats = sampleStampStats(heavyCurlOptPlan)
        precondition(heavyStats.peak < cleanStats.peak * 0.88 && heavyStats.peak > cleanStats.peak * 0.45,
                     "Expected soft-knee analytical defocus 2D flux drop at +80% (2.4 eff) curl: clean=\(cleanStats.peak) heavy=\(heavyStats.peak)")
        precondition(heavyStats.centroidY > cleanStats.centroidY + 6.0,
                     "Expected 3.0x outward parabolic curl shift in +Y on bottom stamp: cleanY=\(cleanStats.centroidY) heavyY=\(heavyStats.centroidY)")
        print(String(format: "Curl(3.0x) + Defocus @ 4800px: cleanPeak=%.3f heavyCurl(+80%%)Peak=%.3f, centroidY %.2f -> %.2f (+%.2f px)",
                     cleanStats.peak, heavyStats.peak, cleanStats.centroidY, heavyStats.centroidY, heavyStats.centroidY - cleanStats.centroidY))

        // Verify per-LED +-6% variance across dot centers (cleanRecipe, no curl).
        let varPitchY = roundPlan.charHeightMm / 7.0
        var dotPeaks: [Float] = []
        for row in 0..<7 {
            let sampleY = roundBox.centerMm.y - roundPlan.charHeightMm * 0.5 + (Double(row) + 0.5) * varPitchY
            let py = Int(((0.5 + sampleY / 24.0) * Double(hiH) - 0.5).rounded())
            let cov = roundPlan.coverage(globalX: rCxPx, globalY: py, fullWidth: hiW, fullHeight: hiH)
            if cov > 0.5 { dotPeaks.append(cov) }
        }
        let minDot = dotPeaks.min() ?? 0, maxDot = dotPeaks.max() ?? 0
        precondition(dotPeaks.count >= 2 && minDot >= 0.92 && maxDot <= 1.08 && (maxDot - minDot) > 0.005,
                     "Expected +-6% per-LED variance across lit column dots: \(dotPeaks)")
        print("LED +-6% variance across lit dots: \(dotPeaks.map { String(format: "%.3f", $0) })")

        // Film Edge + Strong Curl (+85%) Loupe/Full parity & Composed Roll-Start Burn over Date Back.
        var heavyEdgeRecipe = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        var heavyEdgeLayout = FilmEdgeLayout.newDefault(seed: 1)
        heavyEdgeLayout.distress.bulge = 0.85
        heavyEdgeRecipe.filmEdgeLayout = heavyEdgeLayout
        try await verifyDetailTile(
            label: "135 Film Edge +85% Curl Loupe",
            recipe: heavyEdgeRecipe, visible: CGRect(x: 0.55, y: 0.68, width: 0.38, height: 0.28),
            includeFinishing: true)

        var burnComposed = baseDeterministicRecipe(look: false, mode: .spektrafilm)
        var burnLayout = FilmEdgeLayout.newDefault(seed: 1)
        burnLayout.distress.apply(.leaky)
        burnLayout.distress.leakPosition = 0.92
        burnLayout.distress.burnCoverage = 0.25
        burnComposed.filmEdgeLayout = burnLayout
        try await verifyDetailTile(
            label: "135 Composed Original + Roll-Start Burn over Date Back Loupe",
            recipe: burnComposed, visible: CGRect(x: 0.55, y: 0.68, width: 0.38, height: 0.28),
            includeFinishing: true)

        // 6. C-41 rear-exposure: -1.0 EV matches subtle look (former 0 EV), default 0.0 EV matches brighter former +1.0 EV, +0.5 EV hits bright Autoboy golden-yellow (former +1.5 EV); legacy 2400K decodes to yellow.
        precondition(DateBackConfig.LEDTone.allCases.count == 4, "Expected 4 LED tones after removing 2400K Lamp")
        let legacyToneCfg = try JSONDecoder().decode(
            DateBackConfig.self,
            from: Data(#"{"enabled":true,"style":"autoboy_square","ledTone":"warm_2400k"}"#.utf8))
        precondition(legacyToneCfg.ledTone == .yellow586nm, "Legacy warm_2400k tone did not fallback to yellow586nm")

        var c41Gold = baseDeterministicRecipe(look: true, mode: .spektrafilm)
        c41Gold.filmID = "kodak_gold_200"
        var subtleCfg = hollowCfg
        subtleCfg.intensity = -1.0
        c41Gold.dateBack = subtleCfg
        let goldSubtleImg = try await worker.renderPresentation(c41Gold, maximum: 1440)
        let goldSubtlePx = pixels(goldSubtleImg)
        var maxSubtleYellow = (r: 0, g: 0, b: 255)
        for i in stride(from: 0, to: goldSubtlePx.count, by: 4) {
            let r = Int(goldSubtlePx[i]), g = Int(goldSubtlePx[i + 1]), b = Int(goldSubtlePx[i + 2])
            if r + g - 2 * b > maxSubtleYellow.r + maxSubtleYellow.g - 2 * maxSubtleYellow.b {
                maxSubtleYellow = (r, g, b)
            }
        }
        let subtleGR = Double(maxSubtleYellow.g) / max(Double(maxSubtleYellow.r), 1.0)
        precondition(maxSubtleYellow.r > 135 && maxSubtleYellow.g > 115 && subtleGR >= 0.78 && maxSubtleYellow.b < 115,
                     "Expected subtle unclipped yellow C-41 core at -1.0 EV: \(maxSubtleYellow) G/R=\(subtleGR)")

        c41Gold.dateBack = hollowCfg
        let goldDefaultImg = try await worker.renderPresentation(c41Gold, maximum: 1440)
        let goldDefaultPx = pixels(goldDefaultImg)
        var maxDefaultYellow = (r: 0, g: 0, b: 255)
        for i in stride(from: 0, to: goldDefaultPx.count, by: 4) {
            let r = Int(goldDefaultPx[i]), g = Int(goldDefaultPx[i + 1]), b = Int(goldDefaultPx[i + 2])
            if r + g - 2 * b > maxDefaultYellow.r + maxDefaultYellow.g - 2 * maxDefaultYellow.b {
                maxDefaultYellow = (r, g, b)
            }
        }
        let defaultGR = Double(maxDefaultYellow.g) / max(Double(maxDefaultYellow.r), 1.0)
        let subtleYellowness = maxSubtleYellow.r + maxSubtleYellow.g - 2 * maxSubtleYellow.b
        let defaultYellowness = maxDefaultYellow.r + maxDefaultYellow.g - 2 * maxDefaultYellow.b
        precondition(maxDefaultYellow.r > 205 && maxDefaultYellow.g >= 165
                     && defaultGR >= 0.78 && maxDefaultYellow.b < 115
                     && defaultYellowness > subtleYellowness,
                     "Expected richer golden-yellow C-41 core at default 0.0 EV: \(maxDefaultYellow) (Y=\(defaultYellowness)) vs -1.0 EV=\(maxSubtleYellow) (Y=\(subtleYellowness)) G/R=\(defaultGR)")

        var boostCfg = hollowCfg
        boostCfg.intensity = 0.5
        c41Gold.dateBack = boostCfg
        let goldImg = try await worker.renderPresentation(c41Gold, maximum: 1440)
        let goldPx = pixels(goldImg)
        var maxCoreYellow = (r: 0, g: 0, b: 255)
        for i in stride(from: 0, to: goldPx.count, by: 4) {
            let r = Int(goldPx[i]), g = Int(goldPx[i + 1]), b = Int(goldPx[i + 2])
            if r + g - 2 * b > maxCoreYellow.r + maxCoreYellow.g - 2 * maxCoreYellow.b {
                maxCoreYellow = (r, g, b)
            }
        }
        let goldGR = Double(maxCoreYellow.g) / max(Double(maxCoreYellow.r), 1.0)
        precondition(maxCoreYellow.r > 205 && maxCoreYellow.g >= 165 && goldGR >= 0.78 && maxCoreYellow.b < 115,
                     "Expected bright Autoboy golden-yellow C-41 core at +0.5 EV: \(maxCoreYellow) G/R=\(goldGR)")
        print(String(format: "C-41 rear exposure yellow RGB: -1.0 EV=%@ (G/R=%.3f), 0.0 EV=%@ (G/R=%.3f), +0.5 EV=%@ (G/R=%.3f)",
                     String(describing: maxSubtleYellow), subtleGR,
                     String(describing: maxDefaultYellow), defaultGR,
                     String(describing: maxCoreYellow), goldGR))

        // 7. Monotonic spectral chromaticity across LED wavelengths on both C-41 and E-6 stocks.
        for filmID in ["kodak_gold_200", "fujifilm_provia_100f"] {
            let yW = DateBackRenderer.spectralWeights(tone: .yellow586nm, library: loadedLib, filmID: filmID, rearExposed: true)
            let aW = DateBackRenderer.spectralWeights(tone: .amber592nm, library: loadedLib, filmID: filmID, rearExposed: true)
            let oW = DateBackRenderer.spectralWeights(tone: .orangeRed612nm, library: loadedLib, filmID: filmID, rearExposed: true)
            let rW = DateBackRenderer.spectralWeights(tone: .deepRed630nm, library: loadedLib, filmID: filmID, rearExposed: true)
            let grY = yW.y / max(yW.x, 1e-5)
            let grA = aW.y / max(aW.x, 1e-5)
            let grO = oW.y / max(oW.x, 1e-5)
            let grR = rW.y / max(rW.x, 1e-5)
            precondition(grY > grA && grA > grO && grO > grR && rW.z < 0.005,
                         "Expected monotonic G/R progression Yellow > Amber > Orange > Red for \(filmID): \(grY), \(grA), \(grO), \(grR)")
            print(String(format: "Spectral G/R %@: Yellow=%.3f > Amber=%.3f > Orange=%.3f > Red=%.3f", filmID, grY, grA, grO, grR))
        }

        // 8. Autoboy Gen 2 / Gen 3 glyph ROM bitmaps (shared base + sparse per-gen overrides),
        //    colAspect proportions, and hardware column spacing.
        precondition(DateBackConfig.AutoboyPhrase.haiCheese.stampText == "はい!! チーズ")
        precondition(DateBackConfig.AutoboyPhrase.omedetou.stampText == "♥お・め・で・と・う♥")
        precondition(DateBackConfig.AutoboyPhrase.ichLiebeDich.stampText == "ICH LIEBE DICH♥")
        precondition(DateBackConfig.AutoboyPhrase.teAmo.stampText == "♥ TE AMO ♥")

        // Confirmed Gen 2 Mesa (default) vs. Gen 3 Dot sparse overrides: A, Y, !, ﾞ.
        precondition(DateBackGlyphs.overriddenCharacters == ["A", "Y", "!", "ﾞ"])
        precondition(DateBackConfig.Style.autoboySquare.romVariant == .gen2Mesa)
        precondition(DateBackConfig.Style.dotMatrix5x7.romVariant == .gen3Dot)
        precondition(DateBackGlyphs.glyph(for: "A") == .init(5, [0x0E, 0x11, 0x11, 0x11, 0x1F, 0x11, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "A", variant: .gen3Dot) == .init(5, [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "a", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "A", variant: .gen3Dot))
        precondition(DateBackGlyphs.glyph(for: "Y") == .init(5, [0x11, 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04]))
        precondition(DateBackGlyphs.glyph(for: "Y", variant: .gen3Dot) == .init(5, [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04]))
        precondition(DateBackGlyphs.glyph(for: "!", variant: .gen2Mesa) == .init(3, [0x02, 0x02, 0x02, 0x02, 0x02, 0x00, 0x02]))
        precondition(DateBackGlyphs.glyph(for: "!", variant: .gen3Dot) == .init(4, [0x03, 0x03, 0x03, 0x03, 0x03, 0x00, 0x03]))
        precondition(DateBackGlyphs.glyph(for: "!", variant: .gen3Dot, compactEXIF: true) == .init(3, [0x02, 0x02, 0x02, 0x02, 0x02, 0x00, 0x02]))
        precondition(DateBackGlyphs.glyph(for: "ﾞ", variant: .gen2Mesa) == .init(3, [0x05, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "ﾞ", variant: .gen3Dot) == .init(3, [0x02, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00]))
        precondition(DateBackGlyphs.expandTokens("かわいい !!", isDateFormat: false, variant: .gen2Mesa).last == "‼")
        precondition(DateBackGlyphs.expandTokens("かわいい !!", isDateFormat: false, variant: .gen3Dot).last == "!")

        // Shared base ROM fixes & parity across Gen 2 / Gen 3.
        precondition(DateBackGlyphs.glyph(for: "7", variant: .gen2Mesa) == .init(5, [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08]))
        precondition(DateBackGlyphs.glyph(for: "7", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "7", variant: .gen2Mesa))
        precondition(DateBackGlyphs.glyph(for: "N", variant: .gen2Mesa) == .init(5, [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "N", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "N", variant: .gen2Mesa))
        precondition(DateBackGlyphs.glyph(for: "D", variant: .gen2Mesa) == .init(5, [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C]))
        precondition(DateBackGlyphs.glyph(for: "D", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "D", variant: .gen2Mesa))
        precondition(DateBackGlyphs.glyph(for: "G", variant: .gen2Mesa) == .init(5, [0x0E, 0x11, 0x10, 0x17, 0x11, 0x13, 0x0D]))
        precondition(DateBackGlyphs.glyph(for: "G", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "G", variant: .gen2Mesa))
        precondition(DateBackGlyphs.glyph(for: "て", variant: .gen2Mesa) == .init(5, [0x1F, 0x04, 0x08, 0x08, 0x08, 0x08, 0x06]))
        precondition(DateBackGlyphs.glyph(for: "て", variant: .gen3Dot) == DateBackGlyphs.glyph(for: "て", variant: .gen2Mesa))
        precondition(DateBackGlyphs.specimenCatalog(variant: .gen2Mesa).count == DateBackGlyphs.specimenCatalog(variant: .gen3Dot).count)
        precondition(DateBackGlyphs.glyph(for: "Ä") == .init(5, [0x0A, 0x00, 0x0E, 0x11, 0x1F, 0x11, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "Ö") == .init(5, [0x0A, 0x00, 0x0E, 0x11, 0x11, 0x11, 0x0E]))
        precondition(DateBackGlyphs.glyph(for: "Ü") == .init(5, [0x0A, 0x00, 0x11, 0x11, 0x11, 0x11, 0x0E]))
        precondition(DateBackGlyphs.glyph(for: "Ñ") == .init(5, [0x0D, 0x12, 0x00, 0x19, 0x15, 0x13, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "Œ") == .init(7, [0x3F, 0x48, 0x48, 0x4E, 0x48, 0x48, 0x3F]))
        precondition(DateBackGlyphs.glyph(for: "¡") == .init(3, [0x02, 0x00, 0x02, 0x02, 0x02, 0x02, 0x02]))
        precondition(DateBackGlyphs.glyph(for: "\"") == .init(5, [0x0A, 0x0A, 0x0A, 0x00, 0x00, 0x00, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "?") == .init(5, [0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04]))
        precondition(DateBackGlyphs.glyph(for: ",") == .init(2, [0x00, 0x00, 0x00, 0x00, 0x03, 0x01, 0x02]))
        precondition(DateBackGlyphs.glyph(for: "_") == .init(5, [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F]))
        precondition(DateBackGlyphs.glyph(for: "=") == .init(4, [0x00, 0x00, 0x0F, 0x00, 0x0F, 0x00, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "(") == .init(3, [0x01, 0x02, 0x04, 0x04, 0x04, 0x02, 0x01]))
        precondition(DateBackGlyphs.glyph(for: ")") == .init(3, [0x04, 0x02, 0x01, 0x01, 0x01, 0x02, 0x04]))
        precondition(DateBackGlyphs.glyph(for: "±") == .init(5, [0x04, 0x04, 0x1F, 0x04, 0x04, 0x00, 0x1F]))
        precondition(DateBackGlyphs.glyph(for: "°") == .init(3, [0x02, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "&") == .init(5, [0x0C, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0D]))
        precondition(DateBackGlyphs.glyph(for: "%") == .init(5, [0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03]))
        precondition(DateBackGlyphs.glyph(for: "*") == .init(5, [0x00, 0x04, 0x15, 0x0E, 0x15, 0x04, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "年") == .init(5, [0x08, 0x0F, 0x12, 0x0F, 0x0A, 0x1F, 0x02]))
        precondition(DateBackGlyphs.glyph(for: "月") == .init(5, [0x0F, 0x09, 0x0F, 0x09, 0x0F, 0x09, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "日") == .init(5, [0x0F, 0x09, 0x09, 0x0F, 0x09, 0x09, 0x0F]))
        let haDef = DateBackGlyphs.glyph(for: "は")
        precondition(haDef == .init(6, [0x22, 0x2F, 0x22, 0x22, 0x26, 0x2B, 0x26]) && haDef.rows.allSatisfy { ($0 & 0x20) != 0 })
        precondition(DateBackGlyphs.glyph(for: "チ") == .init(6, [0x02, 0x1C, 0x04, 0x3F, 0x04, 0x04, 0x18]))
        precondition(DateBackGlyphs.glyph(for: "ス") == .init(5, [0x00, 0x1E, 0x02, 0x02, 0x04, 0x0A, 0x11]))
        precondition(DateBackGlyphs.glyph(for: "お") == .init(6, [0x0A, 0x1D, 0x08, 0x1E, 0x29, 0x29, 0x12]))
        precondition(DateBackGlyphs.glyph(for: "め") == .init(6, [0x24, 0x2E, 0x15, 0x2D, 0x29, 0x29, 0x12]))
        precondition(DateBackGlyphs.glyph(for: "と") == .init(6, [0x10, 0x11, 0x16, 0x18, 0x20, 0x20, 0x1F]))
        precondition(DateBackGlyphs.glyph(for: "う") == .init(6, [0x1E, 0x00, 0x1E, 0x21, 0x01, 0x02, 0x0C]))
        precondition(DateBackGlyphs.glyph(for: "か") == .init(6, [0x14, 0x12, 0x3D, 0x12, 0x12, 0x22, 0x04]))
        precondition(DateBackGlyphs.glyph(for: "'") == .init(5, [0x03, 0x03, 0x01, 0x02, 0x00, 0x00, 0x00]))
        precondition(DateBackGlyphs.glyph(for: "‼") == .init(5, [0x03, 0x03, 0x03, 0x03, 0x03, 0x00, 0x03]))

        precondition(abs(hollowPlan.colAspect - 1.06) < 1e-9, "Unexpected Autoboy colAspect: \(hollowPlan.colAspect)")
        precondition(abs(roundPlan.colAspect - 1.10) < 1e-9, "Unexpected 5x7 Matrix colAspect: \(roundPlan.colAspect)")

        // Verify distinct horizontal dark trench between the twin "!!" bars (cols 29 & 30 of "かわいい !!").
        let bangLeftRimMm = hollowBox.centerMm.x - hollowBox.widthMm * 0.5 + 29.5 * pitchX
        let bangMidMm = hollowBox.centerMm.x - hollowBox.widthMm * 0.5 + 30.0 * pitchX
        let bangRightRimMm = hollowBox.centerMm.x - hollowBox.widthMm * 0.5 + 30.5 * pitchX
        let bangRimYMm = hollowBox.centerMm.y - hollowPlan.charHeightMm * 0.5 + 2.5 * pitchY + 0.315 * pitchY
        let bangMidYMm = hollowBox.centerMm.y - hollowPlan.charHeightMm * 0.5 + 2.5 * pitchY
        func covAt(_ mx: Double, _ my: Double) -> Float {
            let px = Int(((0.5 + mx / 36.0) * Double(hiW) - 0.5).rounded())
            let py = Int(((0.5 + my / 24.0) * Double(hiH) - 0.5).rounded())
            return hollowPlan.coverage(globalX: px, globalY: py, fullWidth: hiW, fullHeight: hiH)
        }
        let bangL = covAt(bangLeftRimMm, bangRimYMm)
        let bangTrench = covAt(bangMidMm, bangMidYMm)
        let bangR = covAt(bangRightRimMm, bangRimYMm)
        precondition(bangL > 0.80 && bangR > 0.80 && bangTrench < 0.15,
                     "Expected distinct twin '!' bars separated by dark trench: L=\(bangL) trench=\(bangTrench) R=\(bangR)")

        func encodedCols(_ cfg: DateBackConfig, date: Date = photoDate) -> Int {
            let plan = DateBackPlan.imageSpace(
                config: cfg, recipe: cleanRecipe, sourceSize: CGSize(width: 3600, height: 2400),
                captureDate: date, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
            let pxX = (plan.charHeightMm / 7.0) * plan.colAspect
            return Int((plan.boxes[0].widthMm / pxX).rounded())
        }
        var kanjiDateCfg = DateBackConfig()
        kanjiDateCfg.selectStyle(.autoboySquare)
        kanjiDateCfg.selectDateContent(.kanjiYYMMDD)
        let kanjiCols = encodedCols(kanjiDateCfg)
        precondition(kanjiCols == 59, "Expected 59-col kanji date width, got \(kanjiCols)")

        var capCfg = DateBackConfig()
        capCfg.selectStyle(.autoboySquare)
        capCfg.selectImprintKind(.caption)
        for (phrase, expectedCols) in [
            (DateBackConfig.AutoboyPhrase.iHeartYou, 55),
            (.jeTaime, 73),
            (.kawaii, 31),
            (.haiCheese, 46),
            (.dankeSchoen, 69),
            (.vieleGruesse, 71),
            (.felizCumpleanos, 95),
            (.ichLiebeDich, 92),
            (.teAmo, 55),
            (.omedetou, 75),
        ] {
            capCfg.autoboyPhrase = phrase
            let cols = encodedCols(capCfg)
            precondition(cols == expectedCols, "Expected \(expectedCols) cols for Gen 2 \(phrase.stampText), got \(cols)")
        }

        var gen3CapCfg = capCfg
        gen3CapCfg.selectStyle(.dotMatrix5x7)
        for (phrase, expectedCols) in [
            (DateBackConfig.AutoboyPhrase.kawaii, 30),
            (.dankeSchoen, 70),
            (.ichLiebeDich, 92),
            (.teAmo, 55),
            (.omedetou, 74),
        ] {
            gen3CapCfg.autoboyPhrase = phrase
            let cols = encodedCols(gen3CapCfg)
            precondition(cols == expectedCols, "Expected \(expectedCols) cols for Gen 3 \(phrase.stampText), got \(cols)")
        }

        // End-to-end raster verification of Gen 2 vs. Gen 3 A-crossbar row (row 4 vs. row 3) on "HAPPY BIRTHDAY".
        var aG2Cfg = capCfg; aG2Cfg.autoboyPhrase = .happyBirthday
        var aG3Cfg = gen3CapCfg; aG3Cfg.autoboyPhrase = .happyBirthday
        let aG2Plan = DateBackPlan.imageSpace(
            config: aG2Cfg, recipe: cleanRecipe, sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        let aG3Plan = DateBackPlan.imageSpace(
            config: aG3Cfg, recipe: cleanRecipe, sourceSize: CGSize(width: hiW, height: hiH),
            captureDate: photoDate, metadata: metadata, library: loadedLib, filmID: "kodak_gold_200")!
        func sampleGlyphCell(_ plan: DateBackPlan, col: Double, row: Double) -> Float {
            let b = plan.boxes[0]
            let py = plan.charHeightMm / 7.0
            let px = py * plan.colAspect
            let mx = b.centerMm.x - b.widthMm * 0.5 + (col + 0.5) * px
            let my = b.centerMm.y - plan.charHeightMm * 0.5 + (row + 0.5) * py + (plan.isSquareMesa ? 0.315 * py : 0.0)
            let gx = Int(((0.5 + mx / 36.0) * Double(hiW) - 0.5).rounded())
            let gy = Int(((0.5 + my / 24.0) * Double(hiH) - 0.5).rounded())
            return plan.coverage(globalX: gx, globalY: gy, fullWidth: hiW, fullHeight: hiH)
        }
        // Second char of "HAPPY BIRTHDAY" is "A" (cols 6..10, middle col = 8).
        let g2ARow3 = sampleGlyphCell(aG2Plan, col: 8, row: 3)
        let g2ARow4 = sampleGlyphCell(aG2Plan, col: 8, row: 4)
        let g3ARow3 = sampleGlyphCell(aG3Plan, col: 8, row: 3)
        let g3ARow4 = sampleGlyphCell(aG3Plan, col: 8, row: 4)
        precondition(g2ARow3 < 0.10 && g2ARow4 > 0.75,
                     "Expected Gen 2 A crossbar on row 4 (not row 3): r3=\(g2ARow3) r4=\(g2ARow4)")
        precondition(g3ARow3 > 0.80 && g3ARow4 < 0.10,
                     "Expected Gen 3 A crossbar on row 3 (not row 4): r3=\(g3ARow3) r4=\(g3ARow4)")
        print("Autoboy ROM parity verified: Gen 2/Gen 3 sparse overrides (A/Y/!/ﾞ), shared base (7/N/D/チ/お/め/て/と/う), A crossbar r4(\(String(format: "%.2f", g2ARow4))) vs r3(\(String(format: "%.2f", g3ARow3))), colAspect 1.06/1.10, 59-col Kanji date, twin '!' trench \(String(format: "%.3f", bangTrench))")

        // 7. Random Caption selection, Date + Caption default, rerollPhrase(), Codable backwards-compat, & Formula application.
        var dualDefault = DateBackConfig()
        dualDefault.selectImprintKind(.dateAndCaption)
        precondition(dualDefault.dualDateAndCaption && dualDefault.randomPhrase && dualDefault.usesCaption,
                     "Selecting Date + Caption from default must enable Random caption")
        var fixedCapCfg = DateBackConfig()
        fixedCapCfg.selectStyle(.autoboySquare)
        fixedCapCfg.selectImprintKind(.caption)
        precondition(!fixedCapCfg.randomPhrase, "Caption mode must keep randomPhrase=false")
        fixedCapCfg.autoboyPhrase = .kawaii
        var preservedToDual = fixedCapCfg
        preservedToDual.selectImprintKind(.dateAndCaption)
        precondition(!preservedToDual.randomPhrase && preservedToDual.autoboyPhrase == .kawaii,
                     "Switching from explicit Caption phrase to Date + Caption should preserve chosen phrase")
        let fixedData = try JSONEncoder().encode(fixedCapCfg)
        precondition(!String(decoding: fixedData, as: UTF8.self).contains("randomPhrase"),
                     "Expected randomPhrase=false to omit key from JSON for digest compatibility")
        var randomCapCfg = fixedCapCfg
        randomCapCfg.randomPhrase = true
        let randomData = try JSONEncoder().encode(randomCapCfg)
        let decodedRandom = try JSONDecoder().decode(DateBackConfig.self, from: randomData)
        precondition(decodedRandom.randomPhrase == true && decodedRandom.usesCaption,
                     "Random caption flag failed Codable round-trip")
        for _ in 0..<8 {
            let before = randomCapCfg.autoboyPhrase
            randomCapCfg.rerollPhrase()
            precondition(randomCapCfg.autoboyPhrase != before,
                         "rerollPhrase() should always pick a different AutoboyPhrase")
        }
        var randomRecipe = EditRecipe()
        randomRecipe.look.enabled = true
        randomRecipe.dateBack = randomCapCfg
        let randomFormula = try Formula(name: "Random Caption", parts: [.look, .darkroom], from: randomRecipe, luts: [])
        let fixedPreviewA = randomFormula.applied(to: EditRecipe(), rawTarget: true, rollRandomCaption: false)
        let fixedPreviewB = randomFormula.applied(to: EditRecipe(), rawTarget: true, rollRandomCaption: false)
        precondition(fixedPreviewA.dateBack?.autoboyPhrase == fixedPreviewB.dateBack?.autoboyPhrase,
                     "rollRandomCaption: false must stay deterministic for thumbnail previews")
        let rolledSet = Set((0..<24).compactMap { _ in
            randomFormula.applied(to: EditRecipe(), rawTarget: true).dateBack?.autoboyPhrase
        })
        precondition(rolledSet.count >= 4, "Expected Formula.applied to roll varied random captions, got \(rolledSet.count)")
        print("Random Caption checks passed: \(rolledSet.count) distinct phrases across 24 applications")
    }
}
