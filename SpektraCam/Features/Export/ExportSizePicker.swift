import SwiftUI

/// Global size options ordered from highest to lowest resolution, with progressive Custom controls.
struct ExportSizePicker: View {
    @Binding var size: PhotoExporter.Size
    /// The edit has a sized paper layout, so a print resolution means something.
    var allowsPrint = false
    private enum TopMode: Hashable { case full, large, medium, small, custom }
    private enum CustomMode: Hashable { case longEdge, percent, print }

    private var topMode: TopMode {
        switch size.tier {
        case .full: .full
        case .large: .large
        case .medium: .medium
        case .small: .small
        case nil:
            if case .print = size, !allowsPrint { .full } else { .custom }
        }
    }

    private var customMode: CustomMode {
        switch size {
        case .longEdge: .longEdge
        case .percent: .percent
        case .print: allowsPrint ? .print : .longEdge
        case .original: .longEdge
        }
    }

    var body: some View {
        Picker(String(localized: "export.size", defaultValue: "Size"), selection: Binding(get: { topMode }, set: { next in
            switch next {
            case .full: size = PhotoExporter.SizeTier.full.exportSize
            case .large: size = PhotoExporter.SizeTier.large.exportSize
            case .medium: size = PhotoExporter.SizeTier.medium.exportSize
            case .small: size = PhotoExporter.SizeTier.small.exportSize
            case .custom:
                if size.tier != nil { size = .longEdge(2048) }
            }
        })) {
            ForEach(PhotoExporter.SizeTier.allCases) { tier in
                if tier == .full {
                    Text(tier.shortTitle).tag(TopMode.full)
                } else {
                    Text(verbatim: tier.shortTitle).tag(
                        tier == .large ? TopMode.large : (tier == .medium ? TopMode.medium : TopMode.small))
                }
            }
            Text(String(localized: "export.size.custom", defaultValue: "Custom")).tag(TopMode.custom)
        }
        .pickerStyle(.segmented).accessibilityIdentifier("export.size")
        if topMode == .custom {
            Picker(String(localized: "export.size.custom", defaultValue: "Custom"), selection: Binding(get: { customMode }, set: { next in
                switch next {
                case .longEdge: size = .longEdge(2048)
                case .percent: size = .percent(75)
                case .print: size = .print(ppi: 300)
                }
            })) {
                Text(String(localized: "export.size.long_edge", defaultValue: "Long edge")).tag(CustomMode.longEdge)
                Text(String(localized: "export.size.percent", defaultValue: "Percent")).tag(CustomMode.percent)
                if allowsPrint { Text(String(localized: "export.size.print", defaultValue: "Print")).tag(CustomMode.print) }
            }
            .pickerStyle(.segmented).accessibilityIdentifier("export.size.customMode")
            switch size {
            case .original:
                EmptyView()
            case .longEdge(let pixels):
                let choices =
                    PhotoExporter.Size.longEdgePresets.contains(pixels)
                    ? PhotoExporter.Size.longEdgePresets
                    : (PhotoExporter.Size.longEdgePresets + [pixels]).sorted(by: >)
                Picker(String(localized: "export.size.long_edge", defaultValue: "Long edge"),
                       selection: Binding(get: { pixels }, set: { size = .longEdge($0) })) {
                    ForEach(choices, id: \.self) { Text(verbatim: "\($0) px").tag($0) }
                }
                .accessibilityIdentifier("export.size.longEdge")
            case .percent(let percent):
                let choices =
                    PhotoExporter.Size.percentPresets.contains(percent)
                    ? PhotoExporter.Size.percentPresets
                    : (PhotoExporter.Size.percentPresets + [percent]).sorted(by: >)
                Picker(String(localized: "export.size.percent", defaultValue: "Percent"),
                       selection: Binding(get: { percent }, set: { size = .percent($0) })) {
                    ForEach(choices, id: \.self) { Text(verbatim: "\($0) %").tag($0) }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("export.size.percent")
            case .print(let ppi):
                let choices =
                    PhotoExporter.Size.ppiPresets.contains(ppi)
                    ? PhotoExporter.Size.ppiPresets
                    : (PhotoExporter.Size.ppiPresets + [ppi]).sorted(by: >)
                Picker(String(localized: "export.size.print", defaultValue: "Print"),
                       selection: Binding(get: { ppi }, set: { size = .print(ppi: $0) })) {
                    ForEach(choices, id: \.self) { Text(verbatim: "\($0) ppi").tag($0) }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("export.size.print")
            }
        }
    }
    /// "6000 × 4000 px · 24.0 MP"
    static func describe(width: Int, height: Int) -> String {
        let megapixels = (Double(width) * Double(height) / 1_000_000).formatted(.number.precision(.fractionLength(1)))
        return "\(width) × \(height) px · \(megapixels) MP"
    }
}

/// Shared format, JPEG compression, and privacy controls across single and batch export sheets.
struct ExportFormatControls: View {
    @Binding var format: PhotoExporter.Format
    @Binding var quality: Double
    @Binding var hideLocation: Bool

    var body: some View {
        Picker(
            String(localized: "export.format", defaultValue: "Format"),
            selection: $format
        ) {
            ForEach(PhotoExporter.Format.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        if format == .jpeg {
            Picker(
                String(localized: "export.jpeg_quality", defaultValue: "JPEG quality"),
                selection: Binding(
                    get: { PhotoExporter.QualityPreset.nearest(to: quality) },
                    set: { quality = $0.rawValue }
                )
            ) {
                ForEach(PhotoExporter.QualityPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .pickerStyle(.segmented)
        }
        Toggle(isOn: $hideLocation) {
            Label(
                String(localized: "export.hide_location", defaultValue: "Hide location"),
                systemImage: "location.slash"
            )
        }
        .accessibilityIdentifier("export.hideLocation")
    }
}
