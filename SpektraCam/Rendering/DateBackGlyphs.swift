import Foundation

/// Hardware Canon Autoboy / 5×7 Line-Scan LED Character ROM (`1..7 × 7`),
/// aligned with `rxnGlyph 1.0.0` (`https://github.com/runzeni/rxnGlyph`, MIT License).
///
/// Uses a **shared base ROM + sparse per-generation overrides** (`ROMVariant`),
/// preserving bit-for-bit parity across shared glyphs while separating verified
/// firmware revisions between Canon's two matrix LED generations:
/// - **Gen 2 Mesa** (`.gen2Mesa`, `colAspect = 1.06`): `1 : 1` square planar
///   GaAsP/GaP LED die (`halfX = halfY = 0.395p`, `cornerR = 0.025p`) with a
///   central circular wire-bond contact pad (*New Autoboy / Caption Zoom*,
///   *Autoboy Jet*, *Autoboy S*, *Autoboy S II*, *Autoboy S II Panorama XL*).
/// - **Gen 3 Dot** (`.gen3Dot`, `colAspect = 1.10`): Compact circular emitter
///   (*Autoboy Luna*, *Autoboy Luna 35*, *Autoboy Luna XL*, generic `5×7 Matrix`).
nonisolated enum DateBackGlyphs {
    /// Hardware character ROM revision paired with the physical LED emitter generation.
    enum ROMVariant: String, CaseIterable, Equatable, Sendable {
        /// Gen 2 hollow-square planar LED mesa (*New Autoboy / Jet / S / S II*).
        case gen2Mesa = "gen2_mesa"
        /// Gen 3 compact solid circular LED dot (*Autoboy Luna / Luna 35 / Luna XL*).
        case gen3Dot = "gen3_dot"
    }

    /// Characters with verified Gen 2 vs. Gen 3 bitmap or slot-width divergences.
    static let overriddenCharacters: Set<Character> = ["A", "Y", "!", "ﾞ"]

    struct GlyphDef: Equatable, Sendable {
        let width: Int
        let rows: [UInt8]

        init(_ width: Int, _ rows: [UInt8]) {
            self.width = width
            self.rows = rows
        }

        /// Returns `true` if the emitter at `(col, row)` (`0..<width`, `0..<7` top-to-bottom) is active.
        func isOn(col: Int, row: Int) -> Bool {
            guard col >= 0, col < width, row >= 0, row < rows.count else { return false }
            return (rows[row] & UInt8(1 << (width - 1 - col))) != 0
        }
    }

    static func expandTokens(
        _ text: String,
        isDateFormat: Bool,
        variant: ROMVariant = .gen2Mesa
    ) -> [Character] {
        let chars = Array(text)
        var out: [Character] = []
        out.reserveCapacity(chars.count + 4)
        var i = 0
        while i < chars.count {
            // " !!" (e.g. J-1 "かわいい !!"): Gen 2 stamps twin-bar "‼" (5-col slot);
            // Gen 3 Luna stamps a single bold 2-col "!" (4-col slot with 2-col lead-in).
            if i + 2 < chars.count && chars[i] == " " && chars[i + 1] == "!" && chars[i + 2] == "!" {
                out.append(variant == .gen3Dot ? "!" : "‼")
                i += 3
                continue
            }
            if i + 1 < chars.count && chars[i] == "!" && chars[i + 1] == "!" {
                out.append("‼")
                i += 2
                continue
            }
            // In formatted dates (e.g. "%2d %2d '%02d"), the 5-col "'" slot already carries the left separator.
            if isDateFormat && i + 1 < chars.count && chars[i] == " " && chars[i + 1] == "'" {
                out.append("'")
                i += 2
                continue
            }
            switch chars[i] {
            case "ズ":
                out.append("ス")
                out.append("ﾞ")
            case "で":
                out.append("て")
                out.append("ﾞ")
            default:
                out.append(chars[i])
            }
            i += 1
        }
        return out
    }

    /// Sparse hardware ROM overrides for glyphs verified to differ between Gen 2 Mesa
    /// and Gen 3 Dot cameras (`A`, `Y`, `!`, `ﾞ`). Unverified characters
    /// inherit the shared base ROM cleanly.
    private static func variantOverride(
        for char: Character,
        variant: ROMVariant,
        compactEXIF: Bool
    ) -> GlyphDef? {
        switch char {
        case "!":
            guard !compactEXIF else { return nil }
            switch variant {
            case .gen2Mesa:
                // Thin 1-col bar (Autoboy Jet `HAPPY NEW YEAR!`).
                return GlyphDef(3, [0x02, 0x02, 0x02, 0x02, 0x02, 0x00, 0x02])
            case .gen3Dot:
                // Bold 2-col bar with 2-col left lead-in = 3 blank cols after previous letter
                // (Autoboy Luna `THANK YOU !`, `MERCI !`, `DANKE SCHÖN !`, `かわいい !`).
                return GlyphDef(4, [0x03, 0x03, 0x03, 0x03, 0x03, 0x00, 0x03])
            }
        case "ﾞ", "゛":
            switch variant {
            case .gen2Mesa:
                // Twin vertical 2-dot bars (Autoboy S II / S II Panorama XL `はい!! チーズ`).
                // █ · █
                // █ · █
                return GlyphDef(3, [0x05, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00])
            case .gen3Dot:
                // Diagonal-pair 4-dot diamond (Autoboy Luna `♥お・め・で・と・う♥`).
                // · █ ·
                // █ · █
                // · █ ·
                return GlyphDef(3, [0x02, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00])
            }
        default:
            break
        }

        switch char.uppercased().first ?? char {
        case "A":
            switch variant {
            case .gen2Mesa:
                // Crossbar on row 4 (Autoboy Jet `HAPPY NEW YEAR!`).
                return GlyphDef(5, [0x0E, 0x11, 0x11, 0x11, 0x1F, 0x11, 0x11])
            case .gen3Dot:
                // Crossbar 1 row higher on row 3 (Autoboy Luna / Luna XL).
                return GlyphDef(5, [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11])
            }
        case "Y":
            switch variant {
            case .gen2Mesa:
                // 3-row upper arms, 3-dot stem (Autoboy Jet / S II).
                return GlyphDef(5, [0x11, 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04])
            case .gen3Dot:
                // 2-row upper arms, 4-dot stem (Autoboy Luna / Luna XL).
                return GlyphDef(5, [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04])
            }
        default:
            return nil
        }
    }

    static func glyph(
        for char: Character,
        variant: ROMVariant = .gen2Mesa,
        previous: Character? = nil,
        next: Character? = nil,
        compactEXIF: Bool = false
    ) -> GlyphDef {
        if char == " " {
            if compactEXIF {
                return GlyphDef(3, [0, 0, 0, 0, 0, 0, 0])
            }
            let nearHeart = previous == "♡" || previous == "♥" || previous == "❤"
                || next == "♡" || next == "♥" || next == "❤"
            return GlyphDef(nearHeart ? 1 : 5, [0, 0, 0, 0, 0, 0, 0])
        }

        if let overridden = variantOverride(for: char, variant: variant, compactEXIF: compactEXIF) {
            return overridden
        }

        switch char {
        // Hearts (7×7)
        case "♡":
            // · █ █ · █ █ ·
            // █ · · █ · · █
            // █ · · · · · █
            // █ · · · · · █
            // · █ · · · █ ·
            // · · █ · █ · ·
            // · · · █ · · ·
            return GlyphDef(7, [0x36, 0x49, 0x41, 0x41, 0x22, 0x14, 0x08])
        case "♥", "❤":
            // · █ █ · █ █ ·
            // █ █ █ █ █ █ █
            // █ █ █ █ █ █ █
            // █ █ █ █ █ █ █
            // · █ █ █ █ █ ·
            // · · █ █ █ · ·
            // · · · █ · · ·
            return GlyphDef(7, [0x36, 0x7F, 0x7F, 0x7F, 0x3E, 0x1C, 0x08])

        // Kanji Date (5×7 hardware cells)
        case "年":
            // · █ · · ·  (asymmetric stem at col 3; 1 dot right on col 4)
            // · █ █ █ █
            // █ · · █ ·
            // · █ █ █ █
            // · █ · █ ·
            // █ █ █ █ █
            // · · · █ ·
            return GlyphDef(5, [0x08, 0x0F, 0x12, 0x0F, 0x0A, 0x1F, 0x02])
        case "月":
            // · █ █ █ █  (4-dot body cols 1..4; straight right leg, no hook)
            // · █ · · █
            // · █ █ █ █
            // · █ · · █
            // · █ █ █ █
            // · █ · · █
            // █ · · · █
            return GlyphDef(5, [0x0F, 0x09, 0x0F, 0x09, 0x0F, 0x09, 0x11])
        case "日":
            // · █ █ █ █  (4-dot box cols 1..4)
            // · █ · · █
            // · █ · · █
            // · █ █ █ █
            // · █ · · █
            // · █ · · █
            // · █ █ █ █
            return GlyphDef(5, [0x0F, 0x09, 0x09, 0x0F, 0x09, 0x09, 0x0F])

        // Japanese Captions (J-1, J-2, J-3)
        case "か":
            // · █ · █ · ·
            // · █ · · █ ·
            // █ █ █ █ · █
            // · █ · · █ ·
            // · █ · · █ ·
            // █ · · · █ ·
            // · · · █ · ·
            return GlyphDef(6, [0x14, 0x12, 0x3D, 0x12, 0x12, 0x22, 0x04])
        case "わ":
            // · █ · · · ·
            // █ █ · █ █ ·
            // · █ █ · · █
            // · █ · · · █
            // █ █ · · · █
            // · █ · · · █
            // · █ · · █ ·
            return GlyphDef(6, [0x10, 0x36, 0x19, 0x11, 0x31, 0x11, 0x12])
        case "い":
            // █ · · · ·
            // █ · · · ·
            // █ · · █ ·
            // █ · · · █
            // █ · · · █
            // █ · · · █
            // · █ · · ·
            return GlyphDef(5, [0x10, 0x10, 0x12, 0x11, 0x11, 0x11, 0x08])
        case "は":
            // █ · · · █ ·  (full 7-dot left vertical stroke on col 0)
            // █ · █ █ █ █
            // █ · · · █ ·
            // █ · · · █ ·
            // █ · · █ █ ·
            // █ · █ · █ █
            // █ · · █ █ ·
            return GlyphDef(6, [0x22, 0x2F, 0x22, 0x22, 0x26, 0x2B, 0x26])
        case "チ":
            // · · · · █ ·
            // · █ █ █ · ·
            // · · · █ · ·
            // █ █ █ █ █ █
            // · · · █ · ·
            // · · · █ · ·
            // · █ █ · · ·
            return GlyphDef(6, [0x02, 0x1C, 0x04, 0x3F, 0x04, 0x04, 0x18])
        case "ー":
            // · · · · ·
            // · · · · ·
            // · · · · ·
            // · █ █ █ █
            // · · · · ·
            // · · · · ·
            // · · · · ·
            return GlyphDef(5, [0x00, 0x00, 0x00, 0x0F, 0x00, 0x00, 0x00])
        case "ス":
            // · · · · ·
            // █ █ █ █ ·
            // · · · █ ·
            // · · · █ ·
            // · · █ · ·
            // · █ · █ ·
            // █ · · · █
            return GlyphDef(5, [0x00, 0x1E, 0x02, 0x02, 0x04, 0x0A, 0x11])
        case "ﾞ", "゛":
            // █ · █
            // █ · █
            // · · ·
            // · · ·
            // · · ·
            // · · ·
            // · · ·
            return GlyphDef(3, [0x05, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00])
        case "お":
            // · · █ · █ ·
            // · █ █ █ · █
            // · · █ · · ·
            // · █ █ █ █ ·
            // █ · █ · · █
            // █ · █ · · █
            // · █ · · █ ·
            return GlyphDef(6, [0x0A, 0x1D, 0x08, 0x1E, 0x29, 0x29, 0x12])
        case "め":
            // █ · · █ · ·
            // █ · █ █ █ ·
            // · █ · █ · █
            // █ · █ █ · █
            // █ · █ · · █
            // █ · █ · · █
            // · █ · · █ ·
            return GlyphDef(6, [0x24, 0x2E, 0x15, 0x2D, 0x29, 0x29, 0x12])
        case "て":
            // █ █ █ █ █
            // · · █ · ·
            // · █ · · ·
            // · █ · · ·
            // · █ · · ·
            // · █ · · ·
            // · · █ █ ·
            return GlyphDef(5, [0x1F, 0x04, 0x08, 0x08, 0x08, 0x08, 0x06])
        case "と":
            // · █ · · · ·
            // · █ · · · █
            // · █ · █ █ ·
            // · █ █ · · ·
            // █ · · · · ·
            // █ · · · · ·
            // · █ █ █ █ █
            return GlyphDef(6, [0x10, 0x11, 0x16, 0x18, 0x20, 0x20, 0x1F])
        case "う":
            // · █ █ █ █ ·
            // · · · · · ·
            // · █ █ █ █ ·
            // █ · · · · █
            // · · · · · █
            // · · · · █ ·
            // · · █ █ · ·
            return GlyphDef(6, [0x1E, 0x00, 0x1E, 0x21, 0x01, 0x02, 0x0C])
        case "・", "·":
            // · · · ·  (4×7 centered cell)
            // · · · ·
            // · · · ·
            // · █ █ ·
            // · █ █ ·
            // · · · ·
            // · · · ·
            return GlyphDef(4, [0x00, 0x00, 0x00, 0x06, 0x06, 0x00, 0x00])

        // Punctuation & Camera/EXIF Symbols (5-col hardware slot for ' and !! in captions/dates; compact 2-col ' in EXIF)
        case "'", "’":
            return compactEXIF
                ? GlyphDef(2, [0x03, 0x03, 0x01, 0x02, 0x00, 0x00, 0x00])
                : GlyphDef(5, [0x03, 0x03, 0x01, 0x02, 0x00, 0x00, 0x00])
        case "\"", "“", "”":
            return GlyphDef(5, [0x0A, 0x0A, 0x0A, 0x00, 0x00, 0x00, 0x00])
        case "!":
            return GlyphDef(3, [0x02, 0x02, 0x02, 0x02, 0x02, 0x00, 0x02])
        case "‼":
            return GlyphDef(5, [0x03, 0x03, 0x03, 0x03, 0x03, 0x00, 0x03])
        case "¡":
            return GlyphDef(3, [0x02, 0x00, 0x02, 0x02, 0x02, 0x02, 0x02])
        case "?":
            return GlyphDef(5, [0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04])
        case ".":
            return GlyphDef(2, [0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0x03])
        case ",":
            return GlyphDef(2, [0x00, 0x00, 0x00, 0x00, 0x03, 0x01, 0x02])
        case ":":
            return GlyphDef(2, [0x00, 0x03, 0x03, 0x00, 0x03, 0x03, 0x00])
        case "-":
            return GlyphDef(4, [0x00, 0x00, 0x00, 0x0F, 0x00, 0x00, 0x00])
        case "_":
            return GlyphDef(5, [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F])
        case "=":
            return GlyphDef(4, [0x00, 0x00, 0x0F, 0x00, 0x0F, 0x00, 0x00])
        case "(":
            return GlyphDef(3, [0x01, 0x02, 0x04, 0x04, 0x04, 0x02, 0x01])
        case ")":
            return GlyphDef(3, [0x04, 0x02, 0x01, 0x01, 0x01, 0x02, 0x04])
        case "/":
            return GlyphDef(5, [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10])
        case "+":
            return GlyphDef(5, [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00])
        case "±":
            return GlyphDef(5, [0x04, 0x04, 0x1F, 0x04, 0x04, 0x00, 0x1F])
        case "°":
            return GlyphDef(3, [0x02, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00])
        case "&":
            return GlyphDef(5, [0x0C, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0D])
        case "%":
            return GlyphDef(5, [0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03])
        case "*":
            return GlyphDef(5, [0x00, 0x04, 0x15, 0x0E, 0x15, 0x04, 0x00])
        default:
            break
        }

        switch char.uppercased().first ?? char {
        // Digits (5×7)
        case "0": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E])
        case "1": return GlyphDef(5, [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E])
        case "2": return GlyphDef(5, [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F])
        case "3": return GlyphDef(5, [0x0E, 0x11, 0x01, 0x0E, 0x01, 0x11, 0x0E])
        case "4": return GlyphDef(5, [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02])
        case "5": return GlyphDef(5, [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E])
        case "6": return GlyphDef(5, [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E])
        case "7": return GlyphDef(5, [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08])
        case "8": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E])
        case "9": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C])
        // Uppercase Latin (5×7)
        case "A": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x11, 0x1F, 0x11, 0x11])
        case "B": return GlyphDef(5, [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E])
        case "C": return GlyphDef(5, [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E])
        case "D": return GlyphDef(5, [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C])
        case "E": return GlyphDef(5, [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F])
        case "F": return GlyphDef(5, [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10])
        case "G": return GlyphDef(5, [0x0E, 0x11, 0x10, 0x17, 0x11, 0x13, 0x0D])
        case "H": return GlyphDef(5, [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11])
        case "I": return GlyphDef(5, [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E])
        case "J": return GlyphDef(5, [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C])
        case "K": return GlyphDef(5, [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11])
        case "L": return GlyphDef(5, [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F])
        case "M": return GlyphDef(5, [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11])
        case "N": return GlyphDef(5, [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11])
        case "O": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E])
        case "P": return GlyphDef(5, [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10])
        case "Q": return GlyphDef(5, [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D])
        case "R": return GlyphDef(5, [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11])
        case "S": return GlyphDef(5, [0x0E, 0x11, 0x10, 0x0E, 0x01, 0x11, 0x0E])
        case "T": return GlyphDef(5, [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04])
        case "U": return GlyphDef(5, [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E])
        case "V": return GlyphDef(5, [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04])
        case "W": return GlyphDef(5, [0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0A])
        case "X": return GlyphDef(5, [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11])
        case "Y": return GlyphDef(5, [0x11, 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04])
        case "Z": return GlyphDef(5, [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F])
        // Multi-language Caption Extensions (German, Spanish, French)
        case "Ä": return GlyphDef(5, [0x0A, 0x00, 0x0E, 0x11, 0x1F, 0x11, 0x11])
        case "Ö": return GlyphDef(5, [0x0A, 0x00, 0x0E, 0x11, 0x11, 0x11, 0x0E])
        case "Ü": return GlyphDef(5, [0x0A, 0x00, 0x11, 0x11, 0x11, 0x11, 0x0E])
        case "Ñ": return GlyphDef(5, [0x0D, 0x12, 0x00, 0x19, 0x15, 0x13, 0x11])
        case "Œ": return GlyphDef(7, [0x3F, 0x48, 0x48, 0x4E, 0x48, 0x48, 0x3F])
        default: return GlyphDef(5, [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        }
    }

    static func specimenCatalog(
        variant: ROMVariant = .gen2Mesa
    ) -> [(section: String, label: String, width: Int, rows: [UInt8])] {
        let entries: [(String, [(String, Character)])] = [
            ("Kanji Date", [("年", "年"), ("月", "月"), ("日", "日")]),
            ("Japanese Kana", [
                ("か", "か"), ("わ", "わ"), ("い", "い"), ("は", "は"),
                ("チ", "チ"), ("ー", "ー"), ("ス", "ス"), ("ﾞ", "ﾞ"),
                ("お", "お"), ("め", "め"), ("て", "て"), ("と", "と"),
                ("う", "う"), ("・", "・"),
            ]),
            ("Hearts & Symbols", [
                ("♡", "♡"), ("♥", "♥"), ("'", "'"), ("\"", "\""),
                ("!", "!"), ("!!", "‼"), ("¡", "¡"), ("?", "?"),
                (".", "."), (",", ","), (":", ":"), ("-", "-"),
                ("_", "_"), ("=", "="), ("(", "("), (")", ")"),
                ("/", "/"), ("+", "+"), ("±", "±"), ("°", "°"),
                ("&", "&"), ("%", "%"), ("*", "*"),
            ]),
            ("Digits", [
                ("0", "0"), ("1", "1"), ("2", "2"), ("3", "3"), ("4", "4"),
                ("5", "5"), ("6", "6"), ("7", "7"), ("8", "8"), ("9", "9"),
            ]),
            ("Uppercase Latin", (Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ") + ["Ä", "Ö", "Ü", "Ñ", "Œ"]).map { (String($0), $0) }),
        ]
        var catalog: [(section: String, label: String, width: Int, rows: [UInt8])] = []
        for (section, items) in entries {
            for (label, ch) in items {
                let def = glyph(for: ch, variant: variant)
                catalog.append((section, label, def.width, def.rows))
            }
        }
        return catalog
    }

    static let specimenCatalog: [(section: String, label: String, width: Int, rows: [UInt8])] =
        specimenCatalog(variant: .gen2Mesa)
}
