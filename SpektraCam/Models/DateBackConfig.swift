import Foundation

/// Hardware quartz/LED Date & Data Back imprint settings.
/// Strictly uses date/EXIF data and fixed Canon Autoboy preset phrases (no free-text input).
nonisolated struct DateBackConfig: Codable, Equatable, Sendable {
    enum Style: String, CaseIterable, Codable, Identifiable, Sendable {
        case autoboySquare = "autoboy_square"
        case dotMatrix5x7 = "dot_matrix_5x7"
        case micro7Seg = "micro_7seg"
        case classic7Seg = "classic_7seg"
        case rebate135EXIF = "rebate_135_exif"
        case rebate120EXIF = "rebate_120_exif"

        var id: Self { self }
        var isRebate: Bool { self == .rebate135EXIF || self == .rebate120EXIF }
        var isSevenSegment: Bool { self == .micro7Seg || self == .classic7Seg }
        var isSquareMesa: Bool { self == .autoboySquare }
        var supportsAlphaText: Bool { !isSevenSegment }

        /// Physical character height in film millimetres on a 36 mm reference gate.
        /// Calibrated against Pentax Data Back Fe (0.75 mm), Autoboy Luna XL / Leica CM
        /// (0.61–0.66 mm), New Autoboy / S II Panorama square planar LED (0.77–0.78 mm),
        /// and Canon Autoboy Tele (1.10–1.12 mm).
        var nominalHeightMm: Double {
            switch self {
            case .micro7Seg: 0.75
            case .classic7Seg: 1.10
            case .dotMatrix5x7: 0.66
            case .autoboySquare: 0.78
            case .rebate135EXIF: 0.68
            case .rebate120EXIF: 1.15
            }
        }

        var defaultTone: LEDTone {
            switch self {
            case .micro7Seg, .classic7Seg, .dotMatrix5x7: .amber592nm
            case .autoboySquare: .yellow586nm
            case .rebate135EXIF, .rebate120EXIF: .orangeRed612nm
            }
        }

        var title: String {
            switch self {
            case .classic7Seg:
                String(localized: "darkroom.date.style.classic", defaultValue: "Classic 7-Seg")
            case .micro7Seg:
                String(localized: "darkroom.date.style.micro", defaultValue: "Micro 7-Seg")
            case .dotMatrix5x7:
                String(localized: "darkroom.date.style.matrix", defaultValue: "5×7 Matrix")
            case .autoboySquare:
                String(localized: "darkroom.date.style.autoboy", defaultValue: "Autoboy")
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
        case kanjiYYMMDD = "kanji_yy_mm_dd"
        case yyyyMMDD = "yyyy_mm_dd"
        case dateAndTime = "date_time"
        case exifSummary = "exif"
        case autoboyCaption = "preset_caption"

        var id: Self { self }
        static let dateFormats: [Self] = [
            .yyMMDD, .mmDDYY, .ddMMYY, .kanjiYYMMDD, .yyyyMMDD, .dateAndTime,
        ]
        var isDateFormat: Bool { Self.dateFormats.contains(self) }
        var requiresAlphaMatrix: Bool {
            self == .kanjiYYMMDD || self == .exifSummary || self == .autoboyCaption
        }

        var title: String {
            switch self {
            case .yyMMDD: "'YY MM DD"
            case .mmDDYY: "MM DD 'YY"
            case .ddMMYY: "DD MM 'YY"
            case .kanjiYYMMDD: "'YY年MM月DD日"
            case .yyyyMMDD: "YYYY.MM.DD"
            case .dateAndTime: "'YY MM DD HH:MM"
            case .exifSummary:
                String(localized: "darkroom.date.content.exif", defaultValue: "EXIF Data")
            case .autoboyCaption:
                String(localized: "darkroom.date.content.caption", defaultValue: "Preset Caption")
            }
        }
    }

    enum ImprintKind: String, CaseIterable, Identifiable, Sendable {
        case date, caption, dateAndCaption, exif

        var id: Self { self }
        var title: String {
            switch self {
            case .date:
                String(localized: "darkroom.date.mode.date", defaultValue: "Date")
            case .caption:
                String(localized: "darkroom.date.mode.caption", defaultValue: "Caption")
            case .dateAndCaption:
                String(localized: "darkroom.date.mode.dual", defaultValue: "Date + Caption")
            case .exif:
                String(localized: "darkroom.date.mode.exif", defaultValue: "EXIF")
            }
        }
    }

    enum DualArrangement: String, CaseIterable, Codable, Identifiable, Sendable {
        case dateLeftCaptionRight = "date_left_caption_right"
        case captionLeftDateRight = "caption_left_date_right"

        var id: Self { self }
        var title: String {
            switch self {
            case .dateLeftCaptionRight:
                String(localized: "darkroom.date.dual.date_left", defaultValue: "Date Left · Caption Right")
            case .captionLeftDateRight:
                String(localized: "darkroom.date.dual.caption_left", defaultValue: "Caption Left · Date Right")
            }
        }
    }

    /// Fixed Canon Autoboy QD multi-language/occasion preset stamps (closed enum).
    enum AutoboyPhrase: String, CaseIterable, Codable, Identifiable, Sendable {
        case iHeartYou = "g2_i_heart_you"
        case iLoveYou = "c1_i_love_you"
        case thankYou = "c2_thank_you"
        case seasonsGreeting = "c7_seasons_greeting"
        case happyBirthday = "c3_happy_birthday"
        case congratulations = "c4_congratulations"
        case merryXmas = "c6_merry_xmas"
        case happyNewYear = "c5_happy_new_year"
        case aHappyNewYear = "j5_a_happy_new_year"
        case hello = "c8_hello"
        case kawaii = "j1_kawaii"
        case haiCheese = "j2_hai_cheese"
        case omedetou = "j3_omedetou"
        case teAmo = "es1_te_amo"
        case muchasGracias = "es2_muchas_gracias"
        case felizNavidad = "es3_feliz_navidad"
        case felizCumpleanos = "es4_feliz_cumpleanos"
        case felicidades = "es5_felicidades"
        case jeTaime = "f1_je_taime"
        case merci = "f2_merci"
        case meilleursVoeux = "f3_meilleurs_voeux"
        case bonAnniversaire = "f4_bon_anniversaire"
        case bravo = "f5_bravo"
        case ichLiebeDich = "d1_ich_liebe_dich"
        case dankeSchoen = "d2_danke_schoen"
        case einFrohesFest = "d3_ein_frohes_fest"
        case allesGute = "d4_alles_gute"
        case vieleGruesse = "d5_viele_gruesse"

        var id: Self { self }

        static let sectionEnglish: [Self] = [
            .iHeartYou, .iLoveYou, .thankYou, .seasonsGreeting,
            .happyBirthday, .congratulations, .merryXmas, .happyNewYear,
            .aHappyNewYear, .hello,
        ]
        static let sectionJapanese: [Self] = [.kawaii, .haiCheese, .omedetou]
        static let sectionSpanish: [Self] = [
            .teAmo, .muchasGracias, .felizNavidad, .felizCumpleanos, .felicidades,
        ]
        static let sectionFrench: [Self] = [
            .jeTaime, .merci, .meilleursVoeux, .bonAnniversaire, .bravo,
        ]
        static let sectionGerman: [Self] = [
            .ichLiebeDich, .dankeSchoen, .einFrohesFest, .allesGute, .vieleGruesse,
        ]

        static func random(excluding current: Self? = nil) -> Self {
            let candidates = allCases.filter { $0 != current }
            return candidates.randomElement() ?? allCases.randomElement() ?? .iLoveYou
        }

        var stampText: String {
            switch self {
            case .iHeartYou: "♡ I ♥ YOU ♡"
            case .iLoveYou: "♥ I LOVE YOU ♥"
            case .thankYou: "THANK YOU!"
            case .seasonsGreeting: "SEASON'S GREETING"
            case .happyBirthday: "HAPPY BIRTHDAY"
            case .congratulations: "CONGRATULATIONS"
            case .merryXmas: "MERRY X'MAS"
            case .happyNewYear: "HAPPY NEW YEAR!"
            case .aHappyNewYear: "A HAPPY NEW YEAR"
            case .hello: "HELLO!"
            case .kawaii: "かわいい !!"
            case .haiCheese: "はい!! チーズ"
            case .omedetou: "♥お・め・で・と・う♥"
            case .jeTaime: "♥ JE T'AIME ♥"
            case .merci: "MERCI!"
            case .meilleursVoeux: "MEILLEURS VOEUX"
            case .bonAnniversaire: "BON ANNIVERSAIRE"
            case .bravo: "BRAVO!"
            case .ichLiebeDich: "ICH LIEBE DICH♥"
            case .dankeSchoen: "DANKE SCHÖN!"
            case .einFrohesFest: "EIN FROHES FEST"
            case .allesGute: "ALLES GUTE!"
            case .vieleGruesse: "VIELE GRÜSSE"
            case .teAmo: "♥ TE AMO ♥"
            case .muchasGracias: "MUCHAS GRACIAS!"
            case .felizNavidad: "FELIZ NAVIDAD"
            case .felizCumpleanos: "FELIZ CUMPLEAÑOS"
            case .felicidades: "FELICIDADES"
            }
        }
    }

    enum LEDTone: String, CaseIterable, Codable, Identifiable, Sendable {
        case yellow586nm = "yellow_586"
        case amber592nm = "amber_592"
        case orangeRed612nm = "orange_red_612"
        case deepRed630nm = "deep_red_630"

        var id: Self { self }
        var title: String {
            switch self {
            case .yellow586nm: String(localized: "darkroom.date.tone.yellow", defaultValue: "586 nm Yellow")
            case .amber592nm: String(localized: "darkroom.date.tone.amber", defaultValue: "592 nm Amber")
            case .orangeRed612nm: String(localized: "darkroom.date.tone.orange", defaultValue: "612 nm Orange")
            case .deepRed630nm: String(localized: "darkroom.date.tone.red", defaultValue: "630 nm Red")
            }
        }
    }

    enum Corner: String, CaseIterable, Codable, Identifiable, Sendable {
        case bottomLeft = "bottom_left"
        case bottomRight = "bottom_right"

        var id: Self { self }
        var title: String {
            switch self {
            case .bottomLeft: String(localized: "darkroom.date.corner.left", defaultValue: "Bottom Left")
            case .bottomRight: String(localized: "darkroom.date.corner.right", defaultValue: "Bottom Right")
            }
        }
    }

    enum VerticalHold: String, CaseIterable, Codable, Identifiable, Sendable {
        case gripTop = "grip_top"
        case gripBottom = "grip_bottom"
        case horizontal = "horizontal"

        var id: Self { self }
        var title: String {
            switch self {
            case .gripTop:
                String(localized: "darkroom.date.hold.grip_top", defaultValue: "Grip Top")
            case .gripBottom:
                String(localized: "darkroom.date.hold.grip_bottom", defaultValue: "Grip Bottom")
            case .horizontal:
                String(localized: "darkroom.date.hold.horizontal", defaultValue: "Horizontal")
            }
        }
    }

    struct ResolvedStamp: Equatable, Sendable {
        let text: String
        let corner: Corner
        let isDateFormat: Bool
        let compactEXIF: Bool
    }

    static let scaleRange: ClosedRange<Double> = 0.60...1.60

    var enabled = false
    var style: Style = .autoboySquare
    var content: ContentMode = .yyMMDD
    var autoboyPhrase: AutoboyPhrase = .iLoveYou
    var randomPhrase = false
    var dualDateAndCaption = false
    var dualArrangement: DualArrangement = .dateLeftCaptionRight
    var ledTone: LEDTone = .yellow586nm
    var intensity = 0.0
    var scale = 1.0
    var verticalHold: VerticalHold = .gripTop
    var cameraFixedVerticalRotation: Bool {
        get { verticalHold != .horizontal }
        set {
            if newValue {
                if verticalHold == .horizontal { verticalHold = .gripTop }
            } else {
                verticalHold = .horizontal
            }
        }
    }
    var corner: Corner = .bottomRight
    var overrideDate: Date? = nil

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, style, content, autoboyPhrase, randomPhrase, dualDateAndCaption,
             dualArrangement, ledTone, intensity, scale, verticalHold, cameraFixedVerticalRotation, corner,
             overrideDate
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(style, forKey: .style)
        try c.encode(content, forKey: .content)
        try c.encode(autoboyPhrase, forKey: .autoboyPhrase)
        if randomPhrase { try c.encode(true, forKey: .randomPhrase) }
        if dualDateAndCaption { try c.encode(true, forKey: .dualDateAndCaption) }
        if dualArrangement != .dateLeftCaptionRight {
            try c.encode(dualArrangement, forKey: .dualArrangement)
        }
        try c.encode(ledTone, forKey: .ledTone)
        try c.encode(intensity, forKey: .intensity)
        try c.encode(scale, forKey: .scale)
        try c.encode(verticalHold, forKey: .verticalHold)
        try c.encode(cameraFixedVerticalRotation, forKey: .cameraFixedVerticalRotation)
        try c.encode(corner, forKey: .corner)
        try c.encodeIfPresent(overrideDate, forKey: .overrideDate)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let decodedStyle = try c.decodeIfPresent(Style.self, forKey: .style) ?? .autoboySquare
        style = decodedStyle
        content = try c.decodeIfPresent(ContentMode.self, forKey: .content) ?? .yyMMDD
        autoboyPhrase = try c.decodeIfPresent(AutoboyPhrase.self, forKey: .autoboyPhrase) ?? .iLoveYou
        randomPhrase = try c.decodeIfPresent(Bool.self, forKey: .randomPhrase) ?? false
        dualDateAndCaption = try c.decodeIfPresent(Bool.self, forKey: .dualDateAndCaption) ?? false
        dualArrangement =
            try c.decodeIfPresent(DualArrangement.self, forKey: .dualArrangement)
            ?? .dateLeftCaptionRight
        if let rawTone = try c.decodeIfPresent(String.self, forKey: .ledTone) {
            ledTone = rawTone == "warm_2400k"
                ? .yellow586nm
                : (LEDTone(rawValue: rawTone) ?? decodedStyle.defaultTone)
        } else {
            ledTone = decodedStyle.defaultTone
        }
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.0
        let decodedScale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        scale = min(max(decodedScale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        if let decodedHold = try c.decodeIfPresent(VerticalHold.self, forKey: .verticalHold) {
            verticalHold = decodedHold
        } else {
            let legacyRotated = try c.decodeIfPresent(Bool.self, forKey: .cameraFixedVerticalRotation) ?? true
            verticalHold = legacyRotated ? .gripTop : .horizontal
        }
        corner = try c.decodeIfPresent(Corner.self, forKey: .corner) ?? .bottomRight
        overrideDate = try c.decodeIfPresent(Date.self, forKey: .overrideDate)
    }

    var resolvedScale: Double {
        min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    var resolvedStyle: Style {
        if (content.requiresAlphaMatrix || dualDateAndCaption) && !style.supportsAlphaText {
            return (content == .autoboyCaption || content == .kanjiYYMMDD || dualDateAndCaption)
                ? .autoboySquare : .dotMatrix5x7
        }
        return style
    }

    var isEffectiveDual: Bool {
        enabled && dualDateAndCaption && !resolvedStyle.isRebate
    }

    var imprintKind: ImprintKind {
        if !resolvedStyle.isRebate && dualDateAndCaption {
            return .dateAndCaption
        }
        switch content {
        case .autoboyCaption: return .caption
        case .exifSummary: return .exif
        default: return .date
        }
    }

    var isActiveInFrame: Bool {
        enabled && !resolvedStyle.isRebate
    }

    var isActiveRebate: Bool {
        enabled && resolvedStyle.isRebate
    }

    var usesCaption: Bool {
        !resolvedStyle.isRebate && (content == .autoboyCaption || dualDateAndCaption)
    }

    mutating func rerollPhrase() {
        autoboyPhrase = AutoboyPhrase.random(excluding: autoboyPhrase)
    }

    /// Date Back configuration that travels across photos inside LookClip or Formulae
    /// never carries a photo-specific date override.
    var portableCopy: Self {
        var copy = self
        copy.overrideDate = nil
        return copy
    }

    mutating func selectStyle(_ next: Style) {
        let previousDefault = resolvedStyle.defaultTone
        style = next
        enabled = true
        if next.isSevenSegment {
            dualDateAndCaption = false
            if content.requiresAlphaMatrix {
                content = .yyMMDD
            }
        } else if next.isRebate {
            dualDateAndCaption = false
            if content == .autoboyCaption {
                content = .exifSummary
            }
        }
        if ledTone == previousDefault
            || (next == .autoboySquare && ledTone == .amber592nm)
            || (next.isSevenSegment && ledTone == .yellow586nm)
        {
            ledTone = next.defaultTone
        }
    }

    mutating func selectImprintKind(_ kind: ImprintKind) {
        enabled = true
        switch kind {
        case .date:
            dualDateAndCaption = false
            if !content.isDateFormat {
                content = .yyMMDD
            }
        case .caption:
            dualDateAndCaption = false
            content = .autoboyCaption
            if !style.supportsAlphaText || style.isRebate {
                if ledTone == style.defaultTone { ledTone = .yellow586nm }
                style = .autoboySquare
            } else if style == .dotMatrix5x7 && ledTone == .amber592nm {
                ledTone = .yellow586nm
            }
        case .dateAndCaption:
            let wasAlreadyDual = imprintKind == .dateAndCaption
            let hadCustomFixedPhrase = usesCaption && !randomPhrase && autoboyPhrase != .iLoveYou
            dualDateAndCaption = true
            if !wasAlreadyDual && !hadCustomFixedPhrase && !randomPhrase {
                randomPhrase = true
                rerollPhrase()
            }
            if !content.isDateFormat {
                content = .kanjiYYMMDD
            }
            if !style.supportsAlphaText || style.isRebate {
                if ledTone == style.defaultTone { ledTone = .yellow586nm }
                style = .autoboySquare
            } else if style == .dotMatrix5x7 && ledTone == .amber592nm {
                ledTone = .yellow586nm
            }
        case .exif:
            dualDateAndCaption = false
            content = .exifSummary
            if !style.supportsAlphaText {
                style = .dotMatrix5x7
            }
        }
    }

    mutating func selectDateContent(_ mode: ContentMode) {
        enabled = true
        content = mode
        if mode == .kanjiYYMMDD && !style.supportsAlphaText {
            if ledTone == style.defaultTone { ledTone = .yellow586nm }
            style = .autoboySquare
        }
    }

    func resolvedStylesAvailable(for edge: FilmEdgeLayout?) -> [Style] {
        var styles: [Style] = [.autoboySquare, .dotMatrix5x7, .micro7Seg, .classic7Seg]
        if let edge {
            styles.append(edge.format == .roll120 ? .rebate120EXIF : .rebate135EXIF)
        }
        return styles
    }

    func formattedDateString(
        mode: ContentMode, captureDate: Date?, timeZone: TimeZone = .current
    ) -> String {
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
        switch mode {
        case .yyMMDD:
            return String(format: "'%02d %2d %2d", year2, month, day)
        case .mmDDYY:
            return String(format: "%2d %2d '%02d", month, day, year2)
        case .ddMMYY:
            return String(format: "%2d %2d '%02d", day, month, year2)
        case .kanjiYYMMDD:
            return String(format: "'%02d年%2d月%2d日", year2, month, day)
        case .yyyyMMDD:
            return String(format: "%04d.%02d.%02d", year4, month, day)
        case .dateAndTime:
            return String(format: "'%02d %2d %2d %02d:%02d", year2, month, day, hour, minute)
        case .exifSummary, .autoboyCaption:
            return ""
        }
    }

    func formattedText(
        captureDate: Date?, metadata: PhotoMetadata?, timeZone: TimeZone = .current
    ) -> String {
        switch content {
        case .autoboyCaption:
            return autoboyPhrase.stampText
        case .exifSummary:
            return Self.formatEXIFSummary(metadata)
        case .yyMMDD, .mmDDYY, .ddMMYY, .kanjiYYMMDD, .yyyyMMDD, .dateAndTime:
            return formattedDateString(mode: content, captureDate: captureDate, timeZone: timeZone)
        }
    }

    func resolvedStamps(
        captureDate: Date?, metadata: PhotoMetadata?, timeZone: TimeZone = .current
    ) -> [ResolvedStamp] {
        if dualDateAndCaption && !resolvedStyle.isRebate {
            let dateMode = content.isDateFormat ? content : .kanjiYYMMDD
            let dateStr = formattedDateString(
                mode: dateMode, captureDate: captureDate, timeZone: timeZone)
            let capStr = autoboyPhrase.stampText
            switch dualArrangement {
            case .dateLeftCaptionRight:
                return [
                    ResolvedStamp(text: dateStr, corner: .bottomLeft, isDateFormat: true, compactEXIF: false),
                    ResolvedStamp(text: capStr, corner: .bottomRight, isDateFormat: false, compactEXIF: false),
                ]
            case .captionLeftDateRight:
                return [
                    ResolvedStamp(text: capStr, corner: .bottomLeft, isDateFormat: false, compactEXIF: false),
                    ResolvedStamp(text: dateStr, corner: .bottomRight, isDateFormat: true, compactEXIF: false),
                ]
            }
        }
        return [
            ResolvedStamp(
                text: formattedText(captureDate: captureDate, metadata: metadata, timeZone: timeZone),
                corner: corner,
                isDateFormat: content.isDateFormat,
                compactEXIF: content == .exifSummary || resolvedStyle.isRebate
            )
        ]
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
