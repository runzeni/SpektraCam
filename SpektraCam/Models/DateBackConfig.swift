import Foundation

/// Hardware quartz/LED Date & Data Back imprint settings.
/// Strictly uses date/EXIF data and fixed Canon Autoboy preset phrases (no free-text input).
nonisolated struct DateBackConfig: Codable, Equatable, Sendable {
    enum Style: String, CaseIterable, Codable, Identifiable, Sendable {
        case classic7Seg = "classic_7seg"
        case micro7Seg = "micro_7seg"
        case dotMatrix5x7 = "dot_matrix_5x7"
        case rebate135EXIF = "rebate_135_exif"
        case rebate120EXIF = "rebate_120_exif"

        var id: Self { self }
        var isRebate: Bool { self == .rebate135EXIF || self == .rebate120EXIF }
        var supportsAlphaText: Bool { self == .dotMatrix5x7 || isRebate }
        var title: String {
            switch self {
            case .classic7Seg:
                String(localized: "darkroom.date.style.classic", defaultValue: "Classic 7-Seg")
            case .micro7Seg:
                String(localized: "darkroom.date.style.micro", defaultValue: "Micro 7-Seg")
            case .dotMatrix5x7:
                String(localized: "darkroom.date.style.matrix", defaultValue: "5×7 Matrix")
            case .rebate135EXIF:
                String(localized: "darkroom.date.style.rebate135", defaultValue: "135 Rebate")
            case .rebate120EXIF:
                String(localized: "darkroom.date.style.rebate120", defaultValue: "120 Rebate")
            }
        }
    }

    enum ContentMode: String, CaseIterable, Codable, Identifiable, Sendable {
        case yyMMDD = "yy_mm_dd"
        case mmDDYY = "mm_dd_yy"
        case ddMMYY = "dd_mm_yy"
        case yyyyMMDD = "yyyy_mm_dd"
        case dateAndTime = "date_time"
        case exifSummary = "exif"
        case autoboyCaption = "preset_caption"

        var id: Self { self }
        var requiresAlphaMatrix: Bool { self == .exifSummary || self == .autoboyCaption }
        var title: String {
            switch self {
            case .yyMMDD: "'YY MM DD"
            case .mmDDYY: "MM DD 'YY"
            case .ddMMYY: "DD MM 'YY"
            case .yyyyMMDD: "YYYY.MM.DD"
            case .dateAndTime: "'YY MM DD HH:MM"
            case .exifSummary:
                String(localized: "darkroom.date.content.exif", defaultValue: "EXIF Data")
            case .autoboyCaption:
                String(localized: "darkroom.date.content.caption", defaultValue: "Preset Caption")
            }
        }
    }

    /// Fixed Canon Autoboy QD multi-language/occasion preset stamps (C-1..C-8 style).
    enum AutoboyPhrase: String, CaseIterable, Codable, Identifiable, Sendable {
        case iLoveYou = "c1_i_love_you"
        case thankYou = "c2_thank_you"
        case happyBirthday = "c3_happy_birthday"
        case congratulations = "c4_congratulations"
        case happyNewYear = "c5_happy_new_year"
        case merryXmas = "c6_merry_xmas"
        case seasonsGreeting = "c7_seasons_greeting"
        case hello = "c8_hello"

        var id: Self { self }
        var stampText: String {
            switch self {
            case .iLoveYou: "♡I LOVE YOU♡"
            case .thankYou: "THANK YOU!"
            case .happyBirthday: "HAPPY BIRTHDAY"
            case .congratulations: "CONGRATULATIONS"
            case .happyNewYear: "HAPPY NEW YEAR"
            case .merryXmas: "MERRY X-MAS"
            case .seasonsGreeting: "SEASON'S GREETING"
            case .hello: "HELLO!"
            }
        }
    }

    enum LEDTone: String, CaseIterable, Codable, Identifiable, Sendable {
        case amber592nm = "amber_592"
        case orangeRed612nm = "orange_red_612"
        case deepRed630nm = "deep_red_630"
        case warmLamp2400K = "warm_2400k"

        var id: Self { self }
        var title: String {
            switch self {
            case .amber592nm: String(localized: "darkroom.date.tone.amber", defaultValue: "592 nm Amber")
            case .orangeRed612nm: String(localized: "darkroom.date.tone.orange", defaultValue: "612 nm Orange")
            case .deepRed630nm: String(localized: "darkroom.date.tone.red", defaultValue: "630 nm Red")
            case .warmLamp2400K: String(localized: "darkroom.date.tone.lamp", defaultValue: "2400 K Lamp")
            }
        }
    }

    enum Corner: String, CaseIterable, Codable, Identifiable, Sendable {
        case bottomRight = "bottom_right"
        case bottomLeft = "bottom_left"

        var id: Self { self }
        var title: String {
            switch self {
            case .bottomRight: String(localized: "darkroom.date.corner.right", defaultValue: "Bottom Right")
            case .bottomLeft: String(localized: "darkroom.date.corner.left", defaultValue: "Bottom Left")
            }
        }
    }

    var enabled = false
    var style: Style = .classic7Seg
    var content: ContentMode = .yyMMDD
    var autoboyPhrase: AutoboyPhrase = .iLoveYou
    var ledTone: LEDTone = .orangeRed612nm
    var intensity = 0.0
    var glow = 0.5
    var cameraFixedVerticalRotation = true
    var corner: Corner = .bottomRight
    var overrideDate: Date? = nil

    var resolvedStyle: Style {
        if content.requiresAlphaMatrix && !style.supportsAlphaText {
            return .dotMatrix5x7
        }
        return style
    }

    var isActiveInFrame: Bool {
        enabled && !resolvedStyle.isRebate
    }

    var isActiveRebate: Bool {
        enabled && resolvedStyle.isRebate
    }

    /// Date Back configuration that travels across photos inside LookClip or Formulae
    /// never carries a photo-specific date override.
    var portableCopy: Self {
        var copy = self
        copy.overrideDate = nil
        return copy
    }

    func resolvedStylesAvailable(for edge: FilmEdgeLayout?) -> [Style] {
        var styles: [Style] = [.classic7Seg, .micro7Seg, .dotMatrix5x7]
        if let edge {
            styles.append(edge.format == .roll120 ? .rebate120EXIF : .rebate135EXIF)
        }
        return styles
    }

    func formattedText(
        captureDate: Date?, metadata: PhotoMetadata?, timeZone: TimeZone = .current
    ) -> String {
        switch content {
        case .autoboyCaption:
            return autoboyPhrase.stampText
        case .exifSummary:
            return Self.formatEXIFSummary(metadata)
        case .yyMMDD, .mmDDYY, .ddMMYY, .yyyyMMDD, .dateAndTime:
            let date = overrideDate ?? captureDate ?? Date(timeIntervalSince1970: 1_767_225_600)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let year4 = comps.year ?? 2026
            let year2 = ((year4 % 100) + 100) % 100
            let month = comps.month ?? 1
            let day = comps.day ?? 1
            let hour = comps.hour ?? 0
            let minute = comps.minute ?? 0
            switch content {
            case .yyMMDD:
                return String(format: "'%02d %02d %02d", year2, month, day)
            case .mmDDYY:
                return String(format: "%02d %02d '%02d", month, day, year2)
            case .ddMMYY:
                return String(format: "%02d %02d '%02d", day, month, year2)
            case .yyyyMMDD:
                return String(format: "%04d.%02d.%02d", year4, month, day)
            case .dateAndTime:
                return String(format: "'%02d %02d %02d %02d:%02d", year2, month, day, hour, minute)
            case .exifSummary, .autoboyCaption:
                return ""
            }
        }
    }

    private static func formatEXIFSummary(_ metadata: PhotoMetadata?) -> String {
        guard let metadata else { return "DATA BACK READY" }
        var parts: [String] = []
        if let exposure = metadata.exposure, !exposure.isEmpty {
            let ascii = exposure
                .replacingOccurrences(of: "ƒ", with: "f")
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "s·", with: " ")
                .replacingOccurrences(of: "·", with: " ")
            parts.append(ascii)
        }
        if let lens = metadata.lens,
            let regex = try? NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*mm"#, options: .caseInsensitive),
            let match = regex.firstMatch(in: lens, range: NSRange(lens.startIndex..., in: lens)),
            let range = Range(match.range(at: 1), in: lens)
        {
            parts.append("\(lens[range])mm")
        }
        return parts.isEmpty ? "DATA BACK READY" : parts.joined(separator: " ")
    }
}
