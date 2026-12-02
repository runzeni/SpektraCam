import Accelerate
import CoreGraphics
import Foundation

/// Display-referred, sRGB code-value histograms. Accelerate performs conversion/counting;
/// no image work is performed while SwiftUI lays out the chart.
nonisolated struct PhotoHistogram: Sendable {
    let brightness: [UInt], red: [UInt], green: [UInt], blue: [UInt]

    init(brightness: [UInt], red: [UInt], green: [UInt], blue: [UInt]) {
        self.brightness = brightness
        self.red = red
        self.green = green
        self.blue = blue
    }

    static let empty = Self(
        brightness: Array(repeating: 0, count: 256), red: Array(repeating: 0, count: 256),
        green: Array(repeating: 0, count: 256), blue: Array(repeating: 0, count: 256))
    static func make(_ image: CGImage, roi: CGRect? = nil) -> Self {
        let target: CGImage
        if let roi {
            let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let clamped = roi.integral.intersection(full)
            if !clamped.isNull && clamped.width >= 1 && clamped.height >= 1 && clamped != full,
                let cropped = image.cropping(to: clamped)
            {
                target = cropped
            } else {
                target = image
            }
        } else {
            target = image
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var format = vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32,
            colorSpace: Unmanaged.passUnretained(space),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            version: 0, decode: nil, renderingIntent: .defaultIntent)
        var buffer = vImage_Buffer()
        guard
            withExtendedLifetime(
                space,
                { vImageBuffer_InitWithCGImage(&buffer, &format, nil, target, vImage_Flags(kvImageNoFlags)) })
                == kvImageNoError
        else { return .empty }
        defer { free(buffer.data) }
        var channels = Array(repeating: UInt(0), count: 4 * 256)
        channels.withUnsafeMutableBufferPointer { counts in
            var pointers = (0..<4).map {
                counts.baseAddress!.advanced(by: $0 * 256) as UnsafeMutablePointer<UInt>?
            }
            pointers.withUnsafeMutableBufferPointer {
                _ = vImageHistogramCalculation_ARGB8888(
                    &buffer, $0.baseAddress!, vImage_Flags(kvImageNoFlags))
            }
        }
        let w = target.width, h = target.height
        var luma = Array(repeating: UInt8(0), count: w * h)
        var brightness = Array(repeating: UInt(0), count: 256)
        luma.withUnsafeMutableBytes { bytes in
            var plane = vImage_Buffer(
                data: bytes.baseAddress!, height: buffer.height, width: buffer.width, rowBytes: w)
            let matrix: [Int16] = [0, 54, 183, 19]
            matrix.withUnsafeBufferPointer { weights in
                _ = vImageMatrixMultiply_ARGB8888ToPlanar8(
                    &buffer, &plane, weights.baseAddress!, 256, nil, 0, vImage_Flags(kvImageNoFlags))
            }
            brightness.withUnsafeMutableBufferPointer {
                _ = vImageHistogramCalculation_Planar8(&plane, $0.baseAddress!, vImage_Flags(kvImageNoFlags))
            }
        }
        return .init(
            brightness: brightness, red: Array(channels[256..<512]), green: Array(channels[512..<768]),
            blue: Array(channels[768..<1024]))
    }
}

actor HistogramWorker {
    static let shared = HistogramWorker()
    func make(_ image: CGImage, roi: CGRect? = nil) -> PhotoHistogram { PhotoHistogram.make(image, roi: roi) }
}
