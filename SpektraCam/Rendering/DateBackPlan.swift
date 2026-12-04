import CoreGraphics
import Foundation
import simd

/// Immutable, geometry- and resolution-independent Date & Data Back imprint plan.
/// Shared by Metal GPU latent exposure (`date_back_expose`) and CPU region fallback
/// so full exports, previews, and zoomed loupe tiles agree bit-for-bit.
nonisolated struct DateBackPlan: Equatable, Sendable {
    static let maxGlyphs = 40

    enum CoordinateMode: Equatable, Sendable {
        /// Evaluated directly in film strip millimetres `(fx, fy)` via `fe_film(px, e)` on GPU.
        case filmStrip(format: FilmEdgeLayout.Format, portrait: Bool)
        /// Buffer `[0, 1] x [0, 1]` maps linearly onto an explicit `(minX..maxX, minY..maxY)` film mm rectangle.
        case filmBounds(minX: Double, maxX: Double, minY: Double, maxY: Double)
        /// Buffer `[0, 1] x [0, 1]` maps through `geometry` onto full oriented space `[0, 1] x [0, 1]`.
        case imageSpace(
            quarterTurns: Int,
            flippedHorizontally: Bool,
            flippedVertically: Bool,
            alreadyOriented: Bool,
            bufferFootprint: CGRect,
            gateNormalized: CGRect,
            orientedAspect: Double
        )
    }

    struct StampBox: Equatable, Sendable {
        let centerMm: SIMD2<Double>
        let widthMm: Double
        let glyphStart: Int
        let glyphCount: Int
        /// Box AABB in film mm (`minX, minY, maxX, maxY`).
        let aabbMm: SIMD4<Double>
    }

    /// Physical film-strip curl, frame gate dimensions, and deterministic handling seed.
    struct Handling: Equatable, Sendable {
        let bulge: Double
        let stripHalf: SIMD2<Double> // (ha0 along, ht0 across) in mm
        let stripPortrait: Bool
        let seed15: UInt32
    }

    static let inFrameCurlMultiplier = 3.0

    static func effectiveStampBulge(rawBulge: Double, isRebate: Bool) -> Double {
        isRebate
            ? min(max(rawBulge, -1.5), 1.5)
            : min(max(rawBulge * inFrameCurlMultiplier, -3.0), 3.0)
    }

    static func effectiveBlurBulge(_ absBulge: Double) -> Double {
        min(absBulge, 0.85 + 0.25 * max(0.0, absBulge - 0.85))
    }

    let style: DateBackConfig.Style
    let ledTone: DateBackConfig.LEDTone
    let isDotMatrix: Bool
    let isSquareMesa: Bool
    let isPositiveFilm: Bool
    let isRearExposed: Bool
    let handling: Handling
    /// Packed `SIMD4<Float>`:
    /// - 7-seg: `(-Float(code + 1), Float(cellWidthMm), 0, Float(xOffsetMm))`
    /// - Matrix (`1..7 × 7`): `(Float(w0), Float(w1), Float(w2), Float(xOffsetMm))`
    ///   where `w0 = r0 | (r1 << 7) | (r2 << 14)`, `w1 = r3 | (r4 << 7) | (r5 << 14)`,
    ///   `w2 = r6 | (widthCols << 7)`. Each row uses `bit 0 = leftmost col` .. `bit widthCols-1`.
    let glyphs: [SIMD4<Float>]
    let boxes: [StampBox]
    let axisX: SIMD2<Double>
    let axisY: SIMD2<Double>
    let charHeightMm: Double
    let colAspect: Double
    let strokeNorm: Double
    let baseScatterWeight: Float
    let emulsionWeights: SIMD3<Float>
    let linearWeights: SIMD3<Float>
    let exposureMultiplier: Float
    let coordinateMode: CoordinateMode
    /// Tight union axis-aligned bounding box across all stamp boxes:
    /// `(minX, minY, maxX, maxY)` in film mm for `.filmStrip` / `.filmBounds`,
    /// or normalized oriented `[0, 1] x [0, 1]` for `.imageSpace`.
    let aabb: SIMD4<Double>

    var isOnFilmStrip: Bool {
        if case .filmStrip = coordinateMode { return true }
        return false
    }

    var resolvedBulgeForTesting: Double { handling.bulge }
    var effectiveStampBulgeForTesting: Double {
        Self.effectiveStampBulge(rawBulge: handling.bulge, isRebate: style.isRebate)
    }

    // MARK: - Constructors

    private static func resolveHandling(
        recipe: EditRecipe,
        edgeGeometry: FilmEdgeGeometry?,
        fallbackGateHalf: SIMD2<Double>,
        fallbackPortrait: Bool
    ) -> Handling {
        if let g = edgeGeometry, !g.isCleanPrint {
            let gx = g.gate.width * g.millimetersPerPixel * 0.5
            let gy = g.gate.height * g.millimetersPerPixel * 0.5
            let stripHalf = g.portrait ? SIMD2(max(gy, 0.5), max(gx, 0.5)) : SIMD2(max(gx, 0.5), max(gy, 0.5))
            let seed15 = (FilmEdgeNoise.hash(g.distress.seed) >> 8) & 0x7FFF
            return Handling(bulge: g.distress.bulge, stripHalf: stripHalf, stripPortrait: g.portrait, seed15: seed15)
        }
        let stripHalf = fallbackPortrait
            ? SIMD2(max(fallbackGateHalf.y, 0.5), max(fallbackGateHalf.x, 0.5))
            : SIMD2(max(fallbackGateHalf.x, 0.5), max(fallbackGateHalf.y, 0.5))
        if let d = recipe.distress {
            let a = max(0.0, d.amount)
            let baseCurl: Double
            if abs(d.bulge) > 1e-6 {
                baseCurl = d.bulge
            } else if d.cleanPrintPreset == .clean {
                baseCurl = 0.0
            } else if d.cleanPrintPreset == .worn {
                baseCurl = FilmEdgeDistress.wornBulge(seed: d.seed)
            } else if d.cleanPrintPreset == .lab || d.cleanPrintPreset == .leaky {
                baseCurl = FilmEdgeDistress.labBulge(seed: d.seed)
            } else {
                baseCurl = (d.dust >= 0.35 && d.scratches >= 0.8)
                    ? FilmEdgeDistress.wornBulge(seed: d.seed)
                    : FilmEdgeDistress.labBulge(seed: d.seed)
            }
            let bulge = min(max(baseCurl * a, -1.5), 1.5)
            let seed15 = (FilmEdgeNoise.hash(d.seed) >> 8) & 0x7FFF
            return Handling(bulge: bulge, stripHalf: stripHalf, stripPortrait: fallbackPortrait, seed15: seed15)
        }
        // Borderless or Clean-Print untouched default assumes Lab scan handling.
        let defaultSeed: UInt32 = 1
        let bulge = FilmEdgeDistress.labBulge(seed: defaultSeed)
        let seed15 = (FilmEdgeNoise.hash(defaultSeed) >> 8) & 0x7FFF
        return Handling(bulge: bulge, stripHalf: stripHalf, stripPortrait: fallbackPortrait, seed15: seed15)
    }

    /// Film-strip GPU exposure plan (covers both in-frame and 135/120 inter-frame rebate).
    static func filmStrip(
        config: DateBackConfig,
        recipe: EditRecipe,
        geometry: FilmEdgeGeometry,
        captureDate: Date?,
        metadata: PhotoMetadata?,
        library: ModelLibrary?,
        filmID: String
    ) -> DateBackPlan? {
        guard config.enabled else { return nil }
        let style = config.resolvedStyle
        if style.isRebate {
            let compatible =
                (style == .rebate135EXIF && geometry.format == .film35)
                || (style == .rebate120EXIF && geometry.format == .roll120)
            guard compatible else { return nil }
        }
        let stamps = config.resolvedStamps(captureDate: captureDate, metadata: metadata)
        guard !stamps.isEmpty else { return nil }

        let gx = geometry.gate.width * geometry.millimetersPerPixel * 0.5
        let gy = geometry.gate.height * geometry.millimetersPerPixel * 0.5
        guard gx > 0.5, gy > 0.5 else { return nil }

        let handling = resolveHandling(
            recipe: recipe, edgeGeometry: geometry,
            fallbackGateHalf: SIMD2(gx, gy), fallbackPortrait: geometry.portrait)
        let isHalfFrame135 =
            recipe.filmEdgeLayout?.format == .film35 && recipe.filmEdgeLayout?.frame35 == .half
        guard let layout = buildPlacement(
            config: config, style: style, stamps: stamps,
            gateHalf: SIMD2(gx, gy), format: geometry.format, portrait: geometry.portrait,
            handling: handling, isHalfFrame135: isHalfFrame135)
        else { return nil }

        let unionMm = layout.boxes.reduce(SIMD4<Double>(.infinity, .infinity, -.infinity, -.infinity)) { acc, b in
            SIMD4(min(acc.x, b.aabbMm.x), min(acc.y, b.aabbMm.y), max(acc.z, b.aabbMm.z), max(acc.w, b.aabbMm.w))
        }
        return makePlan(
            config: config, style: style, layout: layout, handling: handling,
            library: library, filmID: filmID,
            coordinateMode: .filmStrip(format: geometry.format, portrait: geometry.portrait),
            aabb: unionMm)
    }

    /// Framed film-mm rectangle plan (composed centers, patches, and clean-print distress).
    static func filmBounds(
        config: DateBackConfig,
        recipe: EditRecipe,
        geometry: FilmEdgeGeometry,
        bounds: (minX: Double, maxX: Double, minY: Double, maxY: Double),
        captureDate: Date?,
        metadata: PhotoMetadata?,
        library: ModelLibrary?,
        filmID: String
    ) -> DateBackPlan? {
        guard config.isActiveInFrame else { return nil }
        let style = config.resolvedStyle
        let stamps = config.resolvedStamps(captureDate: captureDate, metadata: metadata)
        guard !stamps.isEmpty else { return nil }

        let gx = geometry.gate.width * geometry.millimetersPerPixel * 0.5
        let gy = geometry.gate.height * geometry.millimetersPerPixel * 0.5
        guard gx > 0.5, gy > 0.5 else { return nil }

        let handling = resolveHandling(
            recipe: recipe, edgeGeometry: geometry,
            fallbackGateHalf: SIMD2(gx, gy), fallbackPortrait: geometry.portrait)
        let isHalfFrame135 =
            recipe.filmEdgeLayout?.format == .film35 && recipe.filmEdgeLayout?.frame35 == .half
        guard let layout = buildPlacement(
            config: config, style: style, stamps: stamps,
            gateHalf: SIMD2(gx, gy), format: geometry.format, portrait: geometry.portrait,
            handling: handling, isHalfFrame135: isHalfFrame135)
        else { return nil }

        let overlapping = layout.boxes.filter { box in
            !(bounds.maxX < box.aabbMm.x || bounds.minX > box.aabbMm.z
                || bounds.maxY < box.aabbMm.y || bounds.minY > box.aabbMm.w)
        }
        guard !overlapping.isEmpty else { return nil }

        let unionMm = layout.boxes.reduce(SIMD4<Double>(.infinity, .infinity, -.infinity, -.infinity)) { acc, b in
            SIMD4(min(acc.x, b.aabbMm.x), min(acc.y, b.aabbMm.y), max(acc.z, b.aabbMm.z), max(acc.w, b.aabbMm.w))
        }
        return makePlan(
            config: config, style: style, layout: layout, handling: handling,
            library: library, filmID: filmID,
            coordinateMode: .filmBounds(minX: bounds.minX, maxX: bounds.maxX, minY: bounds.minY, maxY: bounds.maxY),
            aabb: unionMm)
    }

    /// Standard unframed photo / region detail plan in `[0, 1] x [0, 1]` image space.
    static func imageSpace(
        config: DateBackConfig,
        recipe: EditRecipe,
        sourceSize: CGSize,
        captureDate: Date?,
        metadata: PhotoMetadata?,
        library: ModelLibrary?,
        filmID: String,
        alreadyOriented: Bool = false,
        bufferFootprint: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    ) -> DateBackPlan? {
        guard config.isActiveInFrame, sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let style = config.resolvedStyle
        let stamps = config.resolvedStamps(captureDate: captureDate, metadata: metadata)
        guard !stamps.isEmpty else { return nil }

        let q = ((recipe.geometry.quarterTurns % 4) + 4) % 4
        let orientedSize = q % 2 == 0
            ? sourceSize
            : CGSize(width: sourceSize.height, height: sourceSize.width)
        let orientedAspect = Double(orientedSize.width / max(orientedSize.height, 1e-6))
        let gate = recipe.crop.resolvedNormalizedRect(imageAspect: CGFloat(orientedAspect))
        guard !gate.isNull, gate.width > 1e-4, gate.height > 1e-4 else { return nil }

        let longNorm = max(gate.width * orientedAspect, gate.height)
        let scaleX = 36.0 * orientedAspect / longNorm
        let scaleY = 36.0 / longNorm
        let gateHalf = SIMD2(0.5 * gate.width * scaleX, 0.5 * gate.height * scaleY)
        let fallbackPortrait = gateHalf.y > gateHalf.x
        let handling = resolveHandling(
            recipe: recipe, edgeGeometry: nil,
            fallbackGateHalf: gateHalf, fallbackPortrait: fallbackPortrait)

        guard let layout = buildPlacement(
            config: config, style: style, stamps: stamps,
            gateHalf: gateHalf, format: .film35, portrait: fallbackPortrait,
            handling: handling)
        else { return nil }

        let unionMm = layout.boxes.reduce(SIMD4<Double>(.infinity, .infinity, -.infinity, -.infinity)) { acc, b in
            SIMD4(min(acc.x, b.aabbMm.x), min(acc.y, b.aabbMm.y), max(acc.z, b.aabbMm.z), max(acc.w, b.aabbMm.w))
        }
        let orientedAABB = SIMD4<Double>(
            gate.midX + unionMm.x / scaleX,
            gate.midY + unionMm.y / scaleY,
            gate.midX + unionMm.z / scaleX,
            gate.midY + unionMm.w / scaleY
        )

        return makePlan(
            config: config, style: style, layout: layout, handling: handling,
            library: library, filmID: filmID,
            coordinateMode: .imageSpace(
                quarterTurns: q,
                flippedHorizontally: recipe.geometry.flippedHorizontally,
                flippedVertically: recipe.geometry.flippedVertically,
                alreadyOriented: alreadyOriented,
                bufferFootprint: bufferFootprint,
                gateNormalized: gate,
                orientedAspect: orientedAspect
            ),
            aabb: orientedAABB)
    }

    // MARK: - Placement & Multi-Box Metrics

    private struct BuiltPlacement {
        let glyphs: [SIMD4<Float>]
        let boxes: [StampBox]
        let axisX: SIMD2<Double>
        let axisY: SIMD2<Double>
        let charHeightMm: Double
        let colAspect: Double
        let strokeNorm: Double
    }

    private static func buildPlacement(
        config: DateBackConfig,
        style: DateBackConfig.Style,
        stamps: [DateBackConfig.ResolvedStamp],
        gateHalf: SIMD2<Double>,
        format: FilmEdgeLayout.Format,
        portrait: Bool,
        handling: Handling,
        isHalfFrame135: Bool = false
    ) -> BuiltPlacement? {
        let userScale = config.resolvedScale
        let colAspect: Double = switch style {
        case .autoboySquare: 1.06
        case .dotMatrix5x7: 1.10
        default: 0.95
        }
        let strokeNorm = style == .micro7Seg ? 0.068 : 0.088
        let absBulge = abs(Self.effectiveStampBulge(rawBulge: handling.bulge, isRebate: style.isRebate))
        let blurBulge = Self.effectiveBlurBulge(absBulge)
        let extraPad = 0.26 * absBulge + 2.5 * (0.0025 + blurBulge * 0.046) + 0.06

        // Measure unscaled widths per stamp box at charHeightMm = 1.0 first so dual left/right
        // boxes can shrink proportionally if the gate is tight at large scale (e.g. half frame 160%).
        struct MeasuredBox {
            let corner: DateBackConfig.Corner
            let glyphs: [SIMD4<Float>]
            let unitWidth: Double
        }
        var measured: [MeasuredBox] = []
        var totalGlyphs = 0
        for stamp in stamps {
            let cap = maxGlyphs - totalGlyphs
            guard cap > 0 else { break }
            let encoded = encodeStampGlyphs(
                text: stamp.text, style: style, colAspect: colAspect,
                isDateFormat: stamp.isDateFormat, compactEXIF: stamp.compactEXIF, limit: cap)
            guard !encoded.glyphs.isEmpty else { continue }
            measured.append(MeasuredBox(
                corner: stamp.corner, glyphs: encoded.glyphs, unitWidth: encoded.widthPerUnitHeight))
            totalGlyphs += encoded.glyphs.count
        }
        guard !measured.isEmpty else { return nil }

        let longGateMm = max(2.0 * gateHalf.x, 2.0 * gateHalf.y)
        var charHeightMm = style.isRebate
            ? style.nominalHeightMm * userScale
            : longGateMm * (style.nominalHeightMm * userScale / 36.0)

        if style.isRebate {
            let axisX: SIMD2<Double> = portrait ? SIMD2(1, 0) : SIMD2(0, -1)
            let axisY: SIMD2<Double> = portrait ? SIMD2(0, 1) : SIMD2(1, 0)
            let offsetMm = format == .film35 ? 0.22 : 0.28
            let box = measured[0]
            let widthMm = max(1e-3, box.unitWidth * charHeightMm)
            let center: SIMD2<Double> = portrait
                ? SIMD2(0.0, gateHalf.y + offsetMm + charHeightMm * 0.5)
                : SIMD2(gateHalf.x + offsetMm + charHeightMm * 0.5, 0.0)
            let pad = max(charHeightMm * 0.28, 0.28) + extraPad
            let aabb = computeBoxAABB(
                center: center, axisX: axisX, axisY: axisY,
                halfSpanX: widthMm * 0.5 + pad, halfSpanY: charHeightMm * 0.5 + pad)
            let scaledGlyphs = box.glyphs.map { g in
                SIMD4<Float>(g.x, style.isSevenSegment ? g.y * Float(charHeightMm) : g.y, g.z, g.w * Float(charHeightMm))
            }
            return BuiltPlacement(
                glyphs: scaledGlyphs,
                boxes: [StampBox(
                    centerMm: center, widthMm: widthMm, glyphStart: 0,
                    glyphCount: scaledGlyphs.count, aabbMm: aabb)],
                axisX: axisX, axisY: axisY,
                charHeightMm: charHeightMm, colAspect: colAspect, strokeNorm: strokeNorm)
        }

        let cameraTurned90 = isHalfFrame135 ? (gateHalf.x > gateHalf.y) : (gateHalf.y > gateHalf.x)
        let activeVerticalHold: DateBackConfig.VerticalHold = cameraTurned90 ? config.verticalHold : .horizontal
        let rotatedVertical = activeVerticalHold != .horizontal
        let spanAlongText = rotatedVertical ? 2.0 * gateHalf.y : 2.0 * gateHalf.x
        let spanPerpText = rotatedVertical ? 2.0 * gateHalf.x : 2.0 * gateHalf.y
        let marginXBase = longGateMm * (2.15 / 36.0)
        let marginYBase = longGateMm * (1.95 / 36.0)

        // Panorama (36x13 mm) and slim crops keep the stamp tucked authentically at ~12.8% of the narrow gate height.
        let marginY = spanPerpText < longGateMm * 0.46
            ? min(marginYBase, spanPerpText * 0.128)
            : marginYBase

        var marginX = marginXBase
        if measured.count >= 2 {
            let sumUnitW = measured[0].unitWidth + measured[1].unitWidth
            let avail = spanAlongText - 2.0 * marginXBase - charHeightMm * 1.2
            if sumUnitW * charHeightMm > avail && avail > 1.0 {
                let shrunk = max(0.32, avail / max(sumUnitW, 1e-3))
                charHeightMm = min(charHeightMm, shrunk)
                marginX = min(marginXBase, max(1.0, spanAlongText * 0.04))
            }
        } else if measured[0].unitWidth * charHeightMm + 2.0 * marginXBase > spanAlongText {
            let maxW = max(2.0, spanAlongText - 2.0 * min(marginXBase, spanAlongText * 0.04))
            charHeightMm = min(charHeightMm, maxW / max(measured[0].unitWidth, 1e-3))
            marginX = min(marginXBase, spanAlongText * 0.04)
        }

        let axisX: SIMD2<Double>
        let axisY: SIMD2<Double>
        switch activeVerticalHold {
        case .gripTop:
            // Holding a camera with right-hand grip on top rotates it 90 deg CCW:
            // Landscape Bottom Right moves to Portrait Upper-Right, reading bottom-to-top.
            axisX = SIMD2(0, -1)
            axisY = SIMD2(1, 0)
        case .gripBottom:
            // Holding a camera with right-hand grip on bottom rotates it 90 deg CW:
            // Landscape Bottom Right moves to Portrait Lower-Left, reading top-to-bottom.
            axisX = SIMD2(0, 1)
            axisY = SIMD2(-1, 0)
        case .horizontal:
            axisX = SIMD2(1, 0)
            axisY = SIMD2(0, 1)
        }
        let pad = max(charHeightMm * 0.28, 0.28) + extraPad

        var flatGlyphs: [SIMD4<Float>] = []
        var resultBoxes: [StampBox] = []
        for box in measured {
            let start = flatGlyphs.count
            let widthMm = max(1e-3, box.unitWidth * charHeightMm)
            for g in box.glyphs {
                flatGlyphs.append(SIMD4<Float>(
                    g.x,
                    style.isSevenSegment ? g.y * Float(charHeightMm) : g.y,
                    g.z,
                    g.w * Float(charHeightMm)))
            }
            let center: SIMD2<Double>
            switch (activeVerticalHold, box.corner) {
            case (.gripTop, .bottomRight):
                center = SIMD2(
                    gateHalf.x - marginY - charHeightMm * 0.5,
                    -gateHalf.y + marginX + widthMm * 0.5)
            case (.gripTop, .bottomLeft):
                center = SIMD2(
                    gateHalf.x - marginY - charHeightMm * 0.5,
                    gateHalf.y - marginX - widthMm * 0.5)
            case (.gripBottom, .bottomRight):
                center = SIMD2(
                    -gateHalf.x + marginY + charHeightMm * 0.5,
                    gateHalf.y - marginX - widthMm * 0.5)
            case (.gripBottom, .bottomLeft):
                center = SIMD2(
                    -gateHalf.x + marginY + charHeightMm * 0.5,
                    -gateHalf.y + marginX + widthMm * 0.5)
            case (.horizontal, .bottomRight):
                center = SIMD2(
                    gateHalf.x - marginX - widthMm * 0.5,
                    gateHalf.y - marginY - charHeightMm * 0.5)
            case (.horizontal, .bottomLeft):
                center = SIMD2(
                    -gateHalf.x + marginX + widthMm * 0.5,
                    gateHalf.y - marginY - charHeightMm * 0.5)
            }
            let aabb = computeBoxAABB(
                center: center, axisX: axisX, axisY: axisY,
                halfSpanX: widthMm * 0.5 + pad, halfSpanY: charHeightMm * 0.5 + pad)
            resultBoxes.append(StampBox(
                centerMm: center, widthMm: widthMm,
                glyphStart: start, glyphCount: box.glyphs.count, aabbMm: aabb))
        }

        return BuiltPlacement(
            glyphs: flatGlyphs, boxes: resultBoxes,
            axisX: axisX, axisY: axisY,
            charHeightMm: charHeightMm, colAspect: colAspect, strokeNorm: strokeNorm)
    }

    private static func computeBoxAABB(
        center: SIMD2<Double>, axisX: SIMD2<Double>, axisY: SIMD2<Double>,
        halfSpanX: Double, halfSpanY: Double
    ) -> SIMD4<Double> {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for sx in [-1.0, 1.0] {
            for sy in [-1.0, 1.0] {
                let p = center + axisX * (sx * halfSpanX) + axisY * (sy * halfSpanY)
                minX = min(minX, p.x); minY = min(minY, p.y)
                maxX = max(maxX, p.x); maxY = max(maxY, p.y)
            }
        }
        return SIMD4(minX, minY, maxX, maxY)
    }

    private static func makePlan(
        config: DateBackConfig,
        style: DateBackConfig.Style,
        layout: BuiltPlacement,
        handling: Handling,
        library: ModelLibrary?,
        filmID: String,
        coordinateMode: CoordinateMode,
        aabb: SIMD4<Double>
    ) -> DateBackPlan {
        let clampedEV = Float(min(max(config.intensity, -2.5), 2.5))
        let mult = pow(2.0, clampedEV - 0.5)
        let isPositive = library?.index.profiles[filmID]?.positive ?? false
        let isRearExposed = style != .rebate120EXIF
        let scatter: Float = !isRearExposed
            ? 0.020
            : (isPositive ? 0.035 : (config.ledTone == .yellow586nm ? 0.068 : 0.100))
        return DateBackPlan(
            style: style,
            ledTone: config.ledTone,
            isDotMatrix: style.supportsAlphaText,
            isSquareMesa: style.isSquareMesa,
            isPositiveFilm: isPositive,
            isRearExposed: isRearExposed,
            handling: handling,
            glyphs: layout.glyphs,
            boxes: layout.boxes,
            axisX: layout.axisX,
            axisY: layout.axisY,
            charHeightMm: layout.charHeightMm,
            colAspect: layout.colAspect,
            strokeNorm: layout.strokeNorm,
            baseScatterWeight: scatter,
            emulsionWeights: spectralWeights(
                tone: config.ledTone, library: library, filmID: filmID, rearExposed: isRearExposed),
            linearWeights: sRGBWeights(tone: config.ledTone),
            exposureMultiplier: mult,
            coordinateMode: coordinateMode,
            aabb: aabb
        )
    }

    // MARK: - Gain & Metal Uniform Packing

    func linearGain(isLinearScene: Bool, sceneExposureScale: Double = 1.0) -> SIMD3<Float> {
        let weights = isLinearScene ? emulsionWeights : linearWeights
        let baseLevel: Float = isLinearScene
            ? Float(1.65 / max(sceneExposureScale, 1e-6)) * exposureMultiplier
            : 1.35 * exposureMultiplier
        return weights * baseLevel
    }

    func emulsionGain(neutralExposure: SIMD3<Double>) -> SIMD3<Float> {
        let n = SIMD3<Float>(Float(neutralExposure.x), Float(neutralExposure.y), Float(neutralExposure.z))
        let negDrive: Float = ledTone == .yellow586nm ? 22.0 : 32.0
        let drive: Float = !isRearExposed ? 11.5 : (isPositiveFilm ? 9.5 : negDrive)
        return n * emulsionWeights * (drive * exposureMultiplier)
    }

    /// 50 × SIMD4<Float> (800 bytes) matching `date_back_expose` in `FilmPipeline.metalSource`.
    func gpuUniforms(fullWidth: Int, fullHeight: Int, gain: SIMD3<Float>) -> [SIMD4<Float>] {
        var flags: UInt32 = (handling.seed15 & 0x7FFF) << 8
        if isOnFilmStrip { flags |= 1 }
        if isDotMatrix { flags |= 2 }
        if isSquareMesa { flags |= 128 }
        var gateMidX: Double = 0, gateMidY: Double = 0
        var gateScaleX: Double = 1, gateScaleY: Double = 1
        var fp = SIMD4<Double>(0, 0, 1, 1)

        switch coordinateMode {
        case .filmStrip:
            break
        case .filmBounds(let minX, let maxX, let minY, let maxY):
            flags |= 32
            fp = SIMD4(minX, minY, maxX - minX, maxY - minY)
            gateMidX = 0; gateMidY = 0
            gateScaleX = 1; gateScaleY = 1
        case .imageSpace(let turns, let flipX, let flipY, let alreadyOriented, let footprint, let gate, let orientedAspect):
            if flipX { flags |= 4 }
            if flipY { flags |= 64 }
            flags |= UInt32(turns & 3) << 3
            if alreadyOriented { flags |= 32 }
            let longNorm = max(gate.width * orientedAspect, gate.height)
            gateScaleX = 36.0 * orientedAspect / longNorm
            gateScaleY = 36.0 / longNorm
            gateMidX = gate.midX
            gateMidY = gate.midY
            fp = SIMD4(footprint.minX, footprint.minY, footprint.width, footprint.height)
        }

        let b0 = boxes[0]
        let b1 = boxes.count > 1 ? boxes[1] : StampBox(
            centerMm: .zero, widthMm: 0, glyphStart: 0, glyphCount: 0, aabbMm: .zero)

        var d = Array(repeating: SIMD4<Float>.zero, count: 10 + Self.maxGlyphs)
        d[0] = SIMD4(Float(fullWidth), Float(fullHeight), Float(flags), Float(boxes.count))
        d[1] = SIMD4(Float(b0.centerMm.x), Float(b0.centerMm.y), Float(b0.widthMm), Float(b0.glyphCount))
        d[2] = SIMD4(Float(axisX.x), Float(axisX.y), Float(axisY.x), Float(axisY.y))
        d[3] = SIMD4(Float(charHeightMm), Float(colAspect), Float(strokeNorm), Float(baseScatterWeight))
        d[4] = SIMD4(gain.x, gain.y, gain.z, Float(b0.glyphStart))
        d[5] = SIMD4(Float(aabb.x), Float(aabb.y), Float(aabb.z), Float(aabb.w))
        d[6] = SIMD4(Float(gateMidX), Float(gateMidY), Float(gateScaleX), Float(gateScaleY))
        d[7] = SIMD4(Float(fp.x), Float(fp.y), Float(fp.z), Float(fp.w))
        d[8] = SIMD4(Float(b1.centerMm.x), Float(b1.centerMm.y), Float(b1.widthMm), Float(b1.glyphCount))
        d[9] = SIMD4(
            Float(b1.glyphStart),
            Float(Self.effectiveStampBulge(rawBulge: handling.bulge, isRebate: style.isRebate)),
            Float(handling.stripPortrait ? -handling.stripHalf.x : handling.stripHalf.x),
            Float(handling.stripHalf.y))
        for idx in 0..<min(glyphs.count, Self.maxGlyphs) {
            d[10 + idx] = glyphs[idx]
        }
        return d
    }

    // MARK: - CPU Region Bounds & Coverage Sampling (Exact Mirror of Metal Kernel)

    private func aabbToNormalizedOriented(_ boxMm: SIMD4<Double>) -> SIMD4<Double>? {
        switch coordinateMode {
        case .filmStrip:
            return nil
        case .filmBounds:
            return boxMm
        case .imageSpace(_, _, _, _, _, let gate, let orientedAspect):
            let longNorm = max(gate.width * orientedAspect, gate.height)
            let scaleX = 36.0 * orientedAspect / longNorm
            let scaleY = 36.0 / longNorm
            return SIMD4(
                gate.midX + boxMm.x / scaleX,
                gate.midY + boxMm.y / scaleY,
                gate.midX + boxMm.z / scaleX,
                gate.midY + boxMm.w / scaleY
            )
        }
    }

    func localPixelBoundsPerBox(
        bufferWidth bufW: Int, bufferHeight bufH: Int,
        origin: (x: Int, y: Int), fullSize: (width: Int, height: Int)
    ) -> [(x0: Int, x1: Int, y0: Int, y1: Int)] {
        guard bufW > 0, bufH > 0, fullSize.width > 0, fullSize.height > 0 else { return [] }
        if case .filmStrip = coordinateMode {
            return [(0, bufW - 1, 0, bufH - 1)]
        }
        return boxes.compactMap { box in
            guard let targetBox = aabbToNormalizedOriented(box.aabbMm) else { return nil }
            return pixelBoundsForBox(
                targetBox, bufferWidth: bufW, bufferHeight: bufH, origin: origin, fullSize: fullSize)
        }
    }

    /// Integer pixel bounding box inside a buffer covering `(originX..<originX+bufW, originY..<originY+bufH)`
    /// within a full canvas `(fullW, fullH)`. Returns `nil` if the stamp does not overlap this region.
    func localPixelBounds(
        bufferWidth bufW: Int, bufferHeight bufH: Int,
        origin: (x: Int, y: Int), fullSize: (width: Int, height: Int)
    ) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        guard bufW > 0, bufH > 0, fullSize.width > 0, fullSize.height > 0 else { return nil }
        return pixelBoundsForBox(
            aabb, bufferWidth: bufW, bufferHeight: bufH, origin: origin, fullSize: fullSize)
    }

    private func pixelBoundsForBox(
        _ targetAABB: SIMD4<Double>,
        bufferWidth bufW: Int, bufferHeight bufH: Int,
        origin: (x: Int, y: Int), fullSize: (width: Int, height: Int)
    ) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        let minGX: Int, maxGX: Int, minGY: Int, maxGY: Int
        switch coordinateMode {
        case .filmStrip:
            minGX = origin.x; maxGX = origin.x + bufW - 1
            minGY = origin.y; maxGY = origin.y + bufH - 1
        case .filmBounds(let minX, let maxX, let minY, let maxY):
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            let fw = Double(fullSize.width), fh = Double(fullSize.height)
            minGX = max(origin.x, Int(floor((targetAABB.x - minX) / spanX * fw)) - 1)
            maxGX = min(origin.x + bufW - 1, Int(ceil((targetAABB.z - minX) / spanX * fw)) + 1)
            minGY = max(origin.y, Int(floor((targetAABB.y - minY) / spanY * fh)) - 1)
            maxGY = min(origin.y + bufH - 1, Int(ceil((targetAABB.w - minY) / spanY * fh)) + 1)
        case .imageSpace(let turns, let flipX, let flipY, let alreadyOriented, let footprint, _, _):
            let fw = Double(fullSize.width), fh = Double(fullSize.height)
            if alreadyOriented {
                let uMin = (targetAABB.x - footprint.minX) / max(footprint.width, 1e-9)
                let uMax = (targetAABB.z - footprint.minX) / max(footprint.width, 1e-9)
                let vMin = (targetAABB.y - footprint.minY) / max(footprint.height, 1e-9)
                let vMax = (targetAABB.w - footprint.minY) / max(footprint.height, 1e-9)
                minGX = max(origin.x, Int(floor(uMin * fw)) - 1)
                maxGX = min(origin.x + bufW - 1, Int(ceil(uMax * fw)) + 1)
                minGY = max(origin.y, Int(floor(vMin * fh)) - 1)
                maxGY = min(origin.y + bufH - 1, Int(ceil(vMax * fh)) + 1)
            } else {
                var g = ImageGeometry()
                g.quarterTurns = turns
                g.flippedHorizontally = flipX
                g.flippedVertically = flipY
                let orientedBox = CGRect(
                    x: targetAABB.x, y: targetAABB.y,
                    width: targetAABB.z - targetAABB.x, height: targetAABB.w - targetAABB.y)
                let srcBox = g.sourceRect(forOriented: orientedBox)
                minGX = max(origin.x, Int(floor(srcBox.minX * fw)) - 1)
                maxGX = min(origin.x + bufW - 1, Int(ceil(srcBox.maxX * fw)) + 1)
                minGY = max(origin.y, Int(floor(srcBox.minY * fh)) - 1)
                maxGY = min(origin.y + bufH - 1, Int(ceil(srcBox.maxY * fh)) + 1)
            }
        }
        guard minGX <= maxGX, minGY <= maxGY else { return nil }
        return (minGX - origin.x, maxGX - origin.x, minGY - origin.y, maxGY - origin.y)
    }

    /// Evaluates optical stamp exposure weight (core * electrode shadow + base scatter skirt)
    /// at full-canvas pixel `(globalX, globalY)`, matching `date_back_expose` bit-for-bit.
    func coverage(globalX: Int, globalY: Int, fullWidth: Int, fullHeight: Int) -> Float {
        let px = Double(globalX) + 0.5
        let py = Double(globalY) + 0.5
        let fw = Double(fullWidth), fh = Double(fullHeight)
        let posMm: SIMD2<Double>
        let onePixelMm: Double

        switch coordinateMode {
        case .filmStrip:
            return 0
        case .filmBounds(let minX, let maxX, let minY, let maxY):
            let u = px / fw, v = py / fh
            let spanX = maxX - minX, spanY = maxY - minY
            posMm = SIMD2(minX + u * spanX, minY + v * spanY)
            if posMm.x < aabb.x || posMm.y < aabb.y || posMm.x > aabb.z || posMm.y > aabb.w { return 0 }
            onePixelMm = spanY / max(fh, 1.0)
        case .imageSpace(let turns, let flipX, let flipY, let alreadyOriented, let footprint, let gate, let orientedAspect):
            let u = px / fw, v = py / fh
            let ox: Double, oy: Double
            if alreadyOriented {
                ox = footprint.minX + u * footprint.width
                oy = footprint.minY + v * footprint.height
            } else {
                var o: SIMD2<Double>
                switch turns & 3 {
                case 1: o = SIMD2(v, 1.0 - u)
                case 2: o = SIMD2(1.0 - u, 1.0 - v)
                case 3: o = SIMD2(1.0 - v, u)
                default: o = SIMD2(u, v)
                }
                if flipX { o.x = 1.0 - o.x }
                if flipY { o.y = 1.0 - o.y }
                ox = o.x; oy = o.y
            }
            if ox < aabb.x || oy < aabb.y || ox > aabb.z || oy > aabb.w { return 0 }
            let longNorm = max(gate.width * orientedAspect, gate.height)
            let scaleX = 36.0 * orientedAspect / longNorm
            let scaleY = 36.0 / longNorm
            posMm = SIMD2((ox - gate.midX) * scaleX, (oy - gate.midY) * scaleY)
            if alreadyOriented {
                onePixelMm = scaleY * footprint.height / max(fh, 1.0)
            } else {
                let denomH = (turns & 1) == 0 ? fh : fw
                onePixelMm = scaleY / max(denomH, 1.0)
            }
        }

        let b = Self.effectiveStampBulge(rawBulge: handling.bulge, isRebate: style.isRebate)
        let ha0 = max(handling.stripHalf.x, 0.5)
        let ht0 = max(handling.stripHalf.y, 0.5)
        let st: SIMD2<Double> = handling.stripPortrait ? SIMD2(posMm.y, -posMm.x) : posMm
        let ua0 = min(max(st.x / ha0, -1.0), 1.0)
        let ut0 = min(max(st.y / ht0, -1.0), 1.0)
        let st1 = st - SIMD2(0.15 * b * ua0 * (1.0 - ut0 * ut0), 0.22 * b * ut0 * (1.0 - ua0 * ua0))
        let ua1 = min(max(st1.x / ha0, -1.0), 1.0)
        let ut1 = min(max(st1.y / ht0, -1.0), 1.0)
        let stFlat = st - SIMD2(0.15 * b * ua1 * (1.0 - ut1 * ut1), 0.22 * b * ut1 * (1.0 - ua1 * ua1))
        let warpedPosMm: SIMD2<Double> = handling.stripPortrait ? SIMD2(-stFlat.y, stFlat.x) : stFlat

        let edgeR2 = min(max(0.45 * ua1 * ua1 + 0.55 * ut1 * ut1, 0.0), 1.35)
        let edgeRamp = Self.smoothStep(edge0: 0.18, edge1: 0.92, x: edgeR2)
        let blurB = Self.effectiveBlurBulge(abs(b))
        let sigmaBlur = 0.0025 * edgeRamp + blurB * (0.010 + 0.036 * edgeRamp)
        let cutoffMm = 0.22 + 2.2 * sigmaBlur

        let pitchY = charHeightMm / 7.0
        let pitchX = pitchY * colAspect
        let pad = max(charHeightMm * 0.25, max(onePixelMm * 1.5, cutoffMm))
        var minDistMm = Double.infinity
        var bestDotNorm = SIMD2<Double>.zero
        var bestBoxIdx = 0
        var bestGlyphIdx = 0
        var bestLocalX = 0.0
        var bestLocalY = 0.0
        var bestXOff = 0.0
        var bestIsMatrix = false

        for (bIdx, box) in boxes.enumerated() {
            let rel = warpedPosMm - box.centerMm
            let localX = simd_dot(rel, axisX) + box.widthMm * 0.5
            let localY = simd_dot(rel, axisY) + charHeightMm * 0.5
            guard localX >= -pad, localX <= box.widthMm + pad,
                  localY >= -pad, localY <= charHeightMm + pad
            else { continue }

            let endIdx = min(glyphs.count, box.glyphStart + box.glyphCount)
            for idx in box.glyphStart..<endIdx {
                let g = glyphs[idx]
                let xOff = Double(g.w)
                if !isDotMatrix || g.x < -0.5 {
                    let cellW = max(Double(g.y), 1e-4)
                    if localX < xOff - cellW * 0.45 - pad || localX > xOff + cellW * 1.45 + pad {
                        continue
                    }
                    let gx = (localX - xOff) / cellW
                    let gy = localY / charHeightMm
                    let dNorm = Self.sevenSegSDF(g, rawX: gx, gy: gy, stroke: strokeNorm)
                    let dMm = dNorm * charHeightMm
                    if dMm < minDistMm {
                        minDistMm = dMm
                        bestBoxIdx = bIdx
                        bestGlyphIdx = idx
                        bestLocalX = localX
                        bestLocalY = localY
                        bestXOff = xOff
                        bestIsMatrix = false
                    }
                } else {
                    let w2 = UInt32(g.z + 0.5)
                    let widthCols = Int(w2 >> 7)
                    if widthCols <= 0 { continue }
                    let gW = Double(widthCols) * pitchX
                    if localX < xOff - pad || localX > xOff + gW + pad { continue }
                    let res = Self.matrixSDF(
                        g, localX: localX - xOff, localY: localY,
                        pitchX: pitchX, pitchY: pitchY, squareMesa: isSquareMesa)
                    if res.dist < minDistMm {
                        minDistMm = res.dist
                        bestDotNorm = res.dotNorm
                        bestBoxIdx = bIdx
                        bestGlyphIdx = idx
                        bestLocalX = localX
                        bestLocalY = localY
                        bestXOff = xOff
                        bestIsMatrix = true
                    }
                }
            }
        }

        guard minDistMm < cutoffMm else { return 0 }
        let aa0 = max(0.65 * onePixelMm, charHeightMm * (isDotMatrix ? 0.009 : 0.022))
        let aa = hypot(aa0, 1.15 * sigmaBlur)
        let featHalf = isDotMatrix ? (pitchY * (isSquareMesa ? 0.395 : 0.42)) : (charHeightMm * strokeNorm)
        let fluxScale = (featHalf * featHalf) / max(featHalf * featHalf + 0.85 * sigmaBlur * sigmaBlur, 1e-8)
        let blurBlend = min(sigmaBlur / max(aa0, 1e-5), 1.0)
        let coreCov = Self.smoothStep(edge0: aa, edge1: -aa * (0.75 + 0.10 * blurBlend), x: minDistMm) * fluxScale

        var holeAtten = 1.0
        if isSquareMesa {
            let baseRes = min(max((pitchY / max(onePixelMm, 1e-5) - 1.5) / 1.6, 0.0), 1.0)
            let holeRadiusMm = max(pitchY * 0.26, 1e-4)
            let blurRatio = sigmaBlur / holeRadiusMm
            let mtfHole = 1.0 / (1.0 + 0.45 * blurRatio * blurRatio)
            let resFactor = baseRes * mtfHole
            let rPad = hypot(bestDotNorm.x, bestDotNorm.y)
            holeAtten = 1.0 - 0.88 * resFactor * Self.smoothStep(edge0: 0.74, edge1: 0.32, x: rPad)
        }

        let dPos = max(minDistMm, 0.0)
        let skirtWindow = Self.smoothStep(edge0: 0.20 + 2.0 * sigmaBlur, edge1: 0.12 + 1.2 * sigmaBlur, x: dPos)
        let scatter = Double(baseScatterWeight) * exp(-dPos / (0.028 + 0.45 * sigmaBlur)) * skirtWindow

        let ledSeed = FilmEdgeNoise.hash(handling.seed15 ^ 0x51ed270b)
        let ledMod: Double
        if bestIsMatrix {
            let uCol = (bestLocalX - bestXOff) / max(pitchX, 1e-5) - 0.5 + Double(bestGlyphIdx * 11 + bestBoxIdx * 97)
            let uRow = bestLocalY / max(pitchY, 1e-5) - 0.5 + Double(bestBoxIdx * 13)
            ledMod = 1.0 + 0.06 * FilmEdgeNoise.value(uCol, uRow, ledSeed)
        } else {
            let segStep = max(charHeightMm * 0.36, 1e-5)
            let uSegX = (bestLocalX - bestXOff) / segStep + Double(bestGlyphIdx * 11 + bestBoxIdx * 97)
            let uSegY = bestLocalY / segStep + Double(bestBoxIdx * 13)
            ledMod = 1.0 + 0.06 * FilmEdgeNoise.value(uSegX, uSegY, ledSeed)
        }
        return Float((coreCov * holeAtten + (1.0 - coreCov) * scatter) * ledMod)
    }

    // MARK: - Spectral LED Emission & Rear-of-Film Tripack Transmittance

    /// Integrates LED / 2400 K SPD through the transparent support + anti-halation/Carey Lea
    /// yellow filter against each emulsion layer's spectral sensitivity.
    static func spectralWeights(
        tone: DateBackConfig.LEDTone, library: ModelLibrary?, filmID: String,
        rearExposed: Bool = true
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
        let windows = profile.sensitivityWindow
        let isPositive = profile.positive

        var neutralSum = SIMD3<Double>.zero
        var ledSum = SIMD3<Double>.zero
        for i in wavelengths.indices {
            let w = wavelengths[i]
            let rawSens = profile.sensitivity[i]
            let rawWin: [Double]? = (windows != nil && i < windows!.count) ? windows![i] : nil
            let spd = ledSPD(wavelength: w, tone: tone)
            let ill = illuminant[i]

            let odRear: SIMD3<Double>
            if !rearExposed {
                odRear = .zero
            } else {
                let odCL = 1.80 / (1.0 + exp((w - 492.0) / 9.0))
                odRear = isPositive
                    ? SIMD3(0.04, 0.14, 0.30 + odCL)
                    : SIMD3(0.04, 0.08, 0.30 + odCL)
            }

            for c in 0..<3 {
                let sVal = rawSens[c]
                guard sVal.isFinite, sVal > 0 else { continue }
                let winVal = rawWin.map { $0[c] } ?? 1.0
                guard winVal.isFinite, winVal > 0 else { continue }
                let weight = sVal * winVal
                neutralSum[c] += weight * ill
                let transmit = pow(10.0, -odRear[c])
                ledSum[c] += weight * spd * transmit
            }
        }
        guard neutralSum.x > 0, neutralSum.y > 0, neutralSum.z > 0 else { return baseSRGB }
        let ratio = ledSum / neutralSum
        let peak = max(ratio.x, max(ratio.y, ratio.z))
        guard peak > 1e-6 else { return baseSRGB }
        let norm = ratio / peak
        if tone == .yellow586nm {
            if isPositive {
                return SIMD3<Float>(
                    Float(max(norm.x, 1e-4)),
                    Float(max(norm.y, 1e-4)),
                    Float(max(norm.z, 0.015))
                )
            } else {
                // Broad GaP:N emission + intra-emulsion blue cross-talk prevents RA-4 yellow dye D_max amber clipping.
                let r = min(max(norm.x, 0.78), 0.88)
                let g = max(norm.y, 0.96)
                let b = max(norm.z, rearExposed ? 0.055 : 0.065)
                let rgPeak = max(r, g)
                return SIMD3<Float>(Float(r / rgPeak), Float(g / rgPeak), Float(b / rgPeak))
            }
        }
        if rearExposed {
            return SIMD3<Float>(
                Float(max(norm.x, 1e-4)),
                Float(max(norm.y, 1e-4)),
                Float(max(norm.z, 1e-5))
            )
        } else {
            let floorLeak = 0.012
            return SIMD3<Float>(
                Float(max(norm.x, floorLeak)),
                Float(max(norm.y, floorLeak * 0.65)),
                Float(max(norm.z, floorLeak * 0.15))
            )
        }
    }

    static func sRGBWeights(tone: DateBackConfig.LEDTone) -> SIMD3<Float> {
        switch tone {
        case .yellow586nm: SIMD3<Float>(1.0, 0.86, 0.08)
        case .amber592nm: SIMD3<Float>(1.0, 0.58, 0.04)
        case .orangeRed612nm: SIMD3<Float>(1.0, 0.28, 0.02)
        case .deepRed630nm: SIMD3<Float>(1.0, 0.11, 0.015)
        }
    }

    private static func ledSPD(wavelength w: Double, tone: DateBackConfig.LEDTone) -> Double {
        switch tone {
        case .yellow586nm:
            return exp(-0.5 * pow((w - 570.0) / 14.0, 2))
        case .amber592nm:
            return exp(-0.5 * pow((w - 589.0) / 10.5, 2))
        case .orangeRed612nm:
            return exp(-0.5 * pow((w - 612.0) / 8.5, 2))
        case .deepRed630nm:
            return exp(-0.5 * pow((w - 630.0) / 9.0, 2))
        }
    }

    // MARK: - Glyph Encoding & Analytic SDF Primitives

    private static func encodeStampGlyphs(
        text: String, style: DateBackConfig.Style, colAspect: Double,
        isDateFormat: Bool, compactEXIF: Bool, limit: Int
    ) -> (glyphs: [SIMD4<Float>], widthPerUnitHeight: Double) {
        let dotMode = style.supportsAlphaText
        let pitchY = 1.0 / 7.0
        let pitchX = pitchY * colAspect
        var result: [SIMD4<Float>] = []
        var cursor = 0.0
        var lastGap = 0.0

        if !dotMode {
            let chars = Array(text)
            guard !chars.isEmpty else { return ([], 0) }
            for ch in chars.prefix(limit) {
                guard let code = sevenSegmentCode(for: ch) else { continue }
                let narrow = (ch == "'" || ch == "." || ch == ":")
                let w = narrow ? 0.24 : 0.56
                let gap = narrow ? 0.09 : 0.168
                result.append(SIMD4<Float>(-Float(code + 1), Float(w), 0, Float(cursor)))
                cursor += w + gap
                lastGap = gap
            }
        } else {
            let variant = style.romVariant
            let tokens = Array(
                DateBackGlyphs.expandTokens(text, isDateFormat: isDateFormat, variant: variant)
                    .prefix(limit))
            guard !tokens.isEmpty else { return ([], 0) }
            for i in tokens.indices {
                let ch = tokens[i]
                let prev = i > 0 ? tokens[i - 1] : nil
                let next = i + 1 < tokens.count ? tokens[i + 1] : nil
                if ch == "ﾞ" && !result.isEmpty && !(variant == .gen2Mesa && prev == "て") {
                    cursor -= pitchX
                } else if i > 0 {
                    let isHeart = ch == "♡" || ch == "♥" || ch == "❤"
                    let prevHeart = prev == "♡" || prev == "♥" || prev == "❤"
                    if (isHeart && prev != " ") || (prevHeart && ch != " ") {
                        cursor += pitchX
                    }
                }
                let def = DateBackGlyphs.glyph(
                    for: ch, variant: variant, previous: prev, next: next, compactEXIF: compactEXIF)
                let cols = max(1, min(7, def.width))
                var rowBits = [UInt32](repeating: 0, count: 7)
                for row in 0..<7 {
                    let src = UInt32(def.rows[row])
                    var mask: UInt32 = 0
                    for col in 0..<cols where (src & (1 << (cols - 1 - col))) != 0 {
                        mask |= UInt32(1) << col
                    }
                    rowBits[row] = mask
                }
                let w0 = rowBits[0] | (rowBits[1] << 7) | (rowBits[2] << 14)
                let w1 = rowBits[3] | (rowBits[4] << 7) | (rowBits[5] << 14)
                let w2 = rowBits[6] | (UInt32(cols) << 7)
                result.append(SIMD4<Float>(Float(w0), Float(w1), Float(w2), Float(cursor)))
                cursor += Double(cols + 1) * pitchX
                lastGap = pitchX
            }
        }
        guard !result.isEmpty else { return ([], 0) }
        let width = max(1e-3, cursor - lastGap)
        return (result, width)
    }

    private static func sevenSegmentCode(for char: Character) -> UInt32? {
        switch char {
        case " ": return 0
        case "'": return 128
        case ".": return 256
        case ":": return 512
        case "-": return 1024
        case "0": return 0b0111111
        case "1": return 0b0000110
        case "2": return 0b1011011
        case "3": return 0b1001111
        case "4": return 0b1100110
        case "5": return 0b1101101
        case "6": return 0b1111101
        case "7": return 0b0000111
        case "8": return 0b1111111
        case "9": return 0b1101111
        default: return nil
        }
    }

    private static func smoothStep(edge0: Double, edge1: Double, x: Double) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    private static func capsuleDistanceSquared(
        _ px: Double, _ py: Double, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double
    ) -> Double {
        let pax = px - ax, pay = py - ay
        let bax = bx - ax, bay = by - ay
        let denom = bax * bax + bay * bay
        let h = denom > 1e-12 ? min(max((pax * bax + pay * bay) / denom, 0.0), 1.0) : 0.0
        let dx = pax - bax * h, dy = pay - bay * h
        return dx * dx + dy * dy
    }

    private static func matrixSDF(
        _ glyph: SIMD4<Float>, localX: Double, localY: Double,
        pitchX: Double, pitchY: Double, squareMesa: Bool
    ) -> (dist: Double, dotNorm: SIMD2<Double>) {
        let w0 = UInt32(glyph.x + 0.5)
        let w1 = UInt32(glyph.y + 0.5)
        let w2 = UInt32(glyph.z + 0.5)
        let cols = Int(w2 >> 7)
        let r0 = w0 & 127, r1 = (w0 >> 7) & 127, r2 = (w0 >> 14) & 127
        let r3 = w1 & 127, r4 = (w1 >> 7) & 127, r5 = (w1 >> 14) & 127
        let r6 = w2 & 127
        let rows = (r0, r1, r2, r3, r4, r5, r6)
        guard (r0 | r1 | r2 | r3 | r4 | r5 | r6) != 0, cols > 0 else {
            return (1e9, .zero)
        }

        var best = 1e9
        var bestNorm = SIMD2<Double>.zero
        let halfX = pitchY * 0.395
        let halfY = pitchY * 0.395
        let cornerR = pitchY * 0.025
        let roundR = pitchY * 0.41

        for row in 0..<7 {
            let bits: UInt32 = switch row {
            case 0: rows.0; case 1: rows.1; case 2: rows.2
            case 3: rows.3; case 4: rows.4; case 5: rows.5
            default: rows.6
            }
            if bits == 0 { continue }
            let cy = (Double(row) + 0.5) * pitchY
            let dy = localY - cy
            for col in 0..<cols where (bits & (UInt32(1) << col)) != 0 {
                let cx = (Double(col) + 0.5) * pitchX
                let dx = localX - cx
                if squareMesa {
                    let qx = abs(dx) - (halfX - cornerR)
                    let qy = abs(dy) - (halfY - cornerR)
                    let d = hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - cornerR
                    if d < best {
                        best = d
                        bestNorm = SIMD2(dx / max(halfX, 1e-6), dy / max(halfY, 1e-6))
                    }
                } else {
                    let d = hypot(dx, dy) - roundR
                    if d < best { best = d }
                }
            }
        }
        return (best, bestNorm)
    }

    private static func sevenSegSDF(
        _ glyph: SIMD4<Float>, rawX: Double, gy: Double, stroke: Double
    ) -> Double {
        guard glyph.x <= -0.5, rawX >= -0.45, rawX <= 1.45, gy >= -0.35, gy <= 1.35 else { return 1e9 }
        let code = UInt32(-glyph.x + 0.5) &- 1
        guard code != 0 else { return 1e9 }
        let gx = rawX + (gy - 0.5) * 0.13
        if (code & 128) != 0 { return sqrt(capsuleDistanceSquared(gx, gy, 0.52, 0.08, 0.44, 0.28)) - stroke * 0.9 }
        if (code & 256) != 0 { return hypot(gx - 0.50, gy - 0.88) - stroke * 1.15 }
        if (code & 512) != 0 { return min(hypot(gx - 0.50, gy - 0.34), hypot(gx - 0.50, gy - 0.68)) - stroke * 1.05 }
        if (code & 1024) != 0 { return sqrt(capsuleDistanceSquared(gx, gy, 0.24, 0.50, 0.76, 0.50)) - stroke }
        var best = 1e9
        let l = 0.22, r = 0.78, t = 0.10, m = 0.50, b = 0.90, g = 0.075
        if (code & 1) != 0  { best = min(best, capsuleDistanceSquared(gx, gy, l + g, t, r - g, t)) }
        if (code & 2) != 0  { best = min(best, capsuleDistanceSquared(gx, gy, r, t + g, r, m - g)) }
        if (code & 4) != 0  { best = min(best, capsuleDistanceSquared(gx, gy, r, m + g, r, b - g)) }
        if (code & 8) != 0  { best = min(best, capsuleDistanceSquared(gx, gy, l + g, b, r - g, b)) }
        if (code & 16) != 0 { best = min(best, capsuleDistanceSquared(gx, gy, l, m + g, l, b - g)) }
        if (code & 32) != 0 { best = min(best, capsuleDistanceSquared(gx, gy, l, t + g, l, m - g)) }
        if (code & 64) != 0 { best = min(best, capsuleDistanceSquared(gx, gy, l + g, m, r - g, m)) }
        return best < 1e8 ? sqrt(best) - stroke : 1e9
    }
}

nonisolated extension DateBackConfig.Style {
    /// Hardware character ROM revision paired with this emitter geometry:
    /// `.gen2Mesa` for hollow-square planar Autoboy mesas (`Autoboy`),
    /// `.gen3Dot` for compact circular-dot matrices (`5×7 Matrix` and rebate EXIF).
    var romVariant: DateBackGlyphs.ROMVariant {
        isSquareMesa ? .gen2Mesa : .gen3Dot
    }
}
