import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct ExportChecks {
    static func main() throws {
        func image(_ width: Int, _ height: Int) -> CGImage {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
            return context.makeImage()!
        }
        func encode(_ bitmap: CGImage, orientation: Int) -> Data {
            let bytes = NSMutableData()
            let destination = CGImageDestinationCreateWithData(bytes, UTType.tiff.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, bitmap, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            precondition(CGImageDestinationFinalize(destination))
            return bytes as Data
        }
        let source = image(200, 120)
        for orientation in 1...8 {
            let data = encode(source, orientation: orientation), original = data
            let result = try PhotoExporter.renderOriginal(data, crop: CropSelection(), geometry: ImageGeometry())
            precondition(result.width == (orientation >= 5 ? 120 : 200))
            precondition(result.height == (orientation >= 5 ? 200 : 120))
            let expected = CIImage(cgImage: source).oriented(forExifOrientation: Int32(orientation))
            let context = CIContext(options: [.workingColorSpace: NSNull()])
            let golden = context.createCGImage(expected, from: expected.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
            func pixels(_ cg: CGImage) -> [UInt8] {
                let c = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: cg.width * cg.height * 4))
            }
            precondition(pixels(result) == pixels(golden), "EXIF orientation mismatch: \(orientation)")
            precondition(data == original)
        }
        let large = encode(image(3072, 2048), orientation: 1)
        let imported = ImportedPhoto.decode(large, maximum: 1080)!
        precondition(imported.preview.width == 1080 && imported.preview.height == 720)
        precondition(imported.width == 3072 && imported.height == 2048 && imported.data == large)
        var crop = CropSelection(); crop.setAspect(.square, imageAspect: 1.5)
        let full = try PhotoExporter.renderOriginal(large, crop: CropSelection(), geometry: ImageGeometry())
        precondition(full.width == 3072 && full.height == 2048, "Preview-sized export")
        let square = try PhotoExporter.renderOriginal(large, crop: crop, geometry: ImageGeometry())
        precondition(square.width == 2048 && square.height == 2048)
        let directory = FileManager.default.temporaryDirectory.appending(path: "Spektrafilm-Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        for format in PhotoExporter.Format.allCases {
            let url = try PhotoExporter.write(
                square, format: format, directory: directory,
                sourceFilename: "CustomStem.dng", namingMode: .spektraCam)
            precondition(url.lastPathComponent.hasPrefix("SC_"), "Expected SC_ naming prefix: \(url.lastPathComponent)")
            let originalURL = try PhotoExporter.write(
                square, format: format, directory: directory,
                sourceFilename: "CustomStem.dng", namingMode: .original)
            precondition(
                originalURL.deletingPathExtension().lastPathComponent == "CustomStem",
                "Expected original stem naming: \(originalURL.lastPathComponent)")
            let encoded = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let decoded = CGImageSourceCreateImageAtIndex(encoded, 0, nil)!
            precondition(decoded.width == 2048 && decoded.height == 2048)
            precondition(decoded.colorSpace?.model == .rgb)
        }
        // Verify global Full / L / M / S export size tiers & economic JPEG compression (< 5 MB at L).
        precondition(PhotoExporter.SizeTier.full.exportSize == .original)
        precondition(PhotoExporter.SizeTier.large.exportSize == .longEdge(3840))
        precondition(PhotoExporter.SizeTier.medium.exportSize == .longEdge(2560))
        precondition(PhotoExporter.SizeTier.small.exportSize == .longEdge(1080))
        precondition(PhotoExporter.Size.longEdge(3840).tier == .large)
        precondition(PhotoExporter.Size.longEdge(2048).tier == nil)
        precondition(abs(PhotoExporter.defaultQuality() - PhotoExporter.QualityPreset.high.rawValue) < 1e-9
                     || PhotoExporter.defaultQuality() <= 0.94)

        let gw = 3840, gh = 2880
        var noisy = [UInt8](repeating: 255, count: gw * gh * 4)
        var rng: UInt64 = 0x5EED123456789ABC
        for i in stride(from: 0, to: noisy.count, by: 4) {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let n = Int(Int64(bitPattern: rng) >> 56) / 10 // +/- 12 grain fluctuation
            noisy[i] = UInt8(clamping: 128 + n)
            noisy[i + 1] = UInt8(clamping: 124 + n)
            noisy[i + 2] = UInt8(clamping: 118 + n)
        }
        let noisyCtx = CGContext(
            data: &noisy, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let noisyCG = noisyCtx.makeImage()!
        let largeURL = try PhotoExporter.write(
            noisyCG, format: .jpeg, quality: PhotoExporter.SizeTier.large.ezJPEGQuality,
            directory: directory)
        let largeBytes = (try? largeURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
        precondition(largeBytes < 5_000_000,
                     "Grainy L (3840px) JPEG exceeded 5 MB budget: \(largeBytes) bytes")
        let clampedURL = try PhotoExporter.write(noisyCG, format: .jpeg, quality: 1.0, directory: directory)
        let clampedBytes = (try? clampedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
        precondition(clampedBytes < 9_000_000,
                     "Clamped 4:2:0 JPEG unexpectedly hit 4:4:4 bloat: \(clampedBytes) bytes")

        // Verify GPS stripping and lossless GPS rewriting across JPEG & PNG while preserving capture EXIF.
        func encodeWithGPS(_ bitmap: CGImage) -> Data {
            let bytes = NSMutableData()
            let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)!
            let props: [CFString: Any] = [
                kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSLatitude: 37.7749,
                    kCGImagePropertyGPSLatitudeRef: "N",
                    kCGImagePropertyGPSLongitude: 122.4194,
                    kCGImagePropertyGPSLongitudeRef: "W",
                ] as [CFString: Any],
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifDateTimeOriginal: "2026:12:04 18:30:00",
                    kCGImagePropertyExifFNumber: 2.0,
                ] as [CFString: Any],
            ]
            CGImageDestinationAddImage(dest, bitmap, props as CFDictionary)
            precondition(CGImageDestinationFinalize(dest))
            return bytes as Data
        }
        func readProperties(_ url: URL) -> [CFString: Any] {
            let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
            return (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        }
        let gpsSource = encodeWithGPS(source)
        for format in PhotoExporter.Format.allCases {
            let withGPS = try PhotoExporter.write(
                source, format: format, directory: directory,
                sourceData: gpsSource, sourceType: UTType.jpeg.identifier, includeGPS: true)
            let withGPSProps = readProperties(withGPS)
            precondition(withGPSProps[kCGImagePropertyGPSDictionary] != nil,
                         "Expected GPS metadata when includeGPS=true (\(format.rawValue))")
            precondition((withGPSProps[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:04 18:30:00",
                         "Capture EXIF missing when includeGPS=true (\(format.rawValue))")

            let withoutGPS = try PhotoExporter.write(
                source, format: format, directory: directory,
                sourceData: gpsSource, sourceType: UTType.jpeg.identifier, includeGPS: false)
            let withoutGPSProps = readProperties(withoutGPS)
            precondition(withoutGPSProps[kCGImagePropertyGPSDictionary] == nil,
                         "GPS leaked when includeGPS=false (\(format.rawValue))")
            precondition((withoutGPSProps[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:04 18:30:00",
                         "Capture EXIF dropped when stripping GPS (\(format.rawValue))")

            let stripped = try PhotoExporter.rewritingGPS(
                at: withGPS, format: format, sourceData: gpsSource,
                sourceType: UTType.jpeg.identifier, includeGPS: false)
            precondition(!FileManager.default.fileExists(atPath: withGPS.path),
                         "Old temp export file was not deleted after rewritingGPS")
            precondition(readProperties(stripped)[kCGImagePropertyGPSDictionary] == nil,
                         "rewritingGPS(includeGPS: false) kept GPS (\(format.rawValue))")

            let restored = try PhotoExporter.rewritingGPS(
                at: stripped, format: format, sourceData: gpsSource,
                sourceType: UTType.jpeg.identifier, includeGPS: true)
            precondition(!FileManager.default.fileExists(atPath: stripped.path),
                         "Intermediate temp export file was not deleted after restoring GPS")
            precondition(readProperties(restored)[kCGImagePropertyGPSDictionary] != nil,
                         "rewritingGPS(includeGPS: true) failed to restore GPS (\(format.rawValue))")
        }
        print("PASS: eight EXIF orientations, 1080px preview, source preservation, full-resolution crop, SC_ & original naming, Full/L/M/S tiers (L=\(largeBytes/1024) KB), GPS hide/restore, JPEG/PNG round-trips")
    }
}
