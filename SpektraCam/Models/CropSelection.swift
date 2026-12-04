import CoreGraphics
import Foundation

/// Non-destructive crop, normalized to each axis after the upright geometry transform. ED-03.
/// Origin is top-left. Upstream crop_size uses the long edge, requiring conversion.
nonisolated struct CropSelection: Codable, Equatable, Sendable {
    static let fullImage = CGRect(x: 0, y: 0, width: 1, height: 1)
    var normalizedRect = fullImage
    var aspect: CropAspect = .original
    var orientation: CropOrientation = .automatic

    init(
        normalizedRect: CGRect = fullImage,
        aspect: CropAspect = .original,
        orientation: CropOrientation = .automatic
    ) {
        self.normalizedRect = normalizedRect
        self.aspect = aspect
        self.orientation = orientation
    }

    enum CodingKeys: String, CodingKey {
        case normalizedRect, aspect, orientation
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        normalizedRect = try values.decodeIfPresent(CGRect.self, forKey: .normalizedRect) ?? Self.fullImage
        var decodedOrientation = try values.decodeIfPresent(CropOrientation.self, forKey: .orientation) ?? .automatic
        let rawAspect = try values.decodeIfPresent(String.self, forKey: .aspect) ?? CropAspect.original.rawValue
        switch rawAspect {
        case "3:4":
            aspect = .fourThree
            if decodedOrientation == .automatic { decodedOrientation = .portrait }
        case "2:3":
            aspect = .threeTwo
            if decodedOrientation == .automatic { decodedOrientation = .portrait }
        case "9:16":
            aspect = .sixteenNine
            if decodedOrientation == .automatic { decodedOrientation = .portrait }
        default:
            aspect = CropAspect(rawValue: rawAspect) ?? .original
        }
        orientation = decodedOrientation
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(normalizedRect, forKey: .normalizedRect)
        try container.encode(aspect, forKey: .aspect)
        try container.encode(orientation, forKey: .orientation)
    }

    /// Resolves automatic orientation against the upright photo's shape.
    /// Square sources resolve to horizontal (landscape) by default.
    func resolvedOrientation(imageAspect: CGFloat) -> CropOrientation {
        switch orientation {
        case .portrait: .portrait
        case .landscape: .landscape
        case .automatic: imageAspect < 1.0 ? .portrait : .landscape
        }
    }

    func effectiveRatio(imageAspect: CGFloat) -> CGFloat? {
        guard let ratio = aspect.ratio(imageAspect: imageAspect) else { return nil }
        switch resolvedOrientation(imageAspect: imageAspect) {
        case .portrait: return min(ratio, 1 / ratio)
        case .landscape, .automatic: return max(ratio, 1 / ratio)
        }
    }

    mutating func setOrientation(_ orientation: CropOrientation, imageAspect: CGFloat) {
        guard aspect.isRotatable(imageAspect: imageAspect) else { return }
        self.orientation = orientation
        applyCurrentRatio(imageAspect: imageAspect)
    }

    mutating func toggleOrientation(imageAspect: CGFloat) {
        guard aspect.isRotatable(imageAspect: imageAspect) else { return }
        let next: CropOrientation = resolvedOrientation(imageAspect: imageAspect) == .portrait ? .landscape : .portrait
        setOrientation(next, imageAspect: imageAspect)
    }

    mutating func rotateLeft(imageAspect: CGFloat) {
        let old = normalizedRect
        let newAspect = old.height / (old.width * imageAspect)
        normalizedRect = CGRect(
            x: old.minY, y: 1 - old.maxX,
            width: old.height, height: old.width)
        orientation = newAspect >= 1 ? .landscape : .portrait
    }

    mutating func flipHorizontal() { normalizedRect.origin.x = 1 - normalizedRect.maxX }
    mutating func flipVertical() { normalizedRect.origin.y = 1 - normalizedRect.maxY }

    mutating func setAspect(_ aspect: CropAspect, imageAspect: CGFloat) {
        self.aspect = aspect
        if aspect == .free || aspect == .original || !aspect.isRotatable(imageAspect: imageAspect) {
            self.orientation = .automatic
        }
        applyCurrentRatio(imageAspect: imageAspect)
    }

    private mutating func applyCurrentRatio(imageAspect: CGFloat) {
        guard let ratio = effectiveRatio(imageAspect: imageAspect), imageAspect > 0 else { return }
        let normalizedRatio = ratio / imageAspect
        let width = min(1, normalizedRatio)
        let height = width / normalizedRatio
        normalizedRect = CGRect(
            x: clamp(normalizedRect.midX - width / 2, 0, 1 - width),
            y: clamp(normalizedRect.midY - height / 2, 0, 1 - height),
            width: width, height: height
        )
    }

    /// Trim the existing window to a required aperture without stretching or revealing
    /// previously excluded content. The interactive Crop tool uses this same selection.
    mutating func constrain(to aspect: CropAspect, orientation: CropOrientation, imageAspect: CGFloat) {
        self.aspect = aspect
        self.orientation = orientation
        guard let ratio = effectiveRatio(imageAspect: imageAspect), imageAspect > 0 else { return }
        let old = normalizedRect.intersection(Self.fullImage)
        guard !old.isNull, !old.isEmpty else { return }
        let normalizedRatio = ratio / imageAspect
        let width = min(old.width, old.height * normalizedRatio)
        let height = min(old.height, old.width / normalizedRatio)
        // Avoid accumulating floating-point trimming during a drag or repeated render.
        guard abs(width - old.width) > 1e-10 || abs(height - old.height) > 1e-10 else { return }
        normalizedRect = CGRect(x: width == old.width ? old.minX : old.midX - width / 2,
                                y: height == old.height ? old.minY : old.midY - height / 2,
                                width: width, height: height)
    }

    mutating func move(from start: CGRect, by delta: CGSize) {
        normalizedRect = CGRect(
            x: clamp(start.minX + delta.width, 0, 1 - start.width),
            y: clamp(start.minY + delta.height, 0, 1 - start.height),
            width: start.width, height: start.height
        )
    }

    mutating func resize(
        from start: CGRect, corner: CropCorner, by delta: CGSize, imageAspect: CGFloat
    ) {
        let anchor = corner.opposite.position(in: start)
        let point = corner.position(in: start)
        let signX: CGFloat = corner.isLeft ? -1 : 1
        let signY: CGFloat = corner.isTop ? -1 : 1
        let availableWidth = corner.isLeft ? anchor.x : 1 - anchor.x
        let availableHeight = corner.isTop ? anchor.y : 1 - anchor.y
        var width = signX * (point.x + delta.width - anchor.x)
        var height = signY * (point.y + delta.height - anchor.y)

        if let ratio = effectiveRatio(imageAspect: imageAspect) {
            let normalizedRatio = ratio / imageAspect
            // Project the finger delta onto the constrained corner diagonal in image pixels.
            // This avoids switching axes abruptly as the fingertip crosses the diagonal.
            let dx = signX * delta.width
            let dy = signY * delta.height
            let r = normalizedRatio
            let change =
                (dx * imageAspect * imageAspect + dy / r)
                / (imageAspect * imageAspect + 1 / (r * r))
            width = start.width + change
            let maximum = min(availableWidth, availableHeight * normalizedRatio)
            let minimum = min(maximum, min(0.08, 0.08 * normalizedRatio))
            width = clamp(width, minimum, maximum)
            height = width / normalizedRatio
        } else {
            width = clamp(width, min(0.08, availableWidth), availableWidth)
            height = clamp(height, min(0.08, availableHeight), availableHeight)
        }

        normalizedRect = CGRect(
            x: corner.isLeft ? anchor.x - width : anchor.x,
            y: corner.isTop ? anchor.y - height : anchor.y,
            width: width, height: height
        )
    }

    mutating func resizeEdge(
        from start: CGRect, edge: CropEdge, by delta: CGSize, imageAspect: CGFloat
    ) {
        if let ratio = effectiveRatio(imageAspect: imageAspect), imageAspect > 0 {
            let normalizedRatio = ratio / imageAspect
            switch edge {
            case .left, .right:
                let anchorX = edge == .left ? start.maxX : start.minX
                let availableW = edge == .left ? anchorX : 1 - anchorX
                let maximumW = min(availableW, normalizedRatio)
                let minimumW = min(maximumW, min(0.08, 0.08 * normalizedRatio))
                let rawW = edge == .left ? (anchorX - (start.minX + delta.width)) : (start.width + delta.width)
                let width = clamp(rawW, minimumW, maximumW)
                let height = width / normalizedRatio
                normalizedRect = CGRect(
                    x: edge == .left ? anchorX - width : anchorX,
                    y: clamp(start.midY - height / 2, 0, 1 - height),
                    width: width, height: height
                )
            case .top, .bottom:
                let anchorY = edge == .top ? start.maxY : start.minY
                let availableH = edge == .top ? anchorY : 1 - anchorY
                let maximumH = min(availableH, 1 / normalizedRatio)
                let minimumH = min(maximumH, min(0.08, 0.08 / normalizedRatio))
                let rawH = edge == .top ? (anchorY - (start.minY + delta.height)) : (start.height + delta.height)
                let height = clamp(rawH, minimumH, maximumH)
                let width = height * normalizedRatio
                normalizedRect = CGRect(
                    x: clamp(start.midX - width / 2, 0, 1 - width),
                    y: edge == .top ? anchorY - height : anchorY,
                    width: width, height: height
                )
            }
            return
        }

        var next = start
        switch edge {
        case .top:
            let anchorY = start.maxY
            let top = clamp(start.minY + delta.height, 0, anchorY - min(0.08, anchorY))
            next = CGRect(x: start.minX, y: top, width: start.width, height: anchorY - top)
        case .bottom:
            let anchorY = start.minY
            let maxH = 1 - anchorY
            let height = clamp(start.height + delta.height, min(0.08, maxH), maxH)
            next = CGRect(x: start.minX, y: anchorY, width: start.width, height: height)
        case .left:
            let anchorX = start.maxX
            let left = clamp(start.minX + delta.width, 0, anchorX - min(0.08, anchorX))
            next = CGRect(x: left, y: start.minY, width: anchorX - left, height: start.height)
        case .right:
            let anchorX = start.minX
            let maxW = 1 - anchorX
            let width = clamp(start.width + delta.width, min(0.08, maxW), maxW)
            next = CGRect(x: anchorX, y: start.minY, width: width, height: start.height)
        }
        normalizedRect = next
    }

    /// Whether this selection carries a named frame ratio worth transferring across photos.
    /// `.original` (no ratio) and `.free` (arbitrary per-photo box trim) do not travel as a Frame.
    var hasPortableFrame: Bool {
        aspect != .original && aspect != .free
    }

    /// Portable frame definition stripped of per-photo pan/zoom (`normalizedRect = fullImage`)
    /// and forced to `.automatic` orientation so portrait and landscape targets frame naturally.
    var portableFrame: Self {
        guard hasPortableFrame else { return Self() }
        return Self(normalizedRect: Self.fullImage, aspect: aspect, orientation: .automatic)
    }

    /// Resolves a portable frame (`normalizedRect == fullImage`) into a centered crop rect
    /// for an upright image of `imageAspect`; existing explicit rects are preserved as-is.
    func resolvedNormalizedRect(imageAspect: CGFloat) -> CGRect {
        if hasPortableFrame && normalizedRect == Self.fullImage && imageAspect > 0 {
            var resolved = self
            resolved.setAspect(aspect, imageAspect: imageAspect)
            return resolved.normalizedRect.intersection(Self.fullImage)
        }
        return normalizedRect.intersection(Self.fullImage)
    }

    /// Convert image coordinates to integral pixels, never screen coordinates.
    func pixelRect(in pixelSize: CGSize) -> CGRect {
        guard pixelSize.width >= 1, pixelSize.height >= 1 else {
            return .zero
        }
        let rect = resolvedNormalizedRect(imageAspect: pixelSize.width / pixelSize.height)
        guard !rect.isEmpty, !rect.isNull else {
            return .zero
        }
        let width = max(
            1, min(pixelSize.width, (rect.width * pixelSize.width).rounded(.toNearestOrEven)))
        let height = max(
            1, min(pixelSize.height, (rect.height * pixelSize.height).rounded(.toNearestOrEven)))
        return CGRect(
            x: clamp(
                (rect.minX * pixelSize.width).rounded(.toNearestOrEven), 0, pixelSize.width - width),
            y: clamp(
                (rect.minY * pixelSize.height).rounded(.toNearestOrEven), 0,
                pixelSize.height - height),
            width: width, height: height
        )
    }

    private func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }
}

nonisolated enum CropAspect: String, CaseIterable, Identifiable, Codable, Sendable {
    case free = "Free"
    case original = "Original"
    case square = "1:1"
    case fiveFour = "5:4"
    case fourThree = "4:3"
    case sevenFive = "7:5"
    case threeTwo = "3:2"
    case sixteenNine = "16:9"
    case cinemaFlat = "1.85:1"
    case cinemaScope = "2.39:1"
    case rollSquare = "120 · 6×6 (square)"
    case roll645 = "120 · 6×4.5"
    case roll67 = "120 · 6×7"
    case super35ANSI = "Super 35 · ANSI 24.9×18.7 mm"
    case super16ARRI = "Super 16 · ARRI 12.35×7.5 mm"
    case super8Camera = "Super 8 · camera 5.79×4.01 mm"
    case seventyFivePerf = "70 mm · 5-perf presentation 2.20:1"
    case imaxFifteenPerf = "IMAX 15/70 · presentation 1.43:1"
    case panorama135 = "135 · Panorama 36×13 mm"
    case fourteenEleven = "14:11"
    case isoA4 = "A4"

    var id: Self { self }
    var title: String {
        switch self {
        case .free: String(localized: "crop.aspect.free", defaultValue: "Free")
        case .original: String(localized: "crop.aspect.original", defaultValue: "Original")
        case .rollSquare:
            String(localized: "crop.aspect.rollSquare", defaultValue: "120 · 6×6 (square)")
        case .super35ANSI:
            String(
                localized: "crop.aspect.super35ANSI", defaultValue: "Super 35 · ANSI 24.9×18.7 mm")
        case .super16ARRI:
            String(
                localized: "crop.aspect.super16ARRI", defaultValue: "Super 16 · ARRI 12.35×7.5 mm")
        case .super8Camera:
            String(
                localized: "crop.aspect.super8Camera", defaultValue: "Super 8 · camera 5.79×4.01 mm"
            )
        case .seventyFivePerf:
            String(
                localized: "crop.aspect.seventyFivePerf",
                defaultValue: "70 mm · 5-perf presentation 2.20:1")
        case .imaxFifteenPerf:
            String(
                localized: "crop.aspect.imaxFifteenPerf",
                defaultValue: "IMAX 15/70 · presentation 1.43:1")
        case .panorama135:
            String(
                localized: "crop.aspect.panorama135",
                defaultValue: "135 · Panorama 36×13 mm")
        case .fourteenEleven:
            String(localized: "crop.aspect.fourteenEleven", defaultValue: "11×14 · print")
        case .isoA4:
            String(localized: "crop.aspect.isoA4", defaultValue: "A4 · ISO print")
        default: rawValue
        }
    }

    func isRotatable(imageAspect: CGFloat) -> Bool {
        switch self {
        case .free, .square, .rollSquare:
            return false
        case .original:
            return abs(imageAspect - 1.0) > 1e-4
        default:
            return true
        }
    }

    func ratio(imageAspect: CGFloat) -> CGFloat? {
        switch self {
        case .free: nil
        case .original: imageAspect
        case .square: 1
        case .fiveFour: 5.0 / 4.0
        case .fourThree: 4.0 / 3.0
        case .sevenFive: 7.0 / 5.0
        case .threeTwo: 3.0 / 2.0
        case .sixteenNine: 16.0 / 9.0
        case .cinemaFlat: 1.85
        case .cinemaScope: 2.39
        case .rollSquare: 1
        case .roll645: 56 / 41.5
        case .roll67: 69.5 / 56
        case .super35ANSI: 24.9 / 18.7
        case .super16ARRI: 12.35 / 7.5
        case .super8Camera: 5.79 / 4.01
        case .seventyFivePerf: 2.20
        case .imaxFifteenPerf: 1.43
        case .panorama135: 36.0 / 13.0
        case .fourteenEleven: 14.0 / 11.0
        case .isoA4: 297.0 / 210.0
        }
    }
}

nonisolated enum CropOrientation: String, CaseIterable, Codable, Sendable {
    case automatic, portrait, landscape
}

nonisolated enum CropEdge: String, CaseIterable, Identifiable, Codable, Sendable {
    case top, bottom, left, right
    var id: Self { self }
    var isVerticalAxis: Bool { self == .top || self == .bottom }
    var title: String {
        switch self {
        case .top:
            String(localized: "crop.edge.top", defaultValue: "Top crop edge")
        case .bottom:
            String(localized: "crop.edge.bottom", defaultValue: "Bottom crop edge")
        case .left:
            String(localized: "crop.edge.left", defaultValue: "Left crop edge")
        case .right:
            String(localized: "crop.edge.right", defaultValue: "Right crop edge")
        }
    }
    func position(in rect: CGRect) -> CGPoint {
        switch self {
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        }
    }
}

nonisolated enum CropCorner: String, CaseIterable, Identifiable, Codable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: Self { self }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
    var title: String {
        switch self {
        case .topLeft:
            String(
                localized: "crop.corner.top_left",
                defaultValue: "Top left crop corner")
        case .topRight:
            String(
                localized: "crop.corner.top_right",
                defaultValue: "Top right crop corner")
        case .bottomLeft:
            String(
                localized: "crop.corner.bottom_left",
                defaultValue: "Bottom left crop corner")
        case .bottomRight:
            String(
                localized: "crop.corner.bottom_right",
                defaultValue: "Bottom right crop corner")
        }
    }
    var opposite: Self {
        switch self {
        case .topLeft: .bottomRight
        case .topRight: .bottomLeft
        case .bottomLeft: .topRight
        case .bottomRight: .topLeft
        }
    }
    func position(in rect: CGRect) -> CGPoint {
        CGPoint(x: isLeft ? rect.minX : rect.maxX, y: isTop ? rect.minY : rect.maxY)
    }
}
