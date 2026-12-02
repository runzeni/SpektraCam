import CoreGraphics
import Foundation
import simd

/// Clean-room spectral LED-to-emulsion Date & Data Back renderer.
/// Renders slanted 7-segment SDF and 5x7 dot-matrix glyphs at physical gate millimetre scales.
nonisolated enum DateBackRenderer {
    // MARK: - Spectral LED Emission & Emulsion Response

    /// Spectral exposure multiplier (normalized to equal-luminance white = 1) for scene-linear injection.
    static func spectralWeights(
        tone: DateBackConfig.LEDTone, library: ModelLibrary?, filmID: String
    ) -> SIMD3<Float> {
        let baseSRGB = sRGBWeights(tone: tone)
        guard let library,
            let profile = library.index.profiles[filmID] ?? library.index.profiles["kodak_portra_400"],
            let illuminant = profile.referenceIlluminant,
            !library.index.wavelengths.isEmpty,
            profile.sensitivity.count == library.index.wavelengths.count,
            illuminant.count == library.index.wavelengths.count
        else {
            return baseSRGB
        }
        let wavelengths = library.index.wavelengths
        var neutralSum = SIMD3<Double>.zero
        var ledSum = SIMD3<Double>.zero
        for i in wavelengths.indices {
            let w = wavelengths[i]
            let sens = ModelLibrary.vector(profile.sensitivity[i])
            neutralSum += sens * illuminant[i]
            ledSum += sens * ledSPD(wavelength: w, tone: tone)
        }
        guard neutralSum.x > 0, neutralSum.y > 0, neutralSum.z > 0 else { return baseSRGB }
        let ratio = ledSum / neutralSum
        let peak = max(ratio.x, max(ratio.y, ratio.z))
        guard peak > 1e-6 else { return baseSRGB }
        let norm = ratio / peak
        // Blend minor optical cross-talk so high-intensity core naturally warms/yellows on negative stocks.
        let floorLeak = tone == .warmLamp2400K ? 0.08 : 0.025
        return SIMD3<Float>(
            Float(max(norm.x, floorLeak)),
            Float(max(norm.y, floorLeak * 0.7)),
            Float(max(norm.z, floorLeak * 0.25))
        )
    }

    static func sRGBWeights(tone: DateBackConfig.LEDTone) -> SIMD3<Float> {
        switch tone {
        case .amber592nm: SIMD3<Float>(1.0, 0.56, 0.05)
        case .orangeRed612nm: SIMD3<Float>(1.0, 0.28, 0.025)
        case .deepRed630nm: SIMD3<Float>(1.0, 0.11, 0.015)
        case .warmLamp2400K: SIMD3<Float>(1.0, 0.68, 0.26)
        }
    }

    private static func ledSPD(wavelength w: Double, tone: DateBackConfig.LEDTone) -> Double {
        switch tone {
        case .amber592nm:
            return exp(-0.5 * pow((w - 592.0) / 8.5, 2))
        case .orangeRed612nm:
            return exp(-0.5 * pow((w - 612.0) / 8.5, 2))
        case .deepRed630nm:
            return exp(-0.5 * pow((w - 630.0) / 9.0, 2))
        case .warmLamp2400K:
            // Planck's law normalized near 560 nm.
            let c2 = 1.4388e7 / 2400.0
            let w5 = pow(max(w, 300.0), 5)
            let b = 1.0 / (w5 * (exp(c2 / max(w, 300.0)) - 1.0))
            let ref = 1.0 / (pow(560.0, 5) * (exp(c2 / 560.0) - 1.0))
            return b / ref
        }
    }

    // MARK: - Scene Linear Exposure Injection (Pre-Film Emulsion & LUT Stage)

    static func exposeLinear(
        _ input: SourceImageRenderer.Input,
        config: DateBackConfig,
        recipe: EditRecipe,
        captureDate: Date?,
        metadata: PhotoMetadata?,
        library: ModelLibrary?,
        sceneExposureScale: Double,
        isLinearScene: Bool,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) throws -> SourceImageRenderer.Input {
        guard config.isActiveInFrame else { return input }
        let text = config.formattedText(captureDate: captureDate, metadata: metadata)
        guard !text.isEmpty else { return input }

        let style = config.resolvedStyle
        let w = input.width, h = input.height
        guard w >= 16, h >= 16 else { return input }

        // Oriented pixel dimensions after quarter turns (ignoring small straighten angle for placement).
        let quarterTurns = ((recipe.geometry.quarterTurns % 4) + 4) % 4
        let orientedW = quarterTurns % 2 == 0 ? Double(w) : Double(h)
        let orientedH = quarterTurns % 2 == 0 ? Double(h) : Double(w)
        let cropRect = recipe.crop.pixelRect(in: CGSize(width: orientedW, height: orientedH))
        guard cropRect.width >= 32, cropRect.height >= 32 else { return input }

        let longPx = max(cropRect.width, cropRect.height)
        let charHeightMm: Double =
            switch style {
            case .classic7Seg: 1.85
            case .micro7Seg: 1.32
            case .dotMatrix5x7, .rebate135EXIF, .rebate120EXIF: 1.58
            }
        // On 36 mm full-frame gate, charHeightMm / 36 gives natural physical scale.
        let charHeightPx = max(7.0, longPx * (charHeightMm / 36.0))
        let aspectGlyph = style == .dotMatrix5x7 ? 0.62 : 0.56
        let advanceFactor = style == .dotMatrix5x7 ? 1.24 : 1.30
        let charAdvancePx = charHeightPx * aspectGlyph * advanceFactor
        let stampWidthPx = max(1.0, Double(text.count) * charAdvancePx)
        let stampHeightPx = charHeightPx
        let marginPx = max(6.0, longPx * (1.5 / 36.0))
        let haloPadPx = max(3.0, charHeightPx * (0.28 + 0.35 * config.glow))

        let isPortrait = cropRect.height > cropRect.width
        let rotatedVertical = isPortrait && config.cameraFixedVerticalRotation

        // Compute normalized oriented box center & basis axes in oriented pixel space.
        let boxCenterX: Double
        let boxCenterY: Double
        // Unit basis vectors (axisX along string read direction, axisY down inside glyph) in oriented pixels.
        let axisX: SIMD2<Double>
        let axisY: SIMD2<Double>
        if rotatedVertical {
            // Rotated 90° CCW along right edge when BottomRight, left edge when BottomLeft.
            axisX = SIMD2(0, -1)
            axisY = SIMD2(1, 0)
            switch config.corner {
            case .bottomRight:
                boxCenterX = cropRect.maxX - marginPx - stampHeightPx * 0.5
                boxCenterY = cropRect.maxY - marginPx - stampWidthPx * 0.5
            case .bottomLeft:
                boxCenterX = cropRect.minX + marginPx + stampHeightPx * 0.5
                boxCenterY = cropRect.maxY - marginPx - stampWidthPx * 0.5
            }
        } else {
            axisX = SIMD2(1, 0)
            axisY = SIMD2(0, 1)
            switch config.corner {
            case .bottomRight:
                boxCenterX = cropRect.maxX - marginPx - stampWidthPx * 0.5
                boxCenterY = cropRect.maxY - marginPx - stampHeightPx * 0.5
            case .bottomLeft:
                boxCenterX = cropRect.minX + marginPx + stampWidthPx * 0.5
                boxCenterY = cropRect.maxY - marginPx - stampHeightPx * 0.5
            }
        }

        // Map oriented box corners -> source buffer integer bounding box so we only touch ~1-3% of pixels!
        let halfSpanX = stampWidthPx * 0.5 + haloPadPx
        let halfSpanY = stampHeightPx * 0.5 + haloPadPx
        var sxMin = w - 1, sxMax = 0, syMin = h - 1, syMax = 0
        for sxSign in [-1.0, 1.0] {
            for sySign in [-1.0, 1.0] {
                let ox = boxCenterX + axisX.x * (sxSign * halfSpanX) + axisY.x * (sySign * halfSpanY)
                let oy = boxCenterY + axisX.y * (sxSign * halfSpanX) + axisY.y * (sySign * halfSpanY)
                let normOriented = CGPoint(x: ox / orientedW, y: oy / orientedH)
                let normSource = recipe.geometry.unoriented(normOriented)
                let px = Int(floor(normSource.x * Double(w)))
                let py = Int(floor(normSource.y * Double(h)))
                sxMin = min(sxMin, max(0, px))
                sxMax = max(sxMax, min(w - 1, px + 1))
                syMin = min(syMin, max(0, py))
                syMax = max(syMax, min(h - 1, py + 1))
            }
        }
        guard sxMin <= sxMax, syMin <= syMax else { return input }

        let activeFilm = recipe.look.mode == .lut ? recipe.lutEffectsStockID : recipe.filmID
        let weights = isLinearScene
            ? spectralWeights(tone: config.ledTone, library: library, filmID: activeFilm)
            : sRGBWeights(tone: config.ledTone)
        let evMultiplier = Float(pow(2.0, min(max(config.intensity, -2.0), 2.0)))
        let baseLevel: Float = isLinearScene
            ? Float(1.65 / max(sceneExposureScale, 1e-6)) * evMultiplier
            : 1.35 * evMultiplier
        let ledGain = weights * baseLevel
        let glowAmount = Float(min(max(config.glow, 0), 1))

        let glyphCount = text.count
        let chars = Array(text)
        let strokeRadiusNorm: Double = style == .micro7Seg ? 0.068 : 0.095
        let haloScalePx = max(1.2, charHeightPx * (0.09 + 0.16 * Double(glowAmount)))

        @inline(__always) func sampleIntensity(sourceX: Int, sourceY: Int) -> Float {
            let normSource = CGPoint(
                x: (Double(sourceX) + 0.5) / Double(w),
                y: (Double(sourceY) + 0.5) / Double(h))
            let normOriented = recipe.geometry.oriented(normSource)
            let ox = normOriented.x * orientedW
            let oy = normOriented.y * orientedH
            let dx = ox - boxCenterX
            let dy = oy - boxCenterY
            let localX = dx * axisX.x + dy * axisX.y + stampWidthPx * 0.5
            let localY = dx * axisY.x + dy * axisY.y + stampHeightPx * 0.5

            guard localX >= -haloPadPx, localX <= stampWidthPx + haloPadPx,
                  localY >= -haloPadPx, localY <= stampHeightPx + haloPadPx
            else { return 0 }

            let charFloat = localX / charAdvancePx
            let i0 = max(0, Int(floor(charFloat)) - 1)
            let i1 = min(glyphCount - 1, Int(floor(charFloat)) + 1)
            var minDistPx = Double.infinity
            let cellWidthPx = charHeightPx * aspectGlyph
            for idx in i0...i1 {
                let gx = (localX - Double(idx) * charAdvancePx) / cellWidthPx
                let gy = localY / charHeightPx
                let dNorm: Double
                if style == .dotMatrix5x7 {
                    dNorm = dotMatrixSDF(char: chars[idx], gx: gx, gy: gy)
                } else {
                    dNorm = sevenSegmentSDF(char: chars[idx], gx: gx, gy: gy, stroke: strokeRadiusNorm)
                }
                let dPx = dNorm * charHeightPx
                if dPx < minDistPx { minDistPx = dPx }
            }
            guard minDistPx.isFinite else { return 0 }
            let core = Float(smoothStep(edge0: 0.75, edge1: -0.55, x: minDistPx))
            let positiveDist = max(0.0, minDistPx)
            let halo = Float(exp(-(positiveDist * positiveDist) / (2.0 * haloScalePx * haloScalePx))) * (0.28 * glowAmount)
            return min(1.0, core + halo * (1.0 - core * 0.6))
        }

        let boxW = sxMax - sxMin + 1

        if let existingStore = input.store {
            let copy = try existingStore.cloned()
            let halfOutput = existingStore.format == .half
            var row = [SIMD4<Float>](repeating: .zero, count: boxW)
            for y in syMin...syMax {
                if (y - syMin) % 32 == 0, isCancelled?() == true { throw CancellationError() }
                let ptr = copy.base.advanced(by: y * copy.rowBytes)
                for x in sxMin...sxMax {
                    let coverage = sampleIntensity(sourceX: x, sourceY: y)
                    let base: SIMD4<Float>
                    if halfOutput {
                        let h4 = ptr.assumingMemoryBound(to: SIMD4<UInt16>.self)[x]
                        base = SIMD4(Float(Float16(bitPattern: h4.x)), Float(Float16(bitPattern: h4.y)), Float(Float16(bitPattern: h4.z)), Float(Float16(bitPattern: h4.w)))
                    } else {
                        base = ptr.assumingMemoryBound(to: SIMD4<Float>.self)[x]
                    }
                    if coverage <= 1e-4 {
                        row[x - sxMin] = base
                    } else {
                        let delta = ledGain * coverage
                        row[x - sxMin] = SIMD4(
                            base.x + delta.x, base.y + delta.y, base.z + delta.z, base.w)
                    }
                }
                row.withUnsafeBufferPointer { buf in
                    copy.write(x: sxMin, y: y, width: boxW, height: 1, from: buf.baseAddress!, sourceRowBytes: boxW * 16)
                }
            }
            return SourceImageRenderer.Input(pixels: [], width: w, height: h, store: copy)
        }

        var pixels = input.pixels
        for y in syMin...syMax {
            if (y - syMin) % 32 == 0, isCancelled?() == true { throw CancellationError() }
            let rowBase = y * w
            for x in sxMin...sxMax {
                let coverage = sampleIntensity(sourceX: x, sourceY: y)
                guard coverage > 1e-4 else { continue }
                let idx = rowBase + x
                let p = pixels[idx]
                let delta = ledGain * coverage
                pixels[idx] = SIMD4(p.x + delta.x, p.y + delta.y, p.z + delta.z, p.w)
            }
        }
        return SourceImageRenderer.Input(pixels: pixels, width: w, height: h, store: nil)
    }

    // MARK: - Film Rebate EXIF / Caption Imprint (135 & 120)

    static func imprintRebateIfNeeded(
        _ image: CGImage,
        geometry: FilmEdgeGeometry,
        config: DateBackConfig?,
        captureDate: Date?,
        metadata: PhotoMetadata?
    ) throws -> CGImage {
        guard let config, config.isActiveRebate else { return image }
        let isCompatible =
            (config.resolvedStyle == .rebate135EXIF && geometry.format == .film35)
            || (config.resolvedStyle == .rebate120EXIF && geometry.format == .roll120)
        guard isCompatible else { return image }
        let text = config.formattedText(captureDate: captureDate, metadata: metadata)
        guard !text.isEmpty else { return image }

        let w = image.width, h = image.height
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let dataPtr = ctx.data
        else { throw PhotoExporter.Failure.render }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let out = dataPtr.assumingMemoryBound(to: UInt8.self)

        let mm = geometry.millimetersPerPixel
        let charHeightPx = max(7.0, 1.35 / mm)
        let charAdvancePx = charHeightPx * 0.62 * 1.24
        let totalWidthPx = Double(text.count) * charAdvancePx
        let offsetPx = (geometry.format == .film35 ? 1.15 : 1.55) / mm
        let centerCanvasY = min(Double(h) - charHeightPx * 0.8, Double(geometry.gate.maxY) + offsetPx + charHeightPx * 0.5)
        let startCanvasX = (Double(w) - totalWidthPx) * 0.5

        let rgb = sRGBWeights(tone: config.ledTone)
        let mult = min(max(Float(pow(2.0, config.intensity * 0.6)), 0.35), 2.2)
        let rCol = UInt8(min(max(rgb.x * 255 * mult, 0), 255))
        let gCol = UInt8(min(max(rgb.y * 255 * mult, 0), 255))
        let bCol = UInt8(min(max(rgb.z * 255 * mult, 0), 255))
        let chars = Array(text)
        let haloPad = max(2.0, charHeightPx * 0.35)
        let y0 = max(0, Int(floor(centerCanvasY - charHeightPx * 0.6 - haloPad)))
        let y1 = min(h - 1, Int(ceil(centerCanvasY + charHeightPx * 0.6 + haloPad)))
        let x0 = max(0, Int(floor(startCanvasX - haloPad)))
        let x1 = min(w - 1, Int(ceil(startCanvasX + totalWidthPx + haloPad)))
        guard x0 <= x1, y0 <= y1 else { return image }

        for y in y0...y1 {
            let gy = (Double(y) - (centerCanvasY - charHeightPx * 0.5)) / charHeightPx
            for x in x0...x1 {
                let lx = Double(x) - startCanvasX
                let idxFloat = lx / charAdvancePx
                let c0 = max(0, Int(floor(idxFloat)) - 1)
                let c1 = min(chars.count - 1, Int(floor(idxFloat)) + 1)
                var best = Double.infinity
                for ci in c0...c1 {
                    let gx = (lx - Double(ci) * charAdvancePx) / (charHeightPx * 0.62)
                    best = min(best, dotMatrixSDF(char: chars[ci], gx: gx, gy: gy))
                }
                let dPx = best * charHeightPx
                let alpha = smoothStep(edge0: 0.75, edge1: -0.5, x: dPx)
                guard alpha > 0.01 else { continue }
                let px = (y * w + x) * 4
                let a = Float(alpha)
                out[px + 0] = UInt8(min(255, Int(Float(out[px + 0]) * (1 - a * 0.65) + Float(rCol) * a)))
                out[px + 1] = UInt8(min(255, Int(Float(out[px + 1]) * (1 - a * 0.65) + Float(gCol) * a)))
                out[px + 2] = UInt8(min(255, Int(Float(out[px + 2]) * (1 - a * 0.65) + Float(bCol) * a)))
            }
        }
        return ctx.makeImage() ?? image
    }

    // MARK: - Analytic SDF Primitives

    private static func smoothStep(edge0: Double, edge1: Double, x: Double) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    private static func capsuleDistance(
        _ px: Double, _ py: Double, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double
    ) -> Double {
        let pax = px - ax, pay = py - ay
        let bax = bx - ax, bay = by - ay
        let denom = bax * bax + bay * bay
        let h = denom > 1e-12 ? min(max((pax * bax + pay * bay) / denom, 0.0), 1.0) : 0.0
        return hypot(pax - bax * h, pay - bay * h)
    }

    /// 7-segment display SDF in normalized [0,1]x[0,1] glyph box with slight quartz slant.
    private static func sevenSegmentSDF(
        char: Character, gx rawX: Double, gy: Double, stroke: Double
    ) -> Double {
        // Apply 7.5-degree right italic slant relative to baseline center.
        let gx = rawX + (gy - 0.5) * 0.13
        switch char {
        case " ":
            return 10.0
        case "'":
            return capsuleDistance(gx, gy, 0.52, 0.08, 0.44, 0.28) - stroke * 0.9
        case ".":
            return hypot(gx - 0.50, gy - 0.88) - stroke * 1.15
        case ":":
            let d1 = hypot(gx - 0.50, gy - 0.34)
            let d2 = hypot(gx - 0.50, gy - 0.68)
            return min(d1, d2) - stroke * 1.05
        case "-":
            return capsuleDistance(gx, gy, 0.24, 0.50, 0.76, 0.50) - stroke
        default:
            break
        }
        let mask: UInt8
        switch char {
        case "0": mask = 0b0111111
        case "1": mask = 0b0000110
        case "2": mask = 0b1011011
        case "3": mask = 0b1001111
        case "4": mask = 0b1100110
        case "5": mask = 0b1101101
        case "6": mask = 0b1111101
        case "7": mask = 0b0000111
        case "8": mask = 0b1111111
        case "9": mask = 0b1101111
        default:
            return dotMatrixSDF(char: char, gx: rawX, gy: gy)
        }
        var d = 10.0
        // Segment coordinates a(0)..g(6):
        //  a: top, b: top-right, c: bottom-right, d: bottom, e: bottom-left, f: top-left, g: middle
        let l = 0.22, r = 0.78, t = 0.10, m = 0.50, b = 0.90, g = 0.075
        if mask & (1 << 0) != 0 { d = min(d, capsuleDistance(gx, gy, l + g, t, r - g, t)) }
        if mask & (1 << 1) != 0 { d = min(d, capsuleDistance(gx, gy, r, t + g, r, m - g)) }
        if mask & (1 << 2) != 0 { d = min(d, capsuleDistance(gx, gy, r, m + g, r, b - g)) }
        if mask & (1 << 3) != 0 { d = min(d, capsuleDistance(gx, gy, l + g, b, r - g, b)) }
        if mask & (1 << 4) != 0 { d = min(d, capsuleDistance(gx, gy, l, m + g, l, b - g)) }
        if mask & (1 << 5) != 0 { d = min(d, capsuleDistance(gx, gy, l, t + g, l, m - g)) }
        if mask & (1 << 6) != 0 { d = min(d, capsuleDistance(gx, gy, l + g, m, r - g, m)) }
        return d - stroke
    }

    /// Crisp 5x7 dot-matrix SDF (covers numerals, uppercase/lowercase ASCII, and Canon Autoboy '♡').
    private static func dotMatrixSDF(char: Character, gx: Double, gy: Double) -> Double {
        guard gx >= -0.35, gx <= 1.35, gy >= -0.35, gy <= 1.35 else { return 2.0 }
        let rows = dotRows(for: char)
        let colStep = 1.0 / 5.0
        let rowStep = 1.0 / 7.0
        let radius = 0.068
        var best = 10.0
        for row in 0..<7 {
            let bits = rows[row]
            guard bits != 0 else { continue }
            let cy = (Double(row) + 0.5) * rowStep
            for col in 0..<5 where (bits & (1 << (4 - col))) != 0 {
                let cx = (Double(col) + 0.5) * colStep
                let dist = hypot(gx - cx, gy - cy) - radius
                if dist < best { best = dist }
            }
        }
        return best
    }

    private static func dotRows(for char: Character) -> [UInt8] {
        switch char.uppercased().first ?? char {
        case "0": return [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E]
        case "1": return [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "2": return [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F]
        case "3": return [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E]
        case "4": return [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02]
        case "5": return [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E]
        case "6": return [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E]
        case "7": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08]
        case "8": return [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E]
        case "9": return [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C]
        case "A": return [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]
        case "B": return [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E]
        case "C": return [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E]
        case "D": return [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C]
        case "E": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F]
        case "F": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10]
        case "G": return [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F]
        case "H": return [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]
        case "I": return [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "J": return [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C]
        case "K": return [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11]
        case "L": return [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F]
        case "M": return [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11]
        case "N": return [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11]
        case "O": return [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "P": return [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10]
        case "Q": return [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D]
        case "R": return [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11]
        case "S": return [0x0E, 0x11, 0x10, 0x0E, 0x01, 0x11, 0x0E]
        case "T": return [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04]
        case "U": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "V": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04]
        case "W": return [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11]
        case "X": return [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11]
        case "Y": return [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04]
        case "Z": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F]
        case "'": return [0x04, 0x04, 0x08, 0x00, 0x00, 0x00, 0x00]
        case ".": return [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04]
        case ":": return [0x00, 0x04, 0x00, 0x00, 0x04, 0x00, 0x00]
        case "-": return [0x00, 0x00, 0x00, 0x0E, 0x00, 0x00, 0x00]
        case "/": return [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10]
        case "!": return [0x04, 0x04, 0x04, 0x04, 0x00, 0x00, 0x04]
        case "·": return [0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00]
        case "+": return [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00]
        case "♡": return [0x0A, 0x1F, 0x1F, 0x1F, 0x0E, 0x04, 0x00]
        default: return [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        }
    }
}

private extension PixelStore {
    nonisolated func cloned() throws -> PixelStore {
        let copy = try PixelStore(width: width, height: height, format: format)
        memcpy(copy.base, base, length)
        return copy
    }
}
