import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct Checks {
    static func main() throws {
        guard CommandLine.arguments.count > 1 else {
            print("SKIP: supply genuine RAW/JPEG paths with --input")
            return
        }
        for path in CommandLine.arguments.dropFirst() {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            guard let photo = ImportedPhoto.decode(data) else {
                preconditionFailure("Import failed: \(path)")
            }
            var recipe = EditRecipe()
            recipe.temperature = photo.rawTemperature
            let initial = try SourceImageRenderer.prepare(
                data: data, fallback: photo.preview, recipe: recipe, maximum: 1080)
            precondition(max(initial.width, initial.height) <= 1081)
            let nativeExtent: CGRect
            if photo.rawTemperature != nil {
                nativeExtent =
                    CIRAWFilter(imageData: data, identifierHint: nil)!.outputImage!.extent
            } else {
                nativeExtent =
                    CIImage(data: data, options: [.applyOrientationProperty: true])!.extent
            }
            precondition(
                abs(
                    Double(initial.width) / Double(initial.height) - nativeExtent.width
                        / nativeExtent.height) < 0.005,
                "Prepared pixels differ from the native oriented aspect ratio")
            recipe.source.exposureEV = 1
            let brighter = try SourceImageRenderer.prepare(
                data: data, fallback: photo.preview, recipe: recipe, maximum: 1080)
            let cached = try SourceImageRenderer.prepare(
                data: nil, fallback: photo.preview, recipe: recipe,
                maximum: 1080, renderedSource: SourceImageRenderer.image(initial))
            precondition(cached.width == brighter.width && cached.height == brighter.height)
            let largest = zip(cached.pixels, brighter.pixels).reduce(0.0) { result, pair in
                (0..<3).reduce(result) {
                    max($0, Double(abs(pair.0[$1] - pair.1[$1])) / max(1, Double(abs(pair.1[$1]))))
                }
            }
            precondition(
                largest < 0.0001, "Cached proxy changed source color or row order: \(largest)")
            let mean0 =
                initial.pixels.reduce(0.0) { $0 + Double($1.y) } / Double(initial.pixels.count)
            let mean1 =
                brighter.pixels.reduce(0.0) { $0 + Double($1.y) } / Double(brighter.pixels.count)
            precondition(mean1 > mean0 * 1.5, "Source EV was cancelled or clipped")
            if photo.rawTemperature != nil {
                let raw = CIRAWFilter(imageData: data, identifierHint: nil)!
                raw.scaleFactor = Float(
                    min(1, 1080 / max(raw.nativeSize.width, raw.nativeSize.height)))
                var lutRecipe = EditRecipe()
                lutRecipe.look.mode = .lut
                lutRecipe.temperature = photo.rawTemperature
                let rendered = try SourceImageRenderer.prepare(
                    data: data, fallback: photo.preview, recipe: lutRecipe, maximum: 1080)
                let expected = try SourceImageRenderer.prepare(
                    data: nil, fallback: photo.preview, recipe: lutRecipe, maximum: 1080,
                    renderedSource: raw.outputImage!)
                let largest = zip(rendered.pixels, expected.pixels).reduce(Float(0)) {
                    result, pair in
                    (0..<3).reduce(result) { max($0, abs(pair.0[$1] - pair.1[$1])) }
                }
                precondition(
                    largest < 0.0001, "RAW photo-LUT input differs from Apple's default rendering")
                precondition(
                    max(photo.width, photo.height)
                        == Int(max(raw.nativeSize.width, raw.nativeSize.height)),
                    "RAW dimensions came from the embedded preview")
                let displayMean =
                    rendered.pixels.reduce(0.0) { $0 + Double($1.y) }
                    / Double(rendered.pixels.count)
                print(
                    "RAW LUT input matches native default; baseline EV", raw.baselineExposure,
                    "mean linear green, scene", mean0, "rendered", displayMean,
                    "original", photo.width, photo.height)
                recipe.source.exposureEV = 0
                recipe.temperature! += 1500
                let warm = try SourceImageRenderer.prepare(
                    data: data, fallback: photo.preview, recipe: recipe, maximum: 1080)
                precondition(warm.pixels != initial.pixels, "RAW Kelvin did not affect pixels")

                // As Shot exposure preserves native RAW baselineExposure & ProfileGainTableMap (localToneMapAmount),
                // while metered exposure zeroes both, and toggling back reproduces exact linear means.
                if let description = PhotoSource.describe(data) {
                    precondition(description.hasExposureCalibration, "Expected RAW to report exposure calibration")
                }
                if abs(raw.baselineExposure) > 0.02 || raw.localToneMapAmount > 0.01 {
                    var asShotRecipe = EditRecipe()
                    asShotRecipe.temperature = photo.rawTemperature
                    asShotRecipe.flags["camera.auto_exposure"] = false
                    var meteredRecipe = EditRecipe()
                    meteredRecipe.temperature = photo.rawTemperature
                    meteredRecipe.flags["camera.auto_exposure"] = true
                    let meteredFirst = try SourceImageRenderer.prepare(
                        data: data, fallback: photo.preview, recipe: meteredRecipe, maximum: 1080)
                    let asShotPrepared = try SourceImageRenderer.prepare(
                        data: data, fallback: photo.preview, recipe: asShotRecipe, maximum: 1080)
                    let meteredAgain = try SourceImageRenderer.prepare(
                        data: data, fallback: photo.preview, recipe: meteredRecipe, maximum: 1080)
                    let meanMetered = meteredFirst.pixels.reduce(0.0) { $0 + Double($1.y) } / Double(meteredFirst.pixels.count)
                    let meanAsShot = asShotPrepared.pixels.reduce(0.0) { $0 + Double($1.y) } / Double(asShotPrepared.pixels.count)
                    let calibrated = PhotoSource.asShotRAWCalibration(
                        data, baselineExposure: raw.baselineExposure, localToneMapAmount: raw.localToneMapAmount)
                    let ratio = meanAsShot / max(meanMetered, 1e-9)
                    if calibrated.localToneMapAmount > 0.01 {
                        precondition(
                            abs(meanAsShot - meanMetered) > 0.005,
                            "Calibrated LTM As-Shot should apply baseline/LTM calibration: \(meanAsShot) vs \(meanMetered)")
                    } else {
                        let expectedRatio = pow(2.0, Double(calibrated.baselineExposure))
                        precondition(
                            abs(ratio - expectedRatio) < 0.05 * max(1.0, expectedRatio),
                            "As-shot calibrated baseline EV ratio mismatch: \(ratio) vs \(expectedRatio)")
                    }
                    var asShotPlus1 = asShotRecipe
                    asShotPlus1.source.exposureEV = 1
                    let plus1Prepared = try SourceImageRenderer.prepare(
                        data: data, fallback: photo.preview, recipe: asShotPlus1, maximum: 1080)
                    let meanPlus1 = plus1Prepared.pixels.reduce(0.0) { $0 + Double($1.y) } / Double(plus1Prepared.pixels.count)
                    let evRatio = meanPlus1 / max(meanAsShot, 1e-9)
                    precondition(
                        evRatio > 1.75 && evRatio < 2.25,
                        "As-Shot +1 EV linearity mismatch: \(evRatio)")
                    precondition(
                        meteredAgain.pixels == meteredFirst.pixels,
                        "Toggling As Shot on cached RAW decoder mutated subsequent metered output")
                }
            }
            let type =
                CGImageSourceGetType(CGImageSourceCreateWithData(data as CFData, nil)!)! as String
            print(
                URL(fileURLWithPath: path).lastPathComponent, type, "RAW",
                photo.rawTemperature as Any,
                "oriented", initial.width, initial.height, "EV brightness ratio", mean1 / mean0)
        }
        // Check matched 48 MP ProRAW (9A4EE689) vs 12 MP Bayer RAW (C5DE4FB3) scene luminance parity if both passed.
        let byName = Dictionary(
            CommandLine.arguments.dropFirst().map { (URL(fileURLWithPath: $0).lastPathComponent, $0) },
            uniquingKeysWith: { first, _ in first })
        func luminanceQuantiles(_ input: SourceImageRenderer.Input) -> (median: Double, p99: Double) {
            let ys = input.pixels.map { 0.2126 * Double($0.x) + 0.7152 * Double($0.y) + 0.0722 * Double($0.z) }.sorted()
            return (ys[ys.count / 2], ys[Int(Double(ys.count - 1) * 0.99)])
        }
        func embeddedPreviewMedian(_ data: Data) -> Double? {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 512,
                  ] as CFDictionary)
            else { return nil }
            var r = EditRecipe(); r.flags["camera.auto_exposure"] = false
            guard let prep = try? SourceImageRenderer.prepare(
                data: nil, fallback: thumb, recipe: r, maximum: 512, renderedSource: CIImage(cgImage: thumb))
            else { return nil }
            return luminanceQuantiles(prep).median
        }
        if let pro48Key = byName.keys.first(where: { $0.hasPrefix("9A4EE689") }),
           let bayerKey = byName.keys.first(where: { $0.hasPrefix("C5DE4FB3") }),
           let pro48Data = try? Data(contentsOf: URL(fileURLWithPath: byName[pro48Key]!)),
           let bayerData = try? Data(contentsOf: URL(fileURLWithPath: byName[bayerKey]!)),
           let pro48Photo = ImportedPhoto.decode(pro48Data),
           let bayerPhoto = ImportedPhoto.decode(bayerData)
        {
            var r48 = EditRecipe(); r48.temperature = pro48Photo.rawTemperature; r48.flags["camera.auto_exposure"] = false
            var r12 = EditRecipe(); r12.temperature = bayerPhoto.rawTemperature; r12.flags["camera.auto_exposure"] = false
            let p48 = try SourceImageRenderer.prepare(data: pro48Data, fallback: pro48Photo.preview, recipe: r48, maximum: 512)
            let p12 = try SourceImageRenderer.prepare(data: bayerData, fallback: bayerPhoto.preview, recipe: r12, maximum: 512)
            let med48 = luminanceQuantiles(p48).median
            let med12 = luminanceQuantiles(p12).median
            let diffEV = abs(log2(max(med48, 1e-6) / max(med12, 1e-6)))
            precondition(diffEV < 0.08, "ProRAW vs Bayer matched-scene As-Shot diverged by \(diffEV) EV (\(med48) vs \(med12))")
            print("Matched ProRAW vs Bayer As-Shot medianY:", med48, "vs", med12, "ΔEV:", diffEV)
        }
        if let highContrastKey = byName.keys.first(where: { $0.hasPrefix("BC715DAC") }),
           let data = try? Data(contentsOf: URL(fileURLWithPath: byName[highContrastKey]!)),
           let photo = ImportedPhoto.decode(data),
           let raw = CIRAWFilter(imageData: data, identifierHint: nil),
           let thumbMed = embeddedPreviewMedian(data)
        {
            let cal = PhotoSource.asShotRAWCalibration(
                data, baselineExposure: raw.baselineExposure, localToneMapAmount: raw.localToneMapAmount)
            precondition(cal.localToneMapAmount > 0.99, "BC715DAC ProRAW must keep localToneMapAmount active")
            var r = EditRecipe(); r.temperature = photo.rawTemperature; r.flags["camera.auto_exposure"] = false
            let p = try SourceImageRenderer.prepare(data: data, fallback: photo.preview, recipe: r, maximum: 512)
            let q = luminanceQuantiles(p)
            let diffEV = abs(log2(max(q.median, 1e-6) / max(thumbMed, 1e-6)))
            precondition(diffEV < 0.15, "BC715DAC As-Shot median diverged from embedded preview by \(diffEV) EV (\(q.median) vs \(thumbMed))")
            precondition(q.p99 < 1.0, "BC715DAC As-Shot highlights blew out: p99=\(q.p99)")
            print("BC715DAC ProRAW As-Shot medianY:", q.median, "vs thumb:", thumbMed, "p99:", q.p99)
        }
        if let negBaselineKey = byName.keys.first(where: { $0.hasPrefix("F00EBB3F") }),
           let data = try? Data(contentsOf: URL(fileURLWithPath: byName[negBaselineKey]!)),
           let photo = ImportedPhoto.decode(data),
           let raw = CIRAWFilter(imageData: data, identifierHint: nil),
           let thumbMed = embeddedPreviewMedian(data)
        {
            let cal = PhotoSource.asShotRAWCalibration(
                data, baselineExposure: raw.baselineExposure, localToneMapAmount: raw.localToneMapAmount)
            precondition(cal.localToneMapAmount > 0.99, "F00EBB3F ProRAW must keep localToneMapAmount active")
            var r = EditRecipe(); r.temperature = photo.rawTemperature; r.flags["camera.auto_exposure"] = false
            let p = try SourceImageRenderer.prepare(data: data, fallback: photo.preview, recipe: r, maximum: 512)
            let q = luminanceQuantiles(p)
            let diffEV = abs(log2(max(q.median, 1e-6) / max(thumbMed, 1e-6)))
            precondition(diffEV < 0.45, "F00EBB3F As-Shot median underexposed vs embedded preview by \(diffEV) EV (\(q.median) vs \(thumbMed))")
            print("F00EBB3F ProRAW As-Shot medianY:", q.median, "vs thumb:", thumbMed, "ΔEV:", diffEV)
        }
        if let nightKey = byName.keys.first(where: { $0.hasPrefix("E5487BE3") }),
           let data = try? Data(contentsOf: URL(fileURLWithPath: byName[nightKey]!)),
           let photo = ImportedPhoto.decode(data),
           let raw = CIRAWFilter(imageData: data, identifierHint: nil)
        {
            let cal = PhotoSource.asShotRAWCalibration(
                data, baselineExposure: raw.baselineExposure, localToneMapAmount: raw.localToneMapAmount)
            precondition(cal.localToneMapAmount > 0.99, "E5487BE3 night ProRAW must keep localToneMapAmount active")
            var r = EditRecipe(); r.temperature = photo.rawTemperature; r.flags["camera.auto_exposure"] = false
            let p = try SourceImageRenderer.prepare(data: data, fallback: photo.preview, recipe: r, maximum: 512)
            let q = luminanceQuantiles(p)
            precondition(q.p99 < 0.8, "E5487BE3 night As-Shot highlights blew out: p99=\(q.p99)")
            print("E5487BE3 night ProRAW As-Shot medianY:", q.median, "p99:", q.p99)
        }
        print(
            "PASS: provided files decode with upright pixels and source exposure; genuine RAW Kelvin affects decoded data"
        )
    }
}
