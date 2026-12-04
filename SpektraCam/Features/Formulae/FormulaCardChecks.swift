#if DEBUG && targetEnvironment(simulator)
import UIKit

/// A card's code must read back as the formula it was made from, through the detector that
/// reads a saved card, at the sizes and compression a shared picture ends up with. Runs only
/// in the isolated UI-test library; the cards and a report are written to a host folder.
@MainActor enum FormulaCardChecks {
    static func run(_ library: PhotoLibrary) async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--ui-test-library"), let option = args.firstIndex(of: "--check-formula-card"),
            option + 1 < args.count
        else { return }
        let folder = URL(fileURLWithPath: args[option + 1])
        var report: [String: Any] = [:]
        do {
            try await check(library, folder: folder, report: &report)
            report["result"] = "PASS"
        } catch {
            report["result"] = "FAIL"
            report["error"] = String(describing: error)
        }
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("report.json"), options: .atomic)
    }
    private struct Failed: Error, CustomStringConvertible { let description: String }
    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failed(description: message) }
    }
    private static func scaled(_ image: UIImage, width: CGFloat) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: (width * image.size.height / image.size.width).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    private static func cornerRGB(_ image: UIImage) -> (Int, Int, Int)? {
        guard let cg = image.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        // Sample top-left pixel (4, 4) via 1x1 crop
        guard let crop = cg.cropping(to: CGRect(x: 4, y: 4, width: 1, height: 1)) else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(px[0]), Int(px[1]), Int(px[2]))
    }

    private static func check(_ library: PhotoLibrary, folder: URL, report: inout [String: Any]) async throws {
        try require(FormulaCardFont.isInterAvailable, "Bundled Inter-VF.ttf font was not registered")

        var look = EditRecipe()
        look.filmID = "fujifilm_c200"
        look.printID = "fujifilm_crystal_archive_typeii"
        look.tone.contrast = 1.15
        look.tone.exposureEV = 0.5
        look.source.warmth = 12
        look.flags["film_render.grain.active"] = false
        look.numbers["enlarger.y_filter_shift"] = 7
        look.numbers["film_render.halation.halation_amount"] = 0.5
        look.removeDefaultOverrides()
        var bordered = look
        bordered.printLayout = PrintLayout.enlargerDefault
        bordered.filmEdgeLayout = FilmEdgeLayout.newDefault()

        // 132-parameter + Dual-LUT + Darkroom + DateBack torture formula
        let lut1 = String(repeating: "a1b2c3d4", count: 8)
        let lut2 = String(repeating: "f0e1d2c3", count: 8)
        var torture = bordered
        torture.look.mode = .lut
        torture.look.first = .init(id: lut1, mix: 0.85)
        torture.look.second = .init(id: lut2, mix: 0.45)
        torture.look.effectsStockID = "kodak_portra_800"
        for (i, field) in ParameterDefinition.catalog.enumerated() {
            if let d = field.defaultNumber {
                torture.numbers[field.id] = d + Double((i % 7) + 1) * field.step
            } else if let b = field.defaultFlag {
                torture.flags[field.id] = !b
            } else if let c = field.defaultChoice, let alt = field.options.first(where: { $0 != c }) {
                torture.choices[field.id] = alt
            }
        }
        var db = DateBackConfig()
        db.enabled = true; db.dualDateAndCaption = true; db.content = .kanjiYYMMDD
        db.autoboyPhrase = .seasonsGreeting; db.intensity = 0.35; db.scale = 1.12
        torture.dateBack = db

        var framed = look
        framed.crop.setAspect(.panorama135, imageAspect: 4.0 / 3.0)

        let savedFormulae = [
            try Formula(
                name: "Tungsten night",
                note: "f/8 · 1/60, corner shop under sodium streetlamps with warm highlight rolloff.",
                parts: [.look, .exposure], from: look, luts: []),
            try Formula(
                name: "XPan Borderless",
                note: "Centered 135 panorama frame without film edge.",
                parts: [.look, .frame], from: framed, luts: []),
            try Formula(
                name: "Contact strip",
                note: "Enlarger 5×7 print on F·CA II with natural gate and lab-scan handling.",
                parts: [.look, .darkroom], from: bordered, luts: []),
            try Formula(
                name: "Torture 132",
                note: "All 132 catalog parameters modified + dual 3D LUTs + film edge + dual LED date back.",
                parts: [.look, .exposure, .darkroom], from: torture,
                luts: [
                    .init(id: lut1, name: "Kodak 2383 Print D65", size: 65),
                    .init(id: lut2, name: "Highlight Softness", size: 33),
                ]),
        ]
        var links: [String: String] = [:]
        var sizes: [String: Any] = [:]

        // Verify all 6 Built-in starter formulae generate valid scannable QR codes via linkSourceData(for:).
        for builtIn in BuiltInFormulae.all {
            let stored = try library.formulae.linkSourceData(for: builtIn)
            let link = try FormulaLink.url(for: stored).absoluteString
            let code = FormulaCode(link)
            try require(code != nil, "Built-in \(builtIn.name): failed to generate FormulaCode")
            let card = FormulaCard(
                name: builtIn.name, note: builtIn.note, process: FormulaProcess(builtIn, luts: library.luts),
                code: code, photo: nil)
            guard let image = card.image(), let png = image.pngData() else {
                throw Failed(description: "Built-in \(builtIn.name): card did not render")
            }
            let read = try Formula(data: FormulaCode.file(inImage: png))
            try require(read == builtIn, "Built-in \(builtIn.name): card QR read back another formula")
            if builtIn.name == "Autoboy '98 QD" {
                try png.write(to: folder.appendingPathComponent("BuiltIn-Autoboy-98-QD.png"), options: .atomic)
                sizes["BuiltIn-Autoboy-98-QD"] = [
                    "modules": code!.side, "characters": link.utf8.count,
                    "pixelsPerModule": FormulaCodeView.pitch(code!, side: FormulaCard.codeSide, pixelScale: FormulaCard.exportScale)
                        * FormulaCard.exportScale,
                ]
            }
        }

        for formula in savedFormulae {
            try await library.formulae.save(formula)
            let stored = try library.formulae.linkSourceData(for: formula)
            let link = try FormulaLink.url(for: stored).absoluteString
            links[formula.name] = link
            let code = FormulaCode(link)
            try require(code != nil, formula.name + ": the link does not fit a code")
            var picture: UIImage?
            if let photo = library.photos.first,
               formula.problem(luts: library.luts) == nil,
               let preview = library.preview(photo, applying: formula)
            {
                picture = UIImage(cgImage: try await library.images.image(preview, thumbnail: false))
            }
            for (suffix, photo) in [("", nil), ("-photo", picture)] where suffix.isEmpty || photo != nil {
                let card = FormulaCard(
                    name: formula.name, note: formula.note, process: FormulaProcess(formula, luts: library.luts),
                    code: code, photo: photo)
                guard let image = card.image(), let png = image.pngData() else {
                    throw Failed(description: formula.name + ": the card did not render")
                }
                try require(
                    image.size.width * image.scale == 1080 && image.size.height * image.scale == 1350,
                    "The card is not 1080 × 1350")
                if let rgb = cornerRGB(image) {
                    try require(
                        abs(rgb.0 - 247) <= 2 && abs(rgb.1 - 246) <= 2 && abs(rgb.2 - 241) <= 2,
                        "Card paper ground did not match #F7F6F1: \(rgb)")
                }
                try png.write(to: folder.appendingPathComponent(formula.name + suffix + ".png"), options: .atomic)
                // The saved picture, through the same reader an import uses.
                let read = try Formula(data: FormulaCode.file(inImage: png))
                try require(read == library.formulae.formula(formula.id), formula.name + ": the code read back another formula")
                try require(
                    await library.formulae.arrival(of: FormulaCode.file(inImage: png)) == .same,
                    formula.name + ": its own card was not recognised")
                // Shared pictures are shrunk and recompressed.
                var reads: [String] = []
                for width in [720.0, 540.0, 432.0] {
                    if let small = scaled(image, width: width), FormulaCode.read(small).contains(link) {
                        reads.append("\(Int(width)) px")
                    }
                }
                if let jpeg = image.jpegData(compressionQuality: 0.5), (try? FormulaCode.file(inImage: jpeg)) == stored.linked {
                    reads.append("JPEG 50 %")
                }
                let needs540 = code!.side <= FormulaCode.coarseSide
                try require(
                    reads.contains("720 px") && reads.contains("JPEG 50 %") && (!needs540 || reads.contains("540 px")),
                    formula.name + suffix + ": only read at " + reads.joined(separator: ", "))
                sizes[formula.name + suffix] = [
                    "modules": code!.side, "characters": link.utf8.count, "alsoReadAt": reads,
                    "pixelsPerModule": FormulaCodeView.pitch(code!, side: FormulaCard.codeSide, pixelScale: FormulaCard.exportScale)
                        * FormulaCard.exportScale,
                ]
            }
        }
        report["links"] = links
        report["cards"] = sizes
    }
}
private extension Data {
    /// This file as a link would deliver it.
    var linked: Data? { (try? FormulaLink.url(for: self)).flatMap { try? FormulaLink.file(from: $0.absoluteString) } }
}
#endif
