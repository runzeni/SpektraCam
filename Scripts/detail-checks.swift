import CoreGraphics
import Foundation
import ImageIO

/// The zoomed preview's visible region must be the same picture as a full-size export.
@main struct Checks {
    static func bytes(_ image: CGImage) -> [UInt8] {
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(
            start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = root.appendingPathComponent("SpektraCam/Resources/ModelData")
        let width = 2400, height = 1600
        let cg = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var state: UInt64 = 99
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 40) / CGFloat(1 << 24)
        }
        cg.setFillColor(CGColor(red: 0.3, green: 0.35, blue: 0.4, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for _ in 0..<400 {
            cg.setFillColor(CGColor(red: random(), green: random(), blue: random(), alpha: 1))
            cg.fill(CGRect(x: random() * CGFloat(width), y: random() * CGFloat(height), width: 20 + random() * 180, height: 10 + random() * 120))
        }
        let image = cg.makeImage()!
        let encoded = NSMutableData()
        let destination = CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination))
        for (name, change) in [
            ("default", { (_: inout EditRecipe) in }),
            ("turned, mirrored, cropped", { (r: inout EditRecipe) in
                r.geometry.quarterTurns = 1
                r.geometry.flippedHorizontally = true
                r.crop.normalizedRect = CGRect(x: 0.1, y: 0.15, width: 0.7, height: 0.6)
            }),
            ("diffusion, monochrome", { (r: inout EditRecipe) in
                r.flags["camera.diffusion_filter.active"] = true
                r.tone.monochrome = true
                r.geometry.quarterTurns = 3
            }),
        ] as [(String, (inout EditRecipe) -> Void)] {
            let worker = PhotoRenderer(
                source: image, directory: directory, data: encoded as Data, previewMaximum: 720)
            var recipe = EditRecipe()
            recipe.flags["camera.auto_exposure"] = false
            recipe.flags["film_render.grain.active"] = false
            recipe.flags["print_render.glare.active"] = false
            change(&recipe)
            let export = try await worker.export(recipe, size: .full, format: .png, quality: 1)
            let lazy = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(export.0 as CFURL, nil)!, 0, nil)!
            // Decode before the file goes away.
            let decoded = bytes(lazy)
            let full = CGImage(
                width: lazy.width, height: lazy.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: lazy.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: CGDataProvider(data: Data(decoded) as CFData)!, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)!
            try? FileManager.default.removeItem(at: export.0)
            let visible = CGRect(x: 0.32, y: 0.41, width: 0.3, height: 0.25)
            let started = Date()
            guard let detail = try await worker.renderDetail(recipe, visible: visible, longEdge: max(full.width, full.height))
            else { preconditionFailure("\(name): no detail") }
            let first = Date().timeIntervalSince(started)
            let again = Date()
            _ = try await worker.renderDetail(recipe, visible: visible.offsetBy(dx: 0.1, dy: 0.05), longEdge: max(full.width, full.height))
            let second = Date().timeIntervalSince(again)
            let rect = CGRect(
                x: (detail.rect.minX * Double(full.width)).rounded(), y: (detail.rect.minY * Double(full.height)).rounded(),
                width: Double(detail.image.width), height: Double(detail.image.height))
            precondition(detail.rect.contains(visible.insetBy(dx: 1e-6, dy: 1e-6)), "\(name): region does not cover the view")
            precondition(abs(detail.rect.width * Double(full.width) - Double(detail.image.width)) < 1.5, "\(name): scale \(detail.rect) \(detail.image.width)")
            let a = bytes(detail.image), b = bytes(full.cropping(to: rect)!)
            precondition(a.count == b.count, "\(name): size")
            var maximum = 0, total = 0
            for i in a.indices where i % 4 != 3 { let d = abs(Int(a[i]) - Int(b[i])); maximum = max(maximum, d); total += d }
            print(String(format: "%@: %dx%d of %dx%d, max %d/255, mean %.3f; first %.2fs, pan %.2fs", name, detail.image.width, detail.image.height, full.width, full.height, maximum, Double(total) / Double(a.count * 3 / 4), first, second))
            precondition(maximum <= 3, "\(name): region differs from export by \(maximum)")
            let coarse = try await worker.renderDetail(recipe, visible: visible, longEdge: 300)
            precondition(coarse == nil, "\(name): detail offered when the preview is already sharp")
        }
        print("PASS: zoomed region matches the full export through turns, mirrors, crop, diffusion and monochrome")
        // Darkroom loupe: a patch of the film-edge canvas must match the whole canvas render.
        for (name, change) in [
            ("35 mm lab scan", { (l: inout FilmEdgeLayout) in l.distress.apply(.lab) }),
            // Negative prints are enlarger prints on an easel.
            ("35 mm enlarger print, dusty", { (l: inout FilmEdgeLayout) in l.distress.dust = 0.5; l.distress.edgeFog = 0.3; l.printZoom = 0.93 }),
            ("6 × 7", { (l: inout FilmEdgeLayout) in l.format = .roll120; l.rollFrame = .six7 }),
        ] as [(String, (inout FilmEdgeLayout) -> Void)] {
            let worker = PhotoRenderer(
                source: image, directory: directory, data: encoded as Data, previewMaximum: 720)
            var recipe = EditRecipe()
            recipe.flags["camera.auto_exposure"] = false
            recipe.flags["film_render.grain.active"] = false
            recipe.flags["print_render.glare.active"] = false
            var layout = FilmEdgeLayout()
            change(&layout)
            recipe.filmEdgeLayout = layout
            recipe.crop = layout.constrainedCrop(recipe.crop, imageSize: CGSize(width: width, height: height))
            let full = try await worker.renderFilmEdge(recipe, maximum: nil)
            for visible in [CGRect(x: 0, y: 0, width: 0.22, height: 0.3), CGRect(x: 0.4, y: 0.72, width: 0.25, height: 0.28)] {
                let started = Date()
                guard let detail = try await worker.renderDetail(recipe, visible: visible, longEdge: 1_000_000, includeFinishing: true)
                else { preconditionFailure("\(name): no loupe patch") }
                let seconds = Date().timeIntervalSince(started)
                let rect = CGRect(
                    x: (detail.rect.minX * Double(full.width)).rounded(), y: (detail.rect.minY * Double(full.height)).rounded(),
                    width: Double(detail.image.width), height: Double(detail.image.height))
                let a = bytes(detail.image), b = bytes(full.cropping(to: rect)!)
                precondition(a.count == b.count, "\(name): size")
                var maximum = 0, total = 0
                var worst = 0, count = 0
                for i in a.indices where i % 4 != 3 { let d = abs(Int(a[i]) - Int(b[i])); if d > maximum { worst = i / 4 }; if d > 8 { count += 1 }; maximum = max(maximum, d); total += d }
                if maximum > 4 { print("  worst at patch (\(worst % detail.image.width), \(worst / detail.image.width)) + origin \(rect.origin), \(count) values over 8") }
                print(String(format: "loupe %@: %dx%d of %dx%d, max %d/255, mean %.3f; %.2fs", name, detail.image.width, detail.image.height, full.width, full.height, maximum, Double(total) / Double(a.count * 3 / 4), seconds))
                precondition(maximum <= 4, "\(name): loupe patch differs from the canvas by \(maximum)")
            }
        }
        print("PASS: loupe patch matches the whole film-edge canvas")

        // Composed-route Darkroom loupe: Original and optical-free 3D LUT patches (both pure rebate
        // and gate/burn-crossing regions) render natively via renderEdgeDetail and match full export.
        let tmpLUTDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "SpektraCam-DetailLUT-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpLUTDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpLUTDir) }
        var cubeText = "LUT_3D_SIZE 9\n"
        for b in 0..<9 { for g in 0..<9 { for r in 0..<9 {
            cubeText += String(
                format: "%.4f %.4f %.4f\n",
                0.04 + 0.92 * Double(r) / 8,
                0.03 + 0.90 * Double(g) / 8,
                0.05 + 0.90 * Double(b) / 8)
        }}}
        let cubeData = Data(cubeText.utf8)
        let lutID = CubeLUT.hash(cubeData)
        try cubeData.write(to: tmpLUTDir.appendingPathComponent(lutID + ".cube"))

        for (label, configure) in [
            ("Original + invertedScan burn", { (r: inout EditRecipe) in
                r.look.enabled = false
                var sel = FilmEdgeSelection(); sel.mode = .manual; sel.manualType = .invertedScan
                r.filmEdgeSelection = sel
                var layout = FilmEdgeLayout.newDefault()
                layout.scanZoom = 0.78
                layout.distress.apply(.leaky)
                layout.distress.leak = 0.9
                layout.distress.burnCoverage = 0.30
                layout.distress.leakPosition = 0.80
                r.filmEdgeLayout = layout
            }),
            ("Original + negativePrint", { (r: inout EditRecipe) in
                r.look.enabled = false
                var sel = FilmEdgeSelection(); sel.mode = .manual; sel.manualType = .negativePrint
                r.filmEdgeSelection = sel
                var layout = FilmEdgeLayout.newDefault()
                layout.printZoom = 0.92
                layout.distress.apply(.lab)
                layout.distress.dust = 0.4
                r.filmEdgeLayout = layout
            }),
            ("Optical-free LUT + invertedScan burn", { (r: inout EditRecipe) in
                r.look.enabled = true; r.look.mode = .lut; r.look.first.id = lutID
                var sel = FilmEdgeSelection(); sel.mode = .manual; sel.manualType = .invertedScan
                r.filmEdgeSelection = sel
                var layout = FilmEdgeLayout.newDefault()
                layout.scanZoom = 0.78
                layout.distress.apply(.leaky)
                layout.distress.burnCoverage = 0.30
                layout.distress.leakPosition = 0.80
                r.filmEdgeLayout = layout
            }),
        ] as [(String, (inout EditRecipe) -> Void)] {
            let worker = PhotoRenderer(
                source: image, directory: directory, data: encoded as Data,
                lutDirectory: tmpLUTDir, previewMaximum: 720)
            var recipe = EditRecipe()
            recipe.flags["camera.auto_exposure"] = false
            recipe.flags["film_render.grain.active"] = false
            recipe.flags["print_render.glare.active"] = false
            recipe.flags["film_render.halation.active"] = false
            recipe.flags["camera.diffusion_filter.active"] = false
            recipe.flags["enlarger.diffusion_filter.active"] = false
            configure(&recipe)
            recipe.crop = recipe.filmEdgeLayout!.constrainedCrop(recipe.crop, imageSize: CGSize(width: width, height: height))
            let full = try await worker.renderFilmEdge(recipe, maximum: nil)
            for visible in [CGRect(x: 0, y: 0, width: 0.24, height: 0.18), CGRect(x: 0.04, y: 0.35, width: 0.25, height: 0.30)] {
                guard let detail = try await worker.renderDetail(recipe, visible: visible, longEdge: 1_000_000, includeFinishing: true)
                else { preconditionFailure("\(label): expected composed loupe patch, got nil") }
                let rect = CGRect(
                    x: (detail.rect.minX * Double(full.width)).rounded(),
                    y: (detail.rect.minY * Double(full.height)).rounded(),
                    width: Double(detail.image.width), height: Double(detail.image.height))
                let a = bytes(detail.image), b = bytes(full.cropping(to: rect)!)
                precondition(a.count == b.count, "\(label): size")
                var maximum = 0
                for i in a.indices where i % 4 != 3 { maximum = max(maximum, abs(Int(a[i]) - Int(b[i]))) }
                print(String(format: "composed loupe %@ %@: max %d/255", label, "\(Int(rect.minX)),\(Int(rect.minY))", maximum))
                precondition(maximum <= 4, "\(label): composed loupe patch differs from export by \(maximum)/255")
            }
        }
        print("PASS: composed-route Darkroom loupe matches full film-edge render")
    }
}
