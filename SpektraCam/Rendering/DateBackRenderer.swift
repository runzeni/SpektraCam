import CoreGraphics
import Foundation
import simd

/// Clean-room CPU Date & Data Back exposure helper for Optical-free 3D LUT, Original,
/// partial-Mix, and composed Film-Edge center/patch paths.
/// Uses the exact same `DateBackPlan` geometry and SDF coverage as the GPU kernel.
nonisolated enum DateBackRenderer {
    static func spectralWeights(
        tone: DateBackConfig.LEDTone, library: ModelLibrary?, filmID: String,
        rearExposed: Bool = true
    ) -> SIMD3<Float> {
        DateBackPlan.spectralWeights(
            tone: tone, library: library, filmID: filmID, rearExposed: rearExposed)
    }

    static func sRGBWeights(tone: DateBackConfig.LEDTone) -> SIMD3<Float> {
        DateBackPlan.sRGBWeights(tone: tone)
    }

    static func exposeRegion(
        _ input: SourceImageRenderer.Input,
        plan: DateBackPlan?,
        origin: (x: Int, y: Int) = (0, 0),
        fullSize: (width: Int, height: Int)? = nil,
        sceneExposureScale: Double = 1.0,
        isLinearScene: Bool = false,
        inPlace: Bool = false,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) throws -> SourceImageRenderer.Input {
        guard let plan else { return input }
        let w = input.width, h = input.height
        let full = fullSize ?? (width: w, height: h)
        let boxesBounds = plan.localPixelBoundsPerBox(
            bufferWidth: w, bufferHeight: h, origin: origin, fullSize: full)
        guard !boxesBounds.isEmpty else { return input }

        let ledGain = plan.linearGain(isLinearScene: isLinearScene, sceneExposureScale: sceneExposureScale)

        if let existingStore = input.store {
            let targetStore = inPlace ? existingStore : (try existingStore.cloned())
            let halfOutput = targetStore.format == .half
            for bounds in boxesBounds {
                let boxW = bounds.x1 - bounds.x0 + 1
                var row = [SIMD4<Float>](repeating: .zero, count: boxW)
                for y in bounds.y0...bounds.y1 {
                    if (y - bounds.y0) % 32 == 0, (Task.isCancelled || isCancelled?() == true) {
                        throw CancellationError()
                    }
                    let ptr = targetStore.base.advanced(by: y * targetStore.rowBytes)
                    var rowChanged = false
                    for x in bounds.x0...bounds.x1 {
                        let base: SIMD4<Float>
                        if halfOutput {
                            let h4 = ptr.assumingMemoryBound(to: SIMD4<UInt16>.self)[x]
                            base = SIMD4(
                                Float(Float16(bitPattern: h4.x)),
                                Float(Float16(bitPattern: h4.y)),
                                Float(Float16(bitPattern: h4.z)),
                                Float(Float16(bitPattern: h4.w)))
                        } else {
                            base = ptr.assumingMemoryBound(to: SIMD4<Float>.self)[x]
                        }
                        let coverage = plan.coverage(
                            globalX: origin.x + x, globalY: origin.y + y,
                            fullWidth: full.width, fullHeight: full.height)
                        if coverage <= 1e-4 {
                            row[x - bounds.x0] = base
                        } else {
                            let delta = ledGain * coverage
                            row[x - bounds.x0] = SIMD4(
                                base.x + delta.x, base.y + delta.y, base.z + delta.z, base.w)
                            rowChanged = true
                        }
                    }
                    if rowChanged {
                        row.withUnsafeBufferPointer { buf in
                            targetStore.write(
                                x: bounds.x0, y: y, width: boxW, height: 1,
                                from: buf.baseAddress!, sourceRowBytes: boxW * 16)
                        }
                    }
                }
            }
            return SourceImageRenderer.Input(pixels: [], width: w, height: h, store: targetStore)
        }

        var pixels = input.pixels
        for bounds in boxesBounds {
            for y in bounds.y0...bounds.y1 {
                if (y - bounds.y0) % 32 == 0, (Task.isCancelled || isCancelled?() == true) {
                    throw CancellationError()
                }
                let rowBase = y * w
                for x in bounds.x0...bounds.x1 {
                    let coverage = plan.coverage(
                        globalX: origin.x + x, globalY: origin.y + y,
                        fullWidth: full.width, fullHeight: full.height)
                    guard coverage > 1e-4 else { continue }
                    let idx = rowBase + x
                    let p = pixels[idx]
                    let delta = ledGain * coverage
                    pixels[idx] = SIMD4(p.x + delta.x, p.y + delta.y, p.z + delta.z, p.w)
                }
            }
        }
        return SourceImageRenderer.Input(pixels: pixels, width: w, height: h, store: nil)
    }

    /// Convenience entrypoint for whole-buffer linear exposure checks & benchmarks.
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
        let activeFilm = recipe.look.mode == .lut ? recipe.lutEffectsStockID : recipe.filmID
        let plan = DateBackPlan.imageSpace(
            config: config, recipe: recipe,
            sourceSize: CGSize(width: input.width, height: input.height),
            captureDate: captureDate, metadata: metadata,
            library: library, filmID: activeFilm)
        return try exposeRegion(
            input, plan: plan, sceneExposureScale: sceneExposureScale,
            isLinearScene: isLinearScene, isCancelled: isCancelled)
    }
}

private extension PixelStore {
    nonisolated func cloned() throws -> PixelStore {
        let copy = try PixelStore(width: width, height: height, format: format)
        memcpy(copy.base, base, length)
        return copy
    }
}
