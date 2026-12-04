import Foundation

/// A formula carried whole in a link, and so in a QR code. Nothing is uploaded and no server
/// holds it: the formula is the part after `#`, which a browser never sends anywhere.
///
/// `https://runzeni.github.io/spektracam/f#2.<formula>` shows the formula to someone without
/// the app; `spektracam://f#2.<formula>` opens it here.
///
/// Packing `"2"` encodes the formula JSON into a compact tagged binary delta (TLV + append-only
/// integer registries + bit-exact decimal/float coding), wraps it with a 1-byte compression flag
/// (`0x00` raw vs `0x01` raw DEFLATE), and writes it in pure uppercase Base36 (`0-9A-Z`) so QR
/// encoders automatically use ISO 18004 Alphanumeric Mode (5.5 bits/char). Legacy packing `"1"`
/// (compact JSON, raw DEFLATE, URL-safe Base64) remains readable forever. Unknown future fields,
/// enum values, and parts survive untouched; LUT files never travel this way.
nonisolated enum FormulaLink {
    static let page = "https://runzeni.github.io/spektracam/f"
    static let scheme = "spektracam"
    /// Current wire packing version written by this build.
    private static let packing = "2."
    /// Legacy wire packing version written by v1.0 / v1.1 builds, retained for reading.
    private static let v1Packing = "1."
    /// A pasted link may be longer than a QR code allows, but not without bound.
    static let limit = 12 * 1024

    private static let defaultUpstreamRevision = "3bb2c2d2801ff68b92019cf1dbcbb133d60832bc"
    private static let timestampEpoch: Int64 = 1_767_225_600  // 2026-01-01T00:00:00Z
    private static let wireSubVersion: UInt8 = 1

    enum Failure: LocalizedError {
        case notFormula, noCode, tooLarge
        var errorDescription: String? {
            switch self {
            case .notFormula:
                String(localized: "formula.link.not_formula", defaultValue: "This is not a formula link.")
            case .noCode:
                String(
                    localized: "formula.link.no_code",
                    defaultValue: "No formula code was found in this image.")
            case .tooLarge:
                String(
                    localized: "formula.link.too_large",
                    defaultValue: "This formula is too large for a link or code. Share its file instead.")
            }
        }
    }

    /// Recipe fields that belong to one photograph when Frame is not carried.
    static let framing = ["crop", "geometry"]

    /// Removes per-photograph geometry (always) and empty crop (unless the formula carries `frame`).
    static func stripNonPortableFraming(_ object: inout [String: Any]) {
        guard var recipe = object["recipe"] as? [String: Any] else { return }
        recipe["geometry"] = nil
        if (object["parts"] as? [String: Any])?["frame"] == nil {
            recipe["crop"] = nil
        }
        object["recipe"] = recipe
    }

    // MARK: Append-Only Wire Registries (never reorder or remove entries; append only)

    static let wireFilms: [String] = [
        "fujifilm_c200",
        "fujifilm_pro_400h",
        "fujifilm_provia_100f",
        "fujifilm_velvia_100",
        "fujifilm_xtra_400",
        "kodak_ektachrome_100",
        "kodak_ektar_100",
        "kodak_gold_200",
        "kodak_kodachrome_64",
        "kodak_portra_160",
        "kodak_portra_400",
        "kodak_portra_800",
        "kodak_portra_800_push1",
        "kodak_portra_800_push2",
        "kodak_ultramax_400",
        "kodak_verita_200d",
        "kodak_vision3_200t",
        "kodak_vision3_250d",
        "kodak_vision3_500t",
        "kodak_vision3_50d",
    ]
    static let wirePrints: [String] = [
        "fujifilm_crystal_archive_typeii",
        "kodak_2383",
        "kodak_2393",
        "kodak_ektacolor_edge",
        "kodak_endura_premier",
        "kodak_portra_endura",
        "kodak_supra_endura",
        "kodak_ultra_endura",
    ]
    static let wireParameters: [String] = [
        "film_render.density_curve_gamma",
        "film_render.grain.active",
        "film_render.grain.sublayers_active",
        "film_render.grain.particle_area_um2",
        "film_render.grain.particle_scale[0]",
        "film_render.grain.particle_scale[1]",
        "film_render.grain.particle_scale[2]",
        "film_render.grain.particle_scale_layers[0]",
        "film_render.grain.particle_scale_layers[1]",
        "film_render.grain.particle_scale_layers[2]",
        "film_render.grain.density_min[0]",
        "film_render.grain.density_min[1]",
        "film_render.grain.density_min[2]",
        "film_render.grain.uniformity[0]",
        "film_render.grain.uniformity[1]",
        "film_render.grain.uniformity[2]",
        "film_render.grain.blur",
        "film_render.grain.blur_dye_clouds_um",
        "film_render.grain.micro_structure[0]",
        "film_render.grain.micro_structure[1]",
        "film_render.grain.n_sub_layers",
        "film_render.halation.active",
        "film_render.halation.scatter_amount",
        "film_render.halation.scatter_spatial_scale",
        "film_render.halation.halation_amount",
        "film_render.halation.halation_spatial_scale",
        "film_render.halation.scatter_core_um[0]",
        "film_render.halation.scatter_core_um[1]",
        "film_render.halation.scatter_core_um[2]",
        "film_render.halation.scatter_tail_um[0]",
        "film_render.halation.scatter_tail_um[1]",
        "film_render.halation.scatter_tail_um[2]",
        "film_render.halation.scatter_tail_weight[0]",
        "film_render.halation.scatter_tail_weight[1]",
        "film_render.halation.scatter_tail_weight[2]",
        "film_render.halation.boost_ev",
        "film_render.halation.boost_range",
        "film_render.halation.protect_ev",
        "film_render.halation.halation_strength[0]",
        "film_render.halation.halation_strength[1]",
        "film_render.halation.halation_strength[2]",
        "film_render.halation.halation_first_sigma_um[0]",
        "film_render.halation.halation_first_sigma_um[1]",
        "film_render.halation.halation_first_sigma_um[2]",
        "film_render.halation.halation_n_bounces",
        "film_render.halation.halation_bounce_decay",
        "film_render.halation.halation_renormalize",
        "film_render.dir_couplers.active",
        "film_render.dir_couplers.amount",
        "film_render.dir_couplers.inhibition_samelayer",
        "film_render.dir_couplers.inhibition_interlayer",
        "film_render.dir_couplers.gamma_samelayer_rgb[0]",
        "film_render.dir_couplers.gamma_samelayer_rgb[1]",
        "film_render.dir_couplers.gamma_samelayer_rgb[2]",
        "film_render.dir_couplers.gamma_interlayer_r_to_gb[0]",
        "film_render.dir_couplers.gamma_interlayer_r_to_gb[1]",
        "film_render.dir_couplers.gamma_interlayer_g_to_rb[0]",
        "film_render.dir_couplers.gamma_interlayer_g_to_rb[1]",
        "film_render.dir_couplers.gamma_interlayer_b_to_rg[0]",
        "film_render.dir_couplers.gamma_interlayer_b_to_rg[1]",
        "film_render.dir_couplers.diffusion_size_um",
        "film_render.dir_couplers.diffusion_tail_um",
        "film_render.dir_couplers.diffusion_tail_weight",
        "film_render.glare.active",
        "film_render.glare.percent",
        "film_render.glare.roughness",
        "film_render.glare.blur",
        "print_render.glare.active",
        "print_render.glare.percent",
        "print_render.glare.roughness",
        "print_render.glare.blur",
        "print_render.density_curves_morph.active",
        "print_render.density_curves_morph.gamma_factor",
        "print_render.density_curves_morph.gamma_factor_fast",
        "print_render.density_curves_morph.gamma_factor_slow",
        "print_render.density_curves_morph.gamma_factor_red",
        "print_render.density_curves_morph.gamma_factor_green",
        "print_render.density_curves_morph.gamma_factor_blue",
        "print_render.density_curves_morph.developer_exhaustion",
        "camera.exposure_compensation_ev",
        "camera.auto_exposure",
        "camera.auto_exposure_method",
        "camera.lens_blur_um",
        "camera.film_format_mm",
        "camera.filter_uv[0]",
        "camera.filter_uv[1]",
        "camera.filter_uv[2]",
        "camera.filter_ir[0]",
        "camera.filter_ir[1]",
        "camera.filter_ir[2]",
        "camera.diffusion_filter.active",
        "camera.diffusion_filter.filter_family",
        "camera.diffusion_filter.strength",
        "camera.diffusion_filter.spatial_scale",
        "camera.diffusion_filter.halo_warmth",
        "camera.diffusion_filter.core_intensity",
        "camera.diffusion_filter.core_size",
        "camera.diffusion_filter.halo_intensity",
        "camera.diffusion_filter.halo_size",
        "camera.diffusion_filter.bloom_intensity",
        "camera.diffusion_filter.bloom_size",
        "enlarger.illuminant",
        "enlarger.print_exposure",
        "enlarger.print_exposure_compensation",
        "enlarger.normalize_print_exposure",
        "enlarger.y_filter_shift",
        "enlarger.m_filter_shift",
        "enlarger.y_filter_neutral",
        "enlarger.m_filter_neutral",
        "enlarger.c_filter_neutral",
        "enlarger.lens_blur",
        "enlarger.diffusion_filter.active",
        "enlarger.diffusion_filter.filter_family",
        "enlarger.diffusion_filter.strength",
        "enlarger.diffusion_filter.spatial_scale",
        "enlarger.diffusion_filter.halo_warmth",
        "enlarger.diffusion_filter.core_intensity",
        "enlarger.diffusion_filter.core_size",
        "enlarger.diffusion_filter.halo_intensity",
        "enlarger.diffusion_filter.halo_size",
        "enlarger.diffusion_filter.bloom_intensity",
        "enlarger.diffusion_filter.bloom_size",
        "enlarger.preflash_exposure",
        "enlarger.preflash_y_filter_shift",
        "enlarger.preflash_m_filter_shift",
        "scanner.lens_blur",
        "scanner.white_correction",
        "scanner.black_correction",
        "scanner.white_level",
        "scanner.black_level",
        "scanner.unsharp_mask[0]",
        "scanner.unsharp_mask[1]",
    ]
    static let wireChoices: [String: [String]] = [
        "camera.auto_exposure_method": [
            "center_weighted", "matrix", "multi_zone", "partial", "highlight_weighted", "median", "average",
        ],
        "camera.diffusion_filter.filter_family": [
            "glimmerglass", "black_pro_mist", "pro_mist", "cinebloom",
        ],
        "enlarger.illuminant": ["TH-KG3"],
        "enlarger.diffusion_filter.filter_family": [
            "glimmerglass", "black_pro_mist", "pro_mist", "cinebloom",
        ],
    ]
    static let wirePapers: [String] = [
        "asImage", "fourBySix", "fiveBySeven", "eightByTen", "square", "fourByFive", "elevenByFourteen", "a4",
    ]
    static let wireOrientations: [String] = ["automatic", "portrait", "landscape"]
    static let wireBlades: [String] = ["precise", "natural", "rough"]
    static let wireEdgeModes: [String] = ["automatic", "manual"]
    static let wireEdgeTypes: [String] = [
        "negativePrint", "invertedScan", "reversalScan", "cinemaPrint", "negativeScan",
    ]
    static let wireEdgeFormats: [String] = ["film35", "roll120"]
    static let wireFrames35: [String] = ["full", "half", "panorama"]
    static let wireSourcePerforations: [String] = ["auto", "stillKS", "cineBH"]
    static let wireRollFrames: [String] = ["six45", "six6", "six7", "six9"]
    static let wireRollGates: [String] = ["plain", "hasselblad", "toy"]
    static let wireLeakKinds: [String] = ["back", "front"]
    static let wireLeakShapes: [String] = ["glow", "streak", "flare", "burn"]
    static let wireDateStyles: [String] = [
        "autoboy_square", "dot_matrix_5x7", "micro_7seg", "classic_7seg", "rebate_135_exif", "rebate_120_exif",
    ]
    static let wireDateContents: [String] = [
        "yy_mm_dd", "mm_dd_yy", "dd_mm_yy", "kanji_yy_mm_dd", "yyyy_mm_dd", "date_time", "exif", "preset_caption",
    ]
    static let wireDualArrangements: [String] = ["date_left_caption_right", "caption_left_date_right"]
    static let wireLEDTones: [String] = ["yellow_586", "amber_592", "orange_red_612", "deep_red_630"]
    static let wireCorners: [String] = ["bottom_left", "bottom_right"]
    static let wireVerticalHolds: [String] = ["grip_top", "grip_bottom", "horizontal"]
    static let wireAutoboyPhrases: [String] = [
        "g2_i_heart_you", "c1_i_love_you", "c2_thank_you", "c7_seasons_greeting",
        "c3_happy_birthday", "c4_congratulations", "c6_merry_xmas", "c5_happy_new_year",
        "j5_a_happy_new_year", "c8_hello", "j1_kawaii", "j2_hai_cheese", "j3_omedetou",
        "f1_je_taime", "f2_merci", "f3_meilleurs_voeux", "f4_bon_anniversaire", "f5_bravo",
        "d1_ich_liebe_dich", "d2_danke_schoen", "d3_ein_frohes_fest", "d4_alles_gute", "d5_viele_gruesse",
        "es1_te_amo", "es2_muchas_gracias", "es3_feliz_navidad", "es4_feliz_cumpleanos", "es5_felicidades",
    ]
    static let wireCropAspects: [String] = [
        "Free", "Original", "1:1", "5:4", "4:3", "7:5", "3:2", "16:9", "1.85:1", "2.39:1",
        "120 · 6×6 (square)", "120 · 6×4.5", "120 · 6×7",
        "Super 35 · ANSI 24.9×18.7 mm", "Super 16 · ARRI 12.35×7.5 mm", "Super 8 · camera 5.79×4.01 mm",
        "70 mm · 5-perf presentation 2.20:1", "IMAX 15/70 · presentation 1.43:1",
        "135 · Panorama 36×13 mm", "14:11", "A4",
    ]

    private static let filmIndex = Dictionary(uniqueKeysWithValues: wireFilms.enumerated().map { ($0.element, $0.offset) })
    private static let printIndex = Dictionary(uniqueKeysWithValues: wirePrints.enumerated().map { ($0.element, $0.offset) })
    private static let paramIndex = Dictionary(uniqueKeysWithValues: wireParameters.enumerated().map { ($0.element, $0.offset) })

    // MARK: Public API

    /// The link for a stored formula file, encoded in Packing v2 (`#2.<Base36>`).
    static func url(for file: Data, opensApp: Bool = false) throws -> URL {
        guard var object = try? JSONSerialization.jsonObject(with: file) as? [String: Any] else {
            throw Formula.Failure.unreadable
        }
        object["attachments"] = nil
        stripNonPortableFraming(&object)
        let rawTLV = try packV2(object)
        let deflated = try (rawTLV as NSData).compressed(using: .zlib) as Data
        let wire = deflated.count < rawTLV.count ? Data([0x01]) + deflated : Data([0x00]) + rawTLV
        let text = Base36.encode(wire)
        let link = (opensApp ? scheme + "://f" : page) + "#" + packing + text
        guard link.utf8.count <= limit, let url = URL(string: link) else { throw Failure.tooLarge }
        return url
    }

    /// Whether text is addressed to this app as a formula, whatever it turns out to hold.
    static func claims(_ text: String) -> Bool {
        guard let mark = text.firstIndex(of: "#") else { return false }
        var address = text[..<mark].lowercased()
        if address.hasPrefix(scheme + ":") { return true }
        for ending in ["/index.html", "/"] where address.hasSuffix(ending) {
            address.removeLast(ending.count)
            break
        }
        return address == page
    }

    /// The formula file a link carries. Supports both Packing v2 (`#2.`) and legacy Packing v1 (`#1.`).
    /// Throws when the text is not a formula link this build reads. The returned file is as
    /// untrusted as any other and is read by `Formula(data:)`.
    static func file(from link: String) throws -> Data {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= limit, claims(text), let mark = text.firstIndex(of: "#") else {
            throw Failure.notFormula
        }
        let fragment = text[text.index(after: mark)...]
        if fragment.hasPrefix(packing) {
            let payload = fragment.dropFirst(packing.count)
            guard !payload.isEmpty, let wire = Base36.decode(payload), !wire.isEmpty else {
                throw Failure.notFormula
            }
            let rawTLV: Data
            switch wire[wire.startIndex] {
            case 0x00:
                rawTLV = Data(wire.dropFirst())
            case 0x01:
                let compressed = Data(wire.dropFirst())
                guard !compressed.isEmpty,
                    let inflated = try? (compressed as NSData).decompressed(using: .zlib) as Data,
                    inflated.count <= Formula.storedLimit
                else { throw Failure.notFormula }
                rawTLV = inflated
            default:
                throw Failure.notFormula
            }
            let object = try unpackV2(rawTLV)
            let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            guard json.count <= Formula.storedLimit else { throw Failure.notFormula }
            return json
        }
        if fragment.hasPrefix(v1Packing) {
            var encoded = fragment.dropFirst(v1Packing.count)
                .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let packed = Data(base64Encoded: encoded), !packed.isEmpty,
                let file = try? (packed as NSData).decompressed(using: .zlib) as Data,
                file.count <= Formula.storedLimit
            else { throw Failure.notFormula }
            return file
        }
        // A packing this build has never seen is a newer SpektraCam's, not a broken link.
        if let dot = fragment.firstIndex(of: "."),
            let version = Int(fragment[..<dot]), version > 2
        {
            throw Formula.Failure.newer
        }
        throw Failure.notFormula
    }

    // MARK: Base36 (Pure Uppercase 0-9A-Z for QR ISO 18004 Alphanumeric Mode)

    private enum Base36 {
        static let alphabet: [UInt8] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)
        static let tailChars = [0, 2, 4, 5, 7, 8, 10]
        static let tailBytes: [Int: Int] = [0: 0, 2: 1, 4: 2, 5: 3, 7: 4, 8: 5, 10: 6]

        static func encode(_ data: Data) -> String {
            let bytes = [UInt8](data)
            var out: [UInt8] = []
            out.reserveCapacity((bytes.count / 7) * 11 + tailChars[bytes.count % 7])
            var i = 0
            while i < bytes.count {
                let n = min(7, bytes.count - i)
                var v: UInt64 = 0
                for j in 0..<n { v = (v << 8) | UInt64(bytes[i + j]) }
                let digits = n == 7 ? 11 : tailChars[n]
                var buf = [UInt8](repeating: 48, count: digits)
                for pos in stride(from: digits - 1, through: 0, by: -1) {
                    buf[pos] = alphabet[Int(v % 36)]
                    v /= 36
                }
                out.append(contentsOf: buf)
                i += n
            }
            return String(decoding: out, as: UTF8.self)
        }

        static func decode(_ text: Substring) -> Data? {
            let utf8 = Array(text.utf8)
            guard let lastBytes = tailBytes[utf8.count % 11] else { return nil }
            let fullChunks = utf8.count / 11
            var out = Data()
            out.reserveCapacity(fullChunks * 7 + lastBytes)
            func digit(_ b: UInt8) -> UInt64? {
                if b >= 48 && b <= 57 { return UInt64(b - 48) }
                if b >= 65 && b <= 90 { return UInt64(b - 55) }
                if b >= 97 && b <= 122 { return UInt64(b - 87) }
                return nil
            }
            var i = 0
            while i < utf8.count {
                let rem = utf8.count - i
                let charCount = rem >= 11 ? 11 : rem
                let byteCount = charCount == 11 ? 7 : lastBytes
                var v: UInt64 = 0
                for j in 0..<charCount {
                    guard let d = digit(utf8[i + j]) else { return nil }
                    v = v * 36 + d
                }
                let limit: UInt64 = 1 << UInt64(byteCount * 8)
                guard v < limit else { return nil }
                for shift in stride(from: (byteCount - 1) * 8, through: 0, by: -8) {
                    out.append(UInt8((v >> UInt64(shift)) & 0xFF))
                }
                i += charCount
            }
            return out
        }
    }

    // MARK: Binary Writer & Reader Primitives

    private struct Writer {
        var data = Data()

        mutating func u8(_ v: UInt8) { data.append(v) }
        mutating func bytes(_ b: Data) { data.append(b) }
        mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }

        mutating func uvarint(_ v: UInt64) {
            var x = v
            while x >= 0x80 {
                data.append(UInt8((x & 0x7F) | 0x80))
                x >>= 7
            }
            data.append(UInt8(x))
        }

        mutating func svarint(_ v: Int64) {
            let zz = UInt64(bitPattern: (v << 1) ^ (v >> 63))
            uvarint(zz)
        }

        mutating func str(_ s: String) {
            let utf8 = Data(s.utf8)
            uvarint(UInt64(utf8.count))
            data.append(utf8)
        }

        /// Bit-exact IEEE-754 Double encoding:
        /// - Low 3 bits `0...4`: exact scaled decimal `i * 10^-s` (bitPattern identical).
        /// - Low 3 bits `5`: scaled decimal adjusted by signed `ulp` in `-8...8`.
        /// - Low 3 bits `6`: raw 8-byte little-endian IEEE-754 Double.
        mutating func num(_ v: Double) throws {
            guard v.isFinite else { throw Formula.Failure.unreadable }
            if v.bitPattern == 0 {
                u8(0x00)
                return
            }
            let mults: [Double] = [1, 10, 100, 1000, 10000]
            var nearMatch: (scale: UInt8, intVal: Int64, ulp: Int64)?
            for s in 0...4 {
                let scaled = (v * mults[s]).rounded()
                guard abs(scaled) < 9_000_000_000_000_000.0 else { continue }
                let i = Int64(scaled)
                let literal = s == 0 ? "\(i)" : "\(i)e-\(s)"
                guard let cand = Double(literal) else { continue }
                if cand.bitPattern == v.bitPattern {
                    let zz = UInt64(bitPattern: (i << 1) ^ (i >> 63))
                    if zz < 16 {
                        u8(UInt8(s) | UInt8(zz << 3))
                    } else {
                        u8(UInt8(s) | UInt8((zz & 0x0F) << 3) | 0x80)
                        uvarint(zz >> 4)
                    }
                    return
                }
                if nearMatch == nil, s >= 1, cand != 0 {
                    let ulp = Int64(bitPattern: v.bitPattern) &- Int64(bitPattern: cand.bitPattern)
                    if (-8...8).contains(ulp) && ulp != 0 {
                        nearMatch = (UInt8(s), i, ulp)
                    }
                }
            }
            if let near = nearMatch {
                u8(0x05)
                u8(near.scale | UInt8((near.ulp + 8) << 3))
                svarint(near.intVal)
                return
            }
            u8(0x06)
            var le = v.bitPattern.littleEndian
            Swift.withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func section(_ tag: UInt64, _ build: (inout Writer) throws -> Void) rethrows {
            var sub = Writer()
            try build(&sub)
            guard !sub.data.isEmpty else { return }
            uvarint(tag)
            uvarint(UInt64(sub.data.count))
            data.append(sub.data)
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var pos = 0

        init(_ data: Data) { self.bytes = [UInt8](data) }
        var remaining: Int { bytes.count - pos }

        mutating func u8() throws -> UInt8 {
            guard pos < bytes.count else { throw Failure.notFormula }
            let v = bytes[pos]
            pos += 1
            return v
        }

        mutating func slice(_ count: Int) throws -> [UInt8] {
            guard count >= 0, pos + count <= bytes.count else { throw Failure.notFormula }
            let out = Array(bytes[pos..<(pos + count)])
            pos += count
            return out
        }

        mutating func uvarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            for _ in 0..<10 {
                let b = try u8()
                if shift == 63 && b > 1 { throw Failure.notFormula }
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 { return result }
                shift += 7
            }
            throw Failure.notFormula
        }

        mutating func svarint() throws -> Int64 {
            let zz = try uvarint()
            return Int64(bitPattern: (zz >> 1) ^ (0 &- (zz & 1)))
        }

        mutating func str() throws -> String {
            let len = try uvarint()
            guard len <= UInt64(remaining), let n = Int(exactly: len) else { throw Failure.notFormula }
            let raw = try slice(n)
            guard let s = String(bytes: raw, encoding: .utf8) else { throw Failure.notFormula }
            return s
        }

        mutating func num() throws -> NSNumber {
            let v = try doubleNum()
            let s = String(v)
            let dec = NSDecimalNumber(string: s, locale: Locale(identifier: "en_US_POSIX"))
            if dec != .notANumber && Double(s)?.bitPattern == v.bitPattern {
                return dec
            }
            return NSNumber(value: v)
        }

        mutating func doubleNum() throws -> Double {
            let b0 = try u8()
            let code = b0 & 0x07
            if code <= 4 {
                var zz = UInt64((b0 >> 3) & 0x0F)
                if (b0 & 0x80) != 0 {
                    let hi = try uvarint()
                    guard hi <= (UInt64.max >> 4) else { throw Failure.notFormula }
                    zz |= hi << 4
                }
                let i = Int64(bitPattern: (zz >> 1) ^ (0 &- (zz & 1)))
                let literal = code == 0 ? "\(i)" : "\(i)e-\(code)"
                guard let v = Double(literal), v.isFinite else { throw Failure.notFormula }
                return v
            }
            if code == 5 {
                let meta = try u8()
                let s = Int(meta & 0x07)
                let ulp = Int64(meta >> 3) - 8
                guard (1...4).contains(s), (-8...8).contains(ulp) else { throw Failure.notFormula }
                let i = try svarint()
                guard let cand = Double("\(i)e-\(s)") else { throw Failure.notFormula }
                let bits = UInt64(bitPattern: Int64(bitPattern: cand.bitPattern) &+ ulp)
                let v = Double(bitPattern: bits)
                guard v.isFinite else { throw Failure.notFormula }
                return v
            }
            if code == 6 {
                let raw = try slice(8)
                var bits: UInt64 = 0
                for idx in 0..<8 { bits |= UInt64(raw[idx]) << UInt64(idx * 8) }
                let v = Double(bitPattern: bits)
                guard v.isFinite else { throw Failure.notFormula }
                return v
            }
            throw Failure.notFormula
        }
    }

    // MARK: JSON Helpers

    private static func jsonBool(_ any: Any?) -> Bool? {
        guard let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    private static func jsonInt(_ any: Any?) -> Int? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d >= Double(Int.min), d <= Double(Int.max), d.rounded() == d else { return nil }
        return Int(d)
    }

    private static func jsonUInt32(_ any: Any?) -> UInt32? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d >= 0, d <= Double(UInt32.max), d.rounded() == d else { return nil }
        return UInt32(d)
    }

    private static func jsonDouble(_ any: Any?) -> Double? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    private static func hexTo32Bytes(_ hex: String) -> [UInt8]? {
        guard hex.count == 64 else { return nil }
        let utf8 = Array(hex.utf8)
        var out = [UInt8]()
        out.reserveCapacity(32)
        func nib(_ c: UInt8) -> UInt8? {
            if c >= 48 && c <= 57 { return c - 48 }
            if c >= 97 && c <= 102 { return c - 87 }
            return nil
        }
        for i in stride(from: 0, to: 64, by: 2) {
            guard let hi = nib(utf8[i]), let lo = nib(utf8[i + 1]) else { return nil }
            out.append((hi << 4) | lo)
        }
        return out
    }

    private static func bytesToHex(_ raw: [UInt8]) -> String {
        let hex: [UInt8] = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(raw.count * 2)
        for b in raw {
            out.append(hex[Int(b >> 4)])
            out.append(hex[Int(b & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func uuidString(from bytes: [UInt8], lowercase: Bool) -> String {
        let hex = bytesToHex(bytes)
        let s = lowercase ? hex : hex.uppercased()
        let a = s.index(s.startIndex, offsetBy: 8)
        let b = s.index(a, offsetBy: 4)
        let c = s.index(b, offsetBy: 4)
        let d = s.index(c, offsetBy: 4)
        return "\(s[..<a])-\(s[a..<b])-\(s[b..<c])-\(s[c..<d])-\(s[d...])"
    }

    private static func formatISO8601(_ epochSeconds: Int64) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        return fmt.string(from: Date(timeIntervalSince1970: TimeInterval(epochSeconds)))
    }

    private static func parseCanonicalISO8601(_ text: String) -> Int64? {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        guard let date = fmt.date(from: text) else { return nil }
        let secs = Int64(date.timeIntervalSince1970.rounded())
        return fmt.string(from: Date(timeIntervalSince1970: TimeInterval(secs))) == text ? secs : nil
    }

    // MARK: Packing v2 Encoder

    private static let knownRootKeys: Set<String> = [
        "format", "id", "created", "name", "note", "parts", "luts", "recipe", "attachments",
    ]
    private static let knownRecipeKeys: Set<String> = [
        "version", "upstreamRevision", "filmID", "printID", "scanFilm", "mix", "monochromeGrain",
        "look", "tone", "source", "temperature", "numbers", "flags", "choices",
        "printLayout", "filmEdgeSelection", "filmEdgeLayout", "distress", "dateBack", "crop",
    ]
    private static let printLayoutKeys: Set<String> = [
        "paper", "orientation", "margin", "fill", "handSet", "easelSeed", "blade",
    ]
    private static let filmEdgeSelectionKeys: Set<String> = ["mode", "manualType"]
    private static let filmEdgeGateKeys: Set<String> = [
        "softness", "wear", "holderBlur", "holderDetail", "tilt", "bulge",
    ]
    private static let filmEdgeDistressKeys: Set<String> = [
        "revision", "seed", "amount", "tilt", "bulge", "holeVariation", "carrierRoughness",
        "carrierReflection", "enlargerPrint", "edgeFog", "leak", "leakKind", "leakShape",
        "leakSize", "burnCoverage", "leakPosition", "burnTexture", "warmth", "dust",
        "scratches", "scratchesInImage",
    ]
    private static let filmEdgeLayoutKeys: Set<String> = [
        "format", "frame35", "panoramaCropped", "apertureScale", "cinePerforations",
        "sourcePerforations", "rollFrame", "rollGate", "gate", "distress", "printZoom", "scanZoom",
    ]
    private static let dateBackKeys: Set<String> = [
        "enabled", "style", "content", "autoboyPhrase", "randomPhrase", "dualDateAndCaption", "dualArrangement",
        "ledTone", "intensity", "scale", "verticalHold", "cameraFixedVerticalRotation", "corner", "overrideDate",
    ]

    private static func packV2(_ root: [String: Any]) throws -> Data {
        guard let idString = root["id"] as? String,
            let uuid = UUID(uuidString: idString),
            let name = root["name"] as? String,
            let parts = root["parts"] as? [String: Any],
            let recipe = root["recipe"] as? [String: Any]
        else { throw Formula.Failure.unreadable }

        var w = Writer()
        w.u8(wireSubVersion)

        var omittedKeys: [String] = []
        var topPassthrough: [String: Any] = [:]
        var recipePassthrough: [String: Any] = [:]

        // Validate root format / created / note / luts / recipe.version / recipe.upstreamRevision
        let formatVal: Int
        if let rawFormat = root["format"] {
            guard let f = jsonInt(rawFormat) else { throw Formula.Failure.unreadable }
            formatVal = f
        } else {
            formatVal = 1
            omittedKeys.append("root:format")
        }

        let createdCanonical: Int64?
        let createdRawFallback: String?
        if let rawCreated = root["created"] {
            if let s = rawCreated as? String {
                if let secs = parseCanonicalISO8601(s) {
                    createdCanonical = secs
                    createdRawFallback = nil
                } else {
                    createdCanonical = nil
                    createdRawFallback = s
                }
            } else {
                createdCanonical = nil
                createdRawFallback = nil
                topPassthrough["created"] = rawCreated
            }
        } else {
            createdCanonical = nil
            createdRawFallback = ""
        }

        let noteVal: String
        if let rawNote = root["note"] {
            if let s = rawNote as? String {
                noteVal = s
            } else {
                noteVal = ""
                topPassthrough["note"] = rawNote
            }
        } else {
            noteVal = ""
            omittedKeys.append("root:note")
        }

        var binaryLUTs: [(bytes: [UInt8], id: String, name: String, size: UInt64)] = []
        var lutsInPassthrough = false
        if let rawLuts = root["luts"] {
            if let arr = rawLuts as? [[String: Any]] {
                var parsed: [(bytes: [UInt8], id: String, name: String, size: UInt64)] = []
                var allBinary = true
                for entry in arr {
                    guard Set(entry.keys) == ["id", "name", "size"],
                        let id = entry["id"] as? String,
                        let idBytes = hexTo32Bytes(id),
                        let lutName = entry["name"] as? String,
                        let sizeInt = jsonInt(entry["size"]), sizeInt >= 0
                    else {
                        allBinary = false
                        break
                    }
                    parsed.append((idBytes, id, lutName, UInt64(sizeInt)))
                }
                if allBinary {
                    binaryLUTs = parsed
                } else {
                    lutsInPassthrough = true
                    topPassthrough["luts"] = rawLuts
                }
            } else {
                lutsInPassthrough = true
                topPassthrough["luts"] = rawLuts
            }
        } else {
            omittedKeys.append("root:luts")
        }

        let recipeVersion: Int
        if let rawVer = recipe["version"] {
            if let v = jsonInt(rawVer) {
                recipeVersion = v
            } else {
                recipeVersion = 5
                recipePassthrough["version"] = rawVer
            }
        } else {
            recipeVersion = 5
            omittedKeys.append("recipe:version")
        }

        let upstreamRev: String?
        if let rawRev = recipe["upstreamRevision"] {
            if let s = rawRev as? String {
                upstreamRev = s
            } else {
                upstreamRev = nil
                recipePassthrough["upstreamRevision"] = rawRev
            }
        } else {
            upstreamRev = nil
        }

        let idLowercase = idString == uuid.uuidString.lowercased()
        let idNonCanonical = !idLowercase && idString != uuid.uuidString
        if idNonCanonical { topPassthrough["id"] = idString }

        var headerFlags: UInt8 = 0
        if formatVal != 1 { headerFlags |= 1 }
        if createdCanonical != nil { headerFlags |= 2 }
        if createdRawFallback != nil { headerFlags |= 4 }
        if !noteVal.isEmpty { headerFlags |= 8 }
        if !binaryLUTs.isEmpty { headerFlags |= 16 }
        if recipeVersion != 5 { headerFlags |= 32 }
        if upstreamRev != defaultUpstreamRevision { headerFlags |= 64 }
        if idLowercase { headerFlags |= 128 }
        w.u8(headerFlags)

        if formatVal != 1 { w.svarint(Int64(formatVal)) }
        if let secs = createdCanonical { w.svarint(secs - timestampEpoch) }
        if let fallback = createdRawFallback { w.str(fallback) }
        if !noteVal.isEmpty { w.str(noteVal) }
        if !binaryLUTs.isEmpty {
            w.uvarint(UInt64(binaryLUTs.count))
            for lut in binaryLUTs {
                w.bytes(lut.bytes)
                w.str(lut.name)
                w.uvarint(lut.size)
            }
        }
        if recipeVersion != 5 { w.svarint(Int64(recipeVersion)) }
        if upstreamRev != defaultUpstreamRevision { w.str(upstreamRev ?? "") }

        // 16-byte raw UUID
        withUnsafeBytes(of: uuid.uuid) { raw in
            w.bytes(Array(raw))
        }
        w.str(name)

        // Parts header
        var partsMask: UInt8 = 0
        var extraParts: [(String, Int)] = []
        var lookVer: Int?
        var exposureVer: Int?
        var darkroomVer: Int?
        var passthroughParts: [String: Any] = [:]
        for key in parts.keys.sorted() {
            guard let v = jsonInt(parts[key]) else {
                passthroughParts[key] = parts[key]
                continue
            }
            switch key {
            case "look":
                partsMask |= 1
                if v == 2 { partsMask |= 8 } else { lookVer = v }
            case "exposure":
                partsMask |= 2
                if v == 2 { partsMask |= 16 } else { exposureVer = v }
            case "darkroom":
                partsMask |= 4
                if v == 1 { partsMask |= 32 } else { darkroomVer = v }
            default:
                extraParts.append((key, v))
            }
        }
        if !extraParts.isEmpty { partsMask |= 64 }
        w.u8(partsMask)
        if let v = lookVer { w.svarint(Int64(v)) }
        if let v = exposureVer { w.svarint(Int64(v)) }
        if let v = darkroomVer { w.svarint(Int64(v)) }
        if !extraParts.isEmpty {
            w.uvarint(UInt64(extraParts.count))
            for (k, v) in extraParts {
                w.str(k)
                w.svarint(Int64(v))
            }
        }
        if !passthroughParts.isEmpty { topPassthrough["parts"] = parts }

        // Unknown top-level keys
        for (k, v) in root where !knownRootKeys.contains(k) {
            topPassthrough[k] = v
        }
        // Unknown recipe keys
        for (k, v) in recipe where !knownRecipeKeys.contains(k) {
            recipePassthrough[k] = v
        }

        let lutIndexByID = Dictionary(uniqueKeysWithValues: binaryLUTs.enumerated().map { ($0.element.id, $0.offset) })

        // Tag 1: Core Look
        try w.section(1) { s in
            var flags: UInt64 = 0
            var filmID: String?
            var printID: String?
            var mixVal: Double?
            var firstID: String?
            var firstMix: Double?
            var secondID: String?
            var secondMix: Double?
            var effectsStockID: String?

            if let raw = recipe["filmID"] {
                if let v = raw as? String {
                    if v != "kodak_portra_400" { flags |= 32; filmID = v }
                } else { recipePassthrough["filmID"] = raw }
            } else { omittedKeys.append("recipe:filmID") }

            if let raw = recipe["printID"] {
                if let v = raw as? String {
                    if v != "kodak_portra_endura" { flags |= 64; printID = v }
                } else { recipePassthrough["printID"] = raw }
            } else { omittedKeys.append("recipe:printID") }

            if let raw = recipe["scanFilm"] {
                if let v = jsonBool(raw) {
                    if v { flags |= 4 }
                } else { recipePassthrough["scanFilm"] = raw }
            } else { omittedKeys.append("recipe:scanFilm") }

            if let raw = recipe["monochromeGrain"] {
                if let v = jsonBool(raw) {
                    if v { flags |= 8 }
                } else { recipePassthrough["monochromeGrain"] = raw }
            } else { omittedKeys.append("recipe:monochromeGrain") }

            if let raw = recipe["mix"] {
                if let v = jsonDouble(raw) {
                    if v.bitPattern != (1.0).bitPattern { flags |= 16; mixVal = v }
                } else { recipePassthrough["mix"] = raw }
            } else { omittedKeys.append("recipe:mix") }

            if let rawLook = recipe["look"] {
                if let look = rawLook as? [String: Any],
                    Set(look.keys).isSubset(of: ["enabled", "mode", "first", "second", "effectsStockID"]),
                    look["enabled"].map({ jsonBool($0) != nil }) ?? true,
                    look["mode"].map({ ($0 as? String) == "spektrafilm" || ($0 as? String) == "lut" }) ?? true,
                    look["effectsStockID"].map({ $0 is String }) ?? true,
                    validateLUTSlot(look["first"]),
                    validateLUTSlot(look["second"])
                {
                    if let en = jsonBool(look["enabled"]) {
                        if !en { flags |= 1 }
                    } else { omittedKeys.append("look:enabled") }

                    if let mode = look["mode"] as? String {
                        if mode == "lut" { flags |= 2 }
                    } else { omittedKeys.append("look:mode") }

                    if let first = look["first"] as? [String: Any] {
                        if let id = first["id"] as? String { flags |= 128; firstID = id }
                        if let m = jsonDouble(first["mix"]) {
                            if m.bitPattern != (1.0).bitPattern { flags |= 256; firstMix = m }
                        } else { omittedKeys.append("look.first:mix") }
                    } else { omittedKeys.append("look:first") }

                    if let second = look["second"] as? [String: Any] {
                        if let id = second["id"] as? String { flags |= 512; secondID = id }
                        if let m = jsonDouble(second["mix"]) {
                            if m.bitPattern != (0.0).bitPattern { flags |= 1024; secondMix = m }
                        } else { omittedKeys.append("look.second:mix") }
                    } else { omittedKeys.append("look:second") }

                    if let eff = look["effectsStockID"] as? String {
                        flags |= 2048
                        effectsStockID = eff
                    }
                } else {
                    recipePassthrough["look"] = rawLook
                }
            } else {
                omittedKeys.append("recipe:look")
            }

            guard flags != 0 else { return }
            s.uvarint(flags)
            if let v = mixVal { try s.num(v) }
            if let v = filmID { writeStockRef(v, table: filmIndex, into: &s) }
            if let v = printID { writeStockRef(v, table: printIndex, into: &s) }
            if let v = firstID { writeLUTSlotRef(v, luts: lutIndexByID, into: &s) }
            if let v = firstMix { try s.num(v) }
            if let v = secondID { writeLUTSlotRef(v, luts: lutIndexByID, into: &s) }
            if let v = secondMix { try s.num(v) }
            if let v = effectsStockID { writeStockRef(v, table: filmIndex, into: &s) }
        }

        // Tag 2: Tone, Source, Temperature
        try w.section(2) { s in
            var mask: UInt64 = 0
            var alg: Int?
            var toneEV: Double?
            var contrast: Double?
            var pivot: Double?
            var shadows: Double?
            var highlights: Double?
            var srcEV: Double?
            var warmth: Double?
            var tint: Double?
            var saturation: Double?
            var tempVal: Double?

            if let rawTone = recipe["tone"] {
                if let tone = rawTone as? [String: Any],
                    Set(tone.keys).isSubset(of: ["algorithm", "exposureEV", "contrast", "pivot", "shadows", "highlights", "monochrome"]),
                    tone["algorithm"].map({ jsonInt($0) != nil }) ?? true,
                    tone["exposureEV"].map({ jsonDouble($0) != nil }) ?? true,
                    tone["contrast"].map({ jsonDouble($0) != nil }) ?? true,
                    tone["pivot"].map({ jsonDouble($0) != nil }) ?? true,
                    tone["shadows"].map({ jsonDouble($0) != nil }) ?? true,
                    tone["highlights"].map({ jsonDouble($0) != nil }) ?? true,
                    tone["monochrome"].map({ jsonBool($0) != nil }) ?? true
                {
                    if let v = jsonInt(tone["algorithm"]) { if v != 5 { mask |= 1; alg = v } } else { omittedKeys.append("tone:algorithm") }
                    if let v = jsonDouble(tone["exposureEV"]) { if v.bitPattern != (0.0).bitPattern { mask |= 2; toneEV = v } } else { omittedKeys.append("tone:exposureEV") }
                    if let v = jsonDouble(tone["contrast"]) { if v.bitPattern != (1.0).bitPattern { mask |= 4; contrast = v } } else { omittedKeys.append("tone:contrast") }
                    if let v = jsonDouble(tone["pivot"]) { if v.bitPattern != (0.35).bitPattern { mask |= 8; pivot = v } } else { omittedKeys.append("tone:pivot") }
                    if let v = jsonDouble(tone["shadows"]) { if v.bitPattern != (0.0).bitPattern { mask |= 16; shadows = v } } else { omittedKeys.append("tone:shadows") }
                    if let v = jsonDouble(tone["highlights"]) { if v.bitPattern != (0.0).bitPattern { mask |= 32; highlights = v } } else { omittedKeys.append("tone:highlights") }
                    if let v = jsonBool(tone["monochrome"]) { if v { mask |= 64 } } else { omittedKeys.append("tone:monochrome") }
                } else {
                    recipePassthrough["tone"] = rawTone
                }
            } else {
                omittedKeys.append("recipe:tone")
            }

            if let rawSource = recipe["source"] {
                if let source = rawSource as? [String: Any],
                    Set(source.keys).isSubset(of: ["exposureEV", "warmth", "tint", "saturation"]),
                    source["exposureEV"].map({ jsonDouble($0) != nil }) ?? true,
                    source["warmth"].map({ jsonDouble($0) != nil }) ?? true,
                    source["tint"].map({ jsonDouble($0) != nil }) ?? true,
                    source["saturation"].map({ jsonDouble($0) != nil }) ?? true
                {
                    if let v = jsonDouble(source["exposureEV"]) { if v.bitPattern != (0.0).bitPattern { mask |= 128; srcEV = v } } else { omittedKeys.append("source:exposureEV") }
                    if let v = jsonDouble(source["warmth"]) { if v.bitPattern != (0.0).bitPattern { mask |= 256; warmth = v } } else { omittedKeys.append("source:warmth") }
                    if let v = jsonDouble(source["tint"]) { if v.bitPattern != (0.0).bitPattern { mask |= 512; tint = v } } else { omittedKeys.append("source:tint") }
                    if let v = jsonDouble(source["saturation"]) { if v.bitPattern != (1.0).bitPattern { mask |= 1024; saturation = v } } else { omittedKeys.append("source:saturation") }
                } else {
                    recipePassthrough["source"] = rawSource
                }
            } else {
                omittedKeys.append("recipe:source")
            }

            if let rawTemp = recipe["temperature"] {
                if let v = jsonDouble(rawTemp) {
                    mask |= 2048
                    tempVal = v
                } else {
                    recipePassthrough["temperature"] = rawTemp
                }
            }

            guard mask != 0 else { return }
            s.uvarint(mask)
            if let v = alg { s.svarint(Int64(v)) }
            if let v = toneEV { try s.num(v) }
            if let v = contrast { try s.num(v) }
            if let v = pivot { try s.num(v) }
            if let v = shadows { try s.num(v) }
            if let v = highlights { try s.num(v) }
            if let v = srcEV { try s.num(v) }
            if let v = warmth { try s.num(v) }
            if let v = tint { try s.num(v) }
            if let v = saturation { try s.num(v) }
            if let v = tempVal { try s.num(v) }
        }

        // Tag 3: Catalog Overrides (numbers, flags, choices)
        try w.section(3) { s in
            var knownNums: [(Int, Double)] = []
            var unknownNums: [(String, Double)] = []
            var knownFlags: [(Int, Bool)] = []
            var unknownFlags: [(String, Bool)] = []
            var knownChoices: [(Int, Int)] = []
            var unknownChoices: [(String, String)] = []

            if let rawNums = recipe["numbers"] {
                if let dict = rawNums as? [String: Any], dict.values.allSatisfy({ jsonDouble($0) != nil }) {
                    for (k, rawV) in dict {
                        let v = jsonDouble(rawV)!
                        if let idx = paramIndex[k] { knownNums.append((idx, v)) } else { unknownNums.append((k, v)) }
                    }
                } else { recipePassthrough["numbers"] = rawNums }
            } else { omittedKeys.append("recipe:numbers") }

            if let rawFlags = recipe["flags"] {
                if let dict = rawFlags as? [String: Any], dict.values.allSatisfy({ jsonBool($0) != nil }) {
                    for (k, rawV) in dict {
                        let v = jsonBool(rawV)!
                        if let idx = paramIndex[k] { knownFlags.append((idx, v)) } else { unknownFlags.append((k, v)) }
                    }
                } else { recipePassthrough["flags"] = rawFlags }
            } else { omittedKeys.append("recipe:flags") }

            if let rawChoices = recipe["choices"] {
                if let dict = rawChoices as? [String: Any], dict.values.allSatisfy({ $0 is String }) {
                    for (k, rawV) in dict {
                        let v = rawV as! String
                        if let idx = paramIndex[k], let opts = wireChoices[k], let optIdx = opts.firstIndex(of: v) {
                            knownChoices.append((idx, optIdx))
                        } else {
                            unknownChoices.append((k, v))
                        }
                    }
                } else { recipePassthrough["choices"] = rawChoices }
            } else { omittedKeys.append("recipe:choices") }

            knownNums.sort { $0.0 < $1.0 }
            unknownNums.sort { $0.0 < $1.0 }
            knownFlags.sort { $0.0 < $1.0 }
            unknownFlags.sort { $0.0 < $1.0 }
            knownChoices.sort { $0.0 < $1.0 }
            unknownChoices.sort { $0.0 < $1.0 }

            var subMask: UInt8 = 0
            if !knownNums.isEmpty { subMask |= 1 }
            if !unknownNums.isEmpty { subMask |= 2 }
            if !knownFlags.isEmpty { subMask |= 4 }
            if !unknownFlags.isEmpty { subMask |= 8 }
            if !knownChoices.isEmpty { subMask |= 16 }
            if !unknownChoices.isEmpty { subMask |= 32 }
            guard subMask != 0 else { return }

            s.u8(subMask)
            if !knownNums.isEmpty {
                s.uvarint(UInt64(knownNums.count))
                var prev = 0
                for (idx, val) in knownNums {
                    s.uvarint(UInt64(idx - prev))
                    prev = idx
                    try s.num(val)
                }
            }
            if !unknownNums.isEmpty {
                s.uvarint(UInt64(unknownNums.count))
                for (k, val) in unknownNums {
                    s.str(k)
                    try s.num(val)
                }
            }
            if !knownFlags.isEmpty {
                s.uvarint(UInt64(knownFlags.count))
                for (idx, val) in knownFlags {
                    s.uvarint(UInt64((idx << 1) | (val ? 1 : 0)))
                }
            }
            if !unknownFlags.isEmpty {
                s.uvarint(UInt64(unknownFlags.count))
                for (k, val) in unknownFlags {
                    s.str(k)
                    s.u8(val ? 1 : 0)
                }
            }
            if !knownChoices.isEmpty {
                s.uvarint(UInt64(knownChoices.count))
                for (idx, opt) in knownChoices {
                    s.uvarint(UInt64(idx))
                    s.uvarint(UInt64(opt))
                }
            }
            if !unknownChoices.isEmpty {
                s.uvarint(UInt64(unknownChoices.count))
                for (k, v) in unknownChoices {
                    s.str(k)
                    s.str(v)
                }
            }
        }

        // Tag 4: PrintLayout
        if let rawPL = recipe["printLayout"] {
            if let pl = rawPL as? [String: Any], let encoded = try encodePrintLayout(pl) {
                w.uvarint(4)
                w.uvarint(UInt64(encoded.count))
                w.bytes(encoded)
            } else {
                recipePassthrough["printLayout"] = rawPL
            }
        }

        // Tag 5: FilmEdgeSelection
        if let rawSel = recipe["filmEdgeSelection"] {
            if let sel = rawSel as? [String: Any],
                Set(sel.keys) == filmEdgeSelectionKeys,
                let mode = sel["mode"] as? String, let mIdx = wireEdgeModes.firstIndex(of: mode),
                let type = sel["manualType"] as? String, let tIdx = wireEdgeTypes.firstIndex(of: type)
            {
                w.uvarint(5)
                w.uvarint(1)
                w.u8(UInt8(mIdx | (tIdx << 1)))
            } else {
                recipePassthrough["filmEdgeSelection"] = rawSel
            }
        }

        // Tag 6: FilmEdgeLayout
        if let rawEdge = recipe["filmEdgeLayout"] {
            if let edge = rawEdge as? [String: Any], let encoded = try encodeFilmEdgeLayout(edge) {
                w.uvarint(6)
                w.uvarint(UInt64(encoded.count))
                w.bytes(encoded)
            } else {
                recipePassthrough["filmEdgeLayout"] = rawEdge
            }
        }

        // Tag 7: Clean-Print Distress
        if let rawDistress = recipe["distress"] {
            if let distress = rawDistress as? [String: Any], let encoded = try encodeDistress(distress) {
                w.uvarint(7)
                w.uvarint(UInt64(encoded.count))
                w.bytes(encoded)
            } else {
                recipePassthrough["distress"] = rawDistress
            }
        }

        // Tag 8: DateBackConfig
        if let rawDB = recipe["dateBack"] {
            if let db = rawDB as? [String: Any], let encoded = try encodeDateBack(db) {
                w.uvarint(8)
                w.uvarint(UInt64(encoded.count))
                w.bytes(encoded)
            } else {
                recipePassthrough["dateBack"] = rawDB
            }
        }

        // Tag 9: Portable Frame (CropSelection)
        if let rawCrop = recipe["crop"] {
            if let crop = rawCrop as? [String: Any], let encoded = encodeCrop(crop) {
                w.uvarint(9)
                w.uvarint(UInt64(encoded.count))
                w.bytes(encoded)
            } else {
                recipePassthrough["crop"] = rawCrop
            }
        }

        // Tag 125: Omitted skeleton keys (0 bytes for all standard Formula.data() files)
        if !omittedKeys.isEmpty {
            w.section(125) { s in
                let sorted = omittedKeys.sorted()
                s.uvarint(UInt64(sorted.count))
                for key in sorted { s.str(key) }
            }
        }

        // Tag 126: Unknown top-level JSON passthrough
        if !topPassthrough.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: topPassthrough, options: [.sortedKeys])
            w.uvarint(126)
            w.uvarint(UInt64(json.count))
            w.bytes(json)
        }

        // Tag 127: Unknown / future recipe JSON passthrough
        if !recipePassthrough.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: recipePassthrough, options: [.sortedKeys])
            w.uvarint(127)
            w.uvarint(UInt64(json.count))
            w.bytes(json)
        }

        _ = lutsInPassthrough
        return w.data
    }

    private static func validateLUTSlot(_ any: Any?) -> Bool {
        guard let any else { return true }
        guard let slot = any as? [String: Any],
            Set(slot.keys).isSubset(of: ["id", "mix"]),
            slot["id"].map({ $0 is String }) ?? true,
            slot["mix"].map({ jsonDouble($0) != nil }) ?? true
        else { return false }
        return true
    }

    private static func writeStockRef(_ id: String, table: [String: Int], into w: inout Writer) {
        if let idx = table[id], idx < 0xFF {
            w.u8(UInt8(idx))
        } else {
            w.u8(0xFF)
            w.str(id)
        }
    }

    private static func writeLUTSlotRef(_ id: String, luts: [String: Int], into w: inout Writer) {
        if let idx = luts[id], idx < 0xFE {
            w.u8(UInt8(idx + 1))
        } else {
            w.u8(0xFF)
            w.str(id)
        }
    }

    private static func encodePrintLayout(_ pl: [String: Any]) throws -> Data? {
        guard Set(pl.keys).isSubset(of: printLayoutKeys) else { return nil }
        var present: UInt8 = 0
        var paperIdx: UInt8 = 0
        var orientIdx: UInt8 = 0
        var bladeIdx: UInt8 = 0
        var fillVal = false
        var handSetVal = false
        var marginVal: Double?
        var seedVal: UInt32?

        if let raw = pl["paper"] {
            guard let s = raw as? String, let i = wirePapers.firstIndex(of: s) else { return nil }
            present |= 1; paperIdx = UInt8(i)
        }
        if let raw = pl["orientation"] {
            guard let s = raw as? String, let i = wireOrientations.firstIndex(of: s) else { return nil }
            present |= 2; orientIdx = UInt8(i)
        }
        if let raw = pl["margin"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 4; marginVal = v
        }
        if let raw = pl["fill"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 8; fillVal = v
        }
        if let raw = pl["handSet"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 16; handSetVal = v
        }
        if let raw = pl["easelSeed"] {
            guard let v = jsonUInt32(raw) else { return nil }
            present |= 32; seedVal = v
        }
        if let raw = pl["blade"] {
            guard let s = raw as? String, let i = wireBlades.firstIndex(of: s) else { return nil }
            present |= 64; bladeIdx = UInt8(i)
        }

        var w = Writer()
        w.u8(present)
        let packedEnums = (paperIdx & 0x0F) | ((orientIdx & 0x03) << 4) | (fillVal ? 64 : 0) | (handSetVal ? 128 : 0)
        w.u8(packedEnums)
        if (present & 64) != 0 { w.u8(bladeIdx) }
        if let m = marginVal { try w.num(m) }
        if let s = seedVal { w.uvarint(UInt64(s)) }
        return w.data
    }

    private static func encodeDistress(_ d: [String: Any]) throws -> Data? {
        guard Set(d.keys).isSubset(of: filmEdgeDistressKeys) else { return nil }
        var present: UInt64 = 0
        var boolValues: UInt8 = 0
        var revVal: Int?
        var seedVal: UInt32?
        var leakKindIdx: UInt8 = 0
        var leakShapeIdx: UInt8 = 0
        let scalarOrder: [(String, UInt64)] = [
            ("amount", 1 << 2),
            ("tilt", 1 << 3),
            ("bulge", 1 << 4),
            ("holeVariation", 1 << 5),
            ("carrierRoughness", 1 << 6),
            ("carrierReflection", 1 << 7),
            ("edgeFog", 1 << 9),
            ("leak", 1 << 10),
            ("leakSize", 1 << 13),
            ("burnCoverage", 1 << 14),
            ("leakPosition", 1 << 15),
            ("burnTexture", 1 << 16),
            ("warmth", 1 << 17),
            ("dust", 1 << 18),
            ("scratches", 1 << 19),
        ]
        var scalars: [Double] = []

        if let raw = d["revision"] {
            guard let v = jsonInt(raw) else { return nil }
            present |= 1 << 0; revVal = v
        }
        if let raw = d["seed"] {
            guard let v = jsonUInt32(raw) else { return nil }
            present |= 1 << 1; seedVal = v
        }
        if let raw = d["enlargerPrint"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 8; if v { boolValues |= 1 }
        }
        if let raw = d["leakKind"] {
            guard let s = raw as? String, let i = wireLeakKinds.firstIndex(of: s) else { return nil }
            present |= 1 << 11; leakKindIdx = UInt8(i)
        }
        if let raw = d["leakShape"] {
            guard let s = raw as? String, let i = wireLeakShapes.firstIndex(of: s) else { return nil }
            present |= 1 << 12; leakShapeIdx = UInt8(i)
        }
        if let raw = d["scratchesInImage"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 20; if v { boolValues |= 2 }
        }
        for (key, bit) in scalarOrder {
            if let raw = d[key] {
                guard let v = jsonDouble(raw) else { return nil }
                present |= bit
                scalars.append(v)
            }
        }

        var w = Writer()
        w.uvarint(present)
        if (present & ((1 << 8) | (1 << 20))) != 0 { w.u8(boolValues) }
        if let r = revVal { w.svarint(Int64(r)) }
        if let s = seedVal { w.uvarint(UInt64(s)) }
        if (present & (1 << 11)) != 0 { w.u8(leakKindIdx) }
        if (present & (1 << 12)) != 0 { w.u8(leakShapeIdx) }
        for v in scalars { try w.num(v) }
        return w.data
    }

    private static func encodeFilmEdgeLayout(_ e: [String: Any]) throws -> Data? {
        guard Set(e.keys).isSubset(of: filmEdgeLayoutKeys) else { return nil }
        var present: UInt64 = 0
        var boolValues: UInt8 = 0
        var formatIdx: UInt8 = 0
        var frame35Idx: UInt8 = 0
        var perfIdx: UInt8 = 0
        var rollFrameIdx: UInt8 = 0
        var rollGateIdx: UInt8 = 0
        var apertureScale: Double?
        var printZoom: Double?
        var scanZoom: Double?
        var gateMask: UInt8 = 0
        var gateVals: [Double] = []
        var distressBytes: Data?

        if let raw = e["format"] {
            guard let s = raw as? String, let i = wireEdgeFormats.firstIndex(of: s) else { return nil }
            present |= 1 << 0; formatIdx = UInt8(i)
        }
        if let raw = e["frame35"] {
            guard let s = raw as? String, let i = wireFrames35.firstIndex(of: s) else { return nil }
            present |= 1 << 1; frame35Idx = UInt8(i)
        }
        if let raw = e["panoramaCropped"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 2; if v { boolValues |= 1 }
        }
        if let raw = e["apertureScale"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 1 << 3; apertureScale = v
        }
        if let raw = e["cinePerforations"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 4; if v { boolValues |= 2 }
        }
        if let raw = e["sourcePerforations"] {
            guard let s = raw as? String, let i = wireSourcePerforations.firstIndex(of: s) else { return nil }
            present |= 1 << 5; perfIdx = UInt8(i)
        }
        if let raw = e["rollFrame"] {
            guard let s = raw as? String, let i = wireRollFrames.firstIndex(of: s) else { return nil }
            present |= 1 << 6; rollFrameIdx = UInt8(i)
        }
        if let raw = e["rollGate"] {
            guard let s = raw as? String, let i = wireRollGates.firstIndex(of: s) else { return nil }
            present |= 1 << 7; rollGateIdx = UInt8(i)
        }
        if let rawGate = e["gate"] {
            guard let gate = rawGate as? [String: Any], Set(gate.keys).isSubset(of: filmEdgeGateKeys) else { return nil }
            present |= 1 << 8
            let order = ["softness", "wear", "holderBlur", "holderDetail", "tilt", "bulge"]
            for (bit, key) in order.enumerated() {
                if let rv = gate[key] {
                    guard let v = jsonDouble(rv) else { return nil }
                    gateMask |= UInt8(1 << bit)
                    gateVals.append(v)
                }
            }
        }
        if let rawDistress = e["distress"] {
            guard let d = rawDistress as? [String: Any], let encoded = try encodeDistress(d) else { return nil }
            present |= 1 << 9; distressBytes = encoded
        }
        if let raw = e["printZoom"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 1 << 10; printZoom = v
        }
        if let raw = e["scanZoom"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 1 << 11; scanZoom = v
        }

        var w = Writer()
        w.uvarint(present)
        if (present & ((1 << 2) | (1 << 4))) != 0 { w.u8(boolValues) }
        if (present & (1 << 0)) != 0 { w.u8(formatIdx) }
        if (present & (1 << 1)) != 0 { w.u8(frame35Idx) }
        if let v = apertureScale { try w.num(v) }
        if (present & (1 << 5)) != 0 { w.u8(perfIdx) }
        if (present & (1 << 6)) != 0 { w.u8(rollFrameIdx) }
        if (present & (1 << 7)) != 0 { w.u8(rollGateIdx) }
        if (present & (1 << 8)) != 0 {
            w.u8(gateMask)
            for v in gateVals { try w.num(v) }
        }
        if let d = distressBytes {
            w.uvarint(UInt64(d.count))
            w.bytes(d)
        }
        if let v = printZoom { try w.num(v) }
        if let v = scanZoom { try w.num(v) }
        return w.data
    }

    private static func encodeDateBack(_ db: [String: Any]) throws -> Data? {
        guard Set(db.keys).isSubset(of: dateBackKeys) else { return nil }
        var present: UInt64 = 0
        var boolValues: UInt8 = 0
        var styleIdx: UInt8 = 0
        var contentIdx: UInt8 = 0
        var phraseIdx: UInt8 = 0
        var dualArrIdx: UInt8 = 0
        var toneIdx: UInt8 = 0
        var cornerIdx: UInt8 = 0
        var verticalHoldIdx: UInt8 = 0
        var intensityVal: Double?
        var scaleVal: Double?
        var overrideDateStr: String?

        if let raw = db["enabled"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 0; if v { boolValues |= 1 }
        }
        if let raw = db["style"] {
            guard let s = raw as? String, let i = wireDateStyles.firstIndex(of: s) else { return nil }
            present |= 1 << 1; styleIdx = UInt8(i)
        }
        if let raw = db["content"] {
            guard let s = raw as? String, let i = wireDateContents.firstIndex(of: s) else { return nil }
            present |= 1 << 2; contentIdx = UInt8(i)
        }
        if let raw = db["autoboyPhrase"] {
            guard let s = raw as? String, let i = wireAutoboyPhrases.firstIndex(of: s) else { return nil }
            present |= 1 << 3; phraseIdx = UInt8(i)
        }
        if let raw = db["dualDateAndCaption"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 4; if v { boolValues |= 2 }
        }
        if let raw = db["dualArrangement"] {
            guard let s = raw as? String, let i = wireDualArrangements.firstIndex(of: s) else { return nil }
            present |= 1 << 5; dualArrIdx = UInt8(i)
        }
        if let raw = db["ledTone"] {
            guard let s = raw as? String, let i = wireLEDTones.firstIndex(of: s) else { return nil }
            present |= 1 << 6; toneIdx = UInt8(i)
        }
        if let raw = db["intensity"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 1 << 7; intensityVal = v
        }
        if let raw = db["scale"] {
            guard let v = jsonDouble(raw) else { return nil }
            present |= 1 << 8; scaleVal = v
        }
        if let raw = db["cameraFixedVerticalRotation"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 9; if v { boolValues |= 4 }
        }
        if let raw = db["corner"] {
            guard let s = raw as? String, let i = wireCorners.firstIndex(of: s) else { return nil }
            present |= 1 << 10; cornerIdx = UInt8(i)
        }
        if let raw = db["overrideDate"] {
            guard let s = raw as? String else { return nil }
            present |= 1 << 11; overrideDateStr = s
        }
        if let raw = db["randomPhrase"] {
            guard let v = jsonBool(raw) else { return nil }
            present |= 1 << 12; if v { boolValues |= 8 }
        }
        if let raw = db["verticalHold"] {
            guard let s = raw as? String, let i = wireVerticalHolds.firstIndex(of: s) else { return nil }
            present |= 1 << 13; verticalHoldIdx = UInt8(i)
        }

        var w = Writer()
        w.uvarint(present)
        if (present & ((1 << 0) | (1 << 4) | (1 << 9) | (1 << 12))) != 0 { w.u8(boolValues) }
        if (present & (1 << 1)) != 0 { w.u8(styleIdx) }
        if (present & (1 << 2)) != 0 { w.u8(contentIdx) }
        if (present & (1 << 3)) != 0 { w.u8(phraseIdx) }
        if (present & (1 << 5)) != 0 { w.u8(dualArrIdx) }
        if (present & (1 << 6)) != 0 { w.u8(toneIdx) }
        if let v = intensityVal { try w.num(v) }
        if let v = scaleVal { try w.num(v) }
        if (present & (1 << 10)) != 0 { w.u8(cornerIdx) }
        if (present & (1 << 13)) != 0 { w.u8(verticalHoldIdx) }
        if let s = overrideDateStr { w.str(s) }
        return w.data
    }

    private static func isFullImageRect(_ any: Any?) -> Bool {
        guard let outer = any as? [Any], outer.count == 2,
            let origin = outer[0] as? [Any], origin.count == 2,
            let size = outer[1] as? [Any], size.count == 2,
            let x = jsonDouble(origin[0]), let y = jsonDouble(origin[1]),
            let w = jsonDouble(size[0]), let h = jsonDouble(size[1])
        else { return false }
        return x == 0 && y == 0 && w == 1 && h == 1
    }

    private static func encodeCrop(_ c: [String: Any]) -> Data? {
        guard Set(c.keys) == ["aspect", "normalizedRect", "orientation"],
            let aspect = c["aspect"] as? String, let aIdx = wireCropAspects.firstIndex(of: aspect),
            let orient = c["orientation"] as? String, let oIdx = wireOrientations.firstIndex(of: orient),
            isFullImageRect(c["normalizedRect"])
        else { return nil }
        return Data([UInt8(aIdx), UInt8(oIdx)])
    }

    // MARK: Packing v2 Decoder

    private static func unpackV2(_ data: Data) throws -> [String: Any] {
        var r = Reader(data)
        let subVer = try r.u8()
        if subVer > wireSubVersion { throw Formula.Failure.newer }
        guard subVer == wireSubVersion else { throw Failure.notFormula }

        let headerFlags = try r.u8()
        let formatVal: Int = (headerFlags & 1) != 0 ? Int(try r.svarint()) : 1
        var createdVal: String?
        if (headerFlags & 2) != 0 {
            let delta = try r.svarint()
            createdVal = formatISO8601(timestampEpoch + delta)
        }
        if (headerFlags & 4) != 0 {
            let s = try r.str()
            createdVal = s.isEmpty ? nil : s
        }
        let noteVal = (headerFlags & 8) != 0 ? try r.str() : ""
        var lutsList: [[String: Any]] = []
        var lutIDs: [String] = []
        if (headerFlags & 16) != 0 {
            let count = try r.uvarint()
            guard count <= 64 else { throw Failure.notFormula }
            for _ in 0..<count {
                let idBytes = try r.slice(32)
                let idHex = bytesToHex(idBytes)
                let lutName = try r.str()
                let lutSize = Int(try r.uvarint())
                lutIDs.append(idHex)
                lutsList.append(["id": idHex, "name": lutName, "size": lutSize])
            }
        }
        let recipeVersion: Int = (headerFlags & 32) != 0 ? Int(try r.svarint()) : 5
        let upstreamRev: String?
        if (headerFlags & 64) != 0 {
            let s = try r.str()
            upstreamRev = s.isEmpty ? nil : s
        } else {
            upstreamRev = defaultUpstreamRevision
        }
        let idLowercase = (headerFlags & 128) != 0

        let uuidBytes = try r.slice(16)
        let idString = uuidString(from: uuidBytes, lowercase: idLowercase)
        let name = try r.str()

        let partsMask = try r.u8()
        var partsDict: [String: Any] = [:]
        if (partsMask & 1) != 0 {
            partsDict["look"] = (partsMask & 8) != 0 ? 2 : Int(try r.svarint())
        }
        if (partsMask & 2) != 0 {
            partsDict["exposure"] = (partsMask & 16) != 0 ? 2 : Int(try r.svarint())
        }
        if (partsMask & 4) != 0 {
            partsDict["darkroom"] = (partsMask & 32) != 0 ? 1 : Int(try r.svarint())
        }
        if (partsMask & 64) != 0 {
            let count = try r.uvarint()
            guard count <= 64 else { throw Failure.notFormula }
            for _ in 0..<count {
                let k = try r.str()
                let v = Int(try r.svarint())
                partsDict[k] = v
            }
        }

        // Canonical Formula.data() skeleton
        var firstSlot: [String: Any] = ["mix": 1.0]
        var secondSlot: [String: Any] = ["mix": 0.0]
        var lookDict: [String: Any] = [
            "enabled": true,
            "first": firstSlot,
            "mode": "spektrafilm",
            "second": secondSlot,
        ]
        var toneDict: [String: Any] = [
            "algorithm": 5,
            "contrast": 1.0,
            "exposureEV": 0.0,
            "highlights": 0.0,
            "monochrome": false,
            "pivot": 0.35,
            "shadows": 0.0,
        ]
        var sourceDict: [String: Any] = [
            "exposureEV": 0.0,
            "saturation": 1.0,
            "tint": 0.0,
            "warmth": 0.0,
        ]
        var numbersDict: [String: NSNumber] = [:]
        var flagsDict: [String: Bool] = [:]
        var choicesDict: [String: String] = [:]
        var recipeDict: [String: Any] = [
            "choices": choicesDict,
            "filmID": "kodak_portra_400",
            "flags": flagsDict,
            "look": lookDict,
            "mix": 1.0,
            "monochromeGrain": false,
            "numbers": numbersDict,
            "printID": "kodak_portra_endura",
            "scanFilm": false,
            "source": sourceDict,
            "tone": toneDict,
            "version": recipeVersion,
        ]
        if let rev = upstreamRev { recipeDict["upstreamRevision"] = rev }

        var rootDict: [String: Any] = [
            "format": formatVal,
            "id": idString,
            "luts": lutsList,
            "name": name,
            "note": noteVal,
            "parts": partsDict,
        ]
        if let created = createdVal { rootDict["created"] = created }

        var omittedKeys: [String] = []
        var topPassthrough: [String: Any]?
        var recipePassthrough: [String: Any]?

        // TLV section loop
        while r.remaining > 0 {
            let tag = try r.uvarint()
            let lenU64 = try r.uvarint()
            guard lenU64 <= UInt64(r.remaining), let len = Int(exactly: lenU64) else {
                throw Failure.notFormula
            }
            let payload = Data(try r.slice(len))
            var sr = Reader(payload)

            switch tag {
            case 1:
                let flags = try sr.uvarint()
                if (flags & 1) != 0 { lookDict["enabled"] = false }
                if (flags & 2) != 0 { lookDict["mode"] = "lut" }
                if (flags & 4) != 0 { recipeDict["scanFilm"] = true }
                if (flags & 8) != 0 { recipeDict["monochromeGrain"] = true }
                if (flags & 16) != 0 { recipeDict["mix"] = try sr.num() }
                if (flags & 32) != 0 { recipeDict["filmID"] = try readStockRef(&sr, table: wireFilms) }
                if (flags & 64) != 0 { recipeDict["printID"] = try readStockRef(&sr, table: wirePrints) }
                if (flags & 128) != 0 { firstSlot["id"] = try readLUTSlotRef(&sr, lutIDs: lutIDs) }
                if (flags & 256) != 0 { firstSlot["mix"] = try sr.num() }
                if (flags & 512) != 0 { secondSlot["id"] = try readLUTSlotRef(&sr, lutIDs: lutIDs) }
                if (flags & 1024) != 0 { secondSlot["mix"] = try sr.num() }
                if (flags & 2048) != 0 { lookDict["effectsStockID"] = try readStockRef(&sr, table: wireFilms) }
            case 2:
                let mask = try sr.uvarint()
                if (mask & 1) != 0 { toneDict["algorithm"] = Int(try sr.svarint()) }
                if (mask & 2) != 0 { toneDict["exposureEV"] = try sr.num() }
                if (mask & 4) != 0 { toneDict["contrast"] = try sr.num() }
                if (mask & 8) != 0 { toneDict["pivot"] = try sr.num() }
                if (mask & 16) != 0 { toneDict["shadows"] = try sr.num() }
                if (mask & 32) != 0 { toneDict["highlights"] = try sr.num() }
                if (mask & 64) != 0 { toneDict["monochrome"] = true }
                if (mask & 128) != 0 { sourceDict["exposureEV"] = try sr.num() }
                if (mask & 256) != 0 { sourceDict["warmth"] = try sr.num() }
                if (mask & 512) != 0 { sourceDict["tint"] = try sr.num() }
                if (mask & 1024) != 0 { sourceDict["saturation"] = try sr.num() }
                if (mask & 2048) != 0 { recipeDict["temperature"] = try sr.num() }
            case 3:
                let subMask = try sr.u8()
                if (subMask & 1) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    var prev = 0
                    for _ in 0..<count {
                        let delta = try sr.uvarint()
                        guard let d = Int(exactly: delta) else { throw Failure.notFormula }
                        let idx = prev + d
                        prev = idx
                        let val = try sr.num()
                        if idx >= 0 && idx < wireParameters.count {
                            numbersDict[wireParameters[idx]] = val
                        }
                    }
                }
                if (subMask & 2) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    for _ in 0..<count {
                        let k = try sr.str()
                        numbersDict[k] = try sr.num()
                    }
                }
                if (subMask & 4) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    for _ in 0..<count {
                        let packed = try sr.uvarint()
                        guard let idx = Int(exactly: packed >> 1) else { throw Failure.notFormula }
                        let val = (packed & 1) != 0
                        if idx >= 0 && idx < wireParameters.count {
                            flagsDict[wireParameters[idx]] = val
                        }
                    }
                }
                if (subMask & 8) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    for _ in 0..<count {
                        let k = try sr.str()
                        flagsDict[k] = (try sr.u8()) != 0
                    }
                }
                if (subMask & 16) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    for _ in 0..<count {
                        let idxU64 = try sr.uvarint()
                        let optU64 = try sr.uvarint()
                        if let idx = Int(exactly: idxU64), idx >= 0, idx < wireParameters.count,
                            let opts = wireChoices[wireParameters[idx]],
                            let opt = Int(exactly: optU64), opt >= 0, opt < opts.count
                        {
                            choicesDict[wireParameters[idx]] = opts[opt]
                        }
                    }
                }
                if (subMask & 32) != 0 {
                    let count = try sr.uvarint()
                    guard count <= 1024 else { throw Failure.notFormula }
                    for _ in 0..<count {
                        let k = try sr.str()
                        choicesDict[k] = try sr.str()
                    }
                }
            case 4:
                recipeDict["printLayout"] = try decodePrintLayout(&sr)
            case 5:
                let b = try sr.u8()
                let mIdx = Int(b & 1)
                let tIdx = Int(b >> 1)
                let mode = mIdx < wireEdgeModes.count ? wireEdgeModes[mIdx] : "unknown_\(mIdx)"
                let type = tIdx < wireEdgeTypes.count ? wireEdgeTypes[tIdx] : "unknown_\(tIdx)"
                recipeDict["filmEdgeSelection"] = ["manualType": type, "mode": mode]
            case 6:
                recipeDict["filmEdgeLayout"] = try decodeFilmEdgeLayout(&sr)
            case 7:
                recipeDict["distress"] = try decodeDistress(&sr)
            case 8:
                recipeDict["dateBack"] = try decodeDateBack(&sr)
            case 9:
                let aIdx = Int(try sr.u8())
                let oIdx = Int(try sr.u8())
                recipeDict["crop"] = [
                    "aspect": aIdx < wireCropAspects.count ? wireCropAspects[aIdx] : "unknown_\(aIdx)",
                    "normalizedRect": [[0, 0], [1, 1]],
                    "orientation": oIdx < wireOrientations.count ? wireOrientations[oIdx] : "unknown_\(oIdx)",
                ]
            case 125:
                let count = try sr.uvarint()
                guard count <= 64 else { throw Failure.notFormula }
                for _ in 0..<count { omittedKeys.append(try sr.str()) }
            case 126:
                guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
                    throw Failure.notFormula
                }
                topPassthrough = obj
            case 127:
                guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
                    throw Failure.notFormula
                }
                recipePassthrough = obj
            default:
                // Unknown future binary TLV section: skip cleanly for forward compatibility.
                continue
            }
        }

        // Apply omitted skeleton keys (if any) before merging passthroughs
        for item in omittedKeys {
            if item.hasPrefix("root:") {
                rootDict.removeValue(forKey: String(item.dropFirst(5)))
            } else if item.hasPrefix("recipe:") {
                recipeDict.removeValue(forKey: String(item.dropFirst(7)))
            } else if item.hasPrefix("look:") {
                lookDict.removeValue(forKey: String(item.dropFirst(5)))
            } else if item.hasPrefix("look.first:") {
                firstSlot.removeValue(forKey: String(item.dropFirst(11)))
            } else if item.hasPrefix("look.second:") {
                secondSlot.removeValue(forKey: String(item.dropFirst(12)))
            } else if item.hasPrefix("tone:") {
                toneDict.removeValue(forKey: String(item.dropFirst(5)))
            } else if item.hasPrefix("source:") {
                sourceDict.removeValue(forKey: String(item.dropFirst(7)))
            }
        }

        if lookDict["first"] != nil { lookDict["first"] = firstSlot }
        if lookDict["second"] != nil { lookDict["second"] = secondSlot }
        if recipeDict["look"] != nil { recipeDict["look"] = lookDict }
        if recipeDict["tone"] != nil { recipeDict["tone"] = toneDict }
        if recipeDict["source"] != nil { recipeDict["source"] = sourceDict }
        if recipeDict["numbers"] != nil { recipeDict["numbers"] = numbersDict }
        if recipeDict["flags"] != nil { recipeDict["flags"] = flagsDict }
        if recipeDict["choices"] != nil { recipeDict["choices"] = choicesDict }

        if let rp = recipePassthrough {
            for (k, v) in rp { recipeDict[k] = v }
        }
        rootDict["recipe"] = recipeDict
        if let tp = topPassthrough {
            for (k, v) in tp { rootDict[k] = v }
        }
        return rootDict
    }

    private static func readStockRef(_ r: inout Reader, table: [String]) throws -> String {
        let idx = try r.u8()
        if idx == 0xFF { return try r.str() }
        return Int(idx) < table.count ? table[Int(idx)] : "unknown_\(idx)"
    }

    private static func readLUTSlotRef(_ r: inout Reader, lutIDs: [String]) throws -> String {
        let idx = try r.u8()
        if idx == 0xFF { return try r.str() }
        let zero = Int(idx) - 1
        guard zero >= 0 && zero < lutIDs.count else { throw Failure.notFormula }
        return lutIDs[zero]
    }

    private static func decodePrintLayout(_ r: inout Reader) throws -> [String: Any] {
        let present = try r.u8()
        let packed = try r.u8()
        let paperIdx = Int(packed & 0x0F)
        let orientIdx = Int((packed >> 4) & 0x03)
        let fillVal = (packed & 64) != 0
        let handSetVal = (packed & 128) != 0
        var out: [String: Any] = [:]
        if (present & 1) != 0 {
            out["paper"] = paperIdx < wirePapers.count ? wirePapers[paperIdx] : "unknown_\(paperIdx)"
        }
        if (present & 2) != 0 {
            out["orientation"] = orientIdx < wireOrientations.count ? wireOrientations[orientIdx] : "unknown_\(orientIdx)"
        }
        if (present & 64) != 0 {
            let bIdx = Int(try r.u8())
            out["blade"] = bIdx < wireBlades.count ? wireBlades[bIdx] : "unknown_\(bIdx)"
        }
        if (present & 4) != 0 { out["margin"] = try r.num() }
        if (present & 8) != 0 { out["fill"] = fillVal }
        if (present & 16) != 0 { out["handSet"] = handSetVal }
        if (present & 32) != 0 { out["easelSeed"] = Int(try r.uvarint()) }
        return out
    }

    private static func decodeDistress(_ r: inout Reader) throws -> [String: Any] {
        let present = try r.uvarint()
        let boolValues: UInt8 = (present & ((1 << 8) | (1 << 20))) != 0 ? try r.u8() : 0
        var out: [String: Any] = [:]
        if (present & (1 << 0)) != 0 { out["revision"] = Int(try r.svarint()) }
        if (present & (1 << 1)) != 0 { out["seed"] = Int(try r.uvarint()) }
        if (present & (1 << 8)) != 0 { out["enlargerPrint"] = (boolValues & 1) != 0 }
        if (present & (1 << 11)) != 0 {
            let i = Int(try r.u8())
            out["leakKind"] = i < wireLeakKinds.count ? wireLeakKinds[i] : "unknown_\(i)"
        }
        if (present & (1 << 12)) != 0 {
            let i = Int(try r.u8())
            out["leakShape"] = i < wireLeakShapes.count ? wireLeakShapes[i] : "unknown_\(i)"
        }
        if (present & (1 << 20)) != 0 { out["scratchesInImage"] = (boolValues & 2) != 0 }
        let scalarOrder: [(String, UInt64)] = [
            ("amount", 1 << 2),
            ("tilt", 1 << 3),
            ("bulge", 1 << 4),
            ("holeVariation", 1 << 5),
            ("carrierRoughness", 1 << 6),
            ("carrierReflection", 1 << 7),
            ("edgeFog", 1 << 9),
            ("leak", 1 << 10),
            ("leakSize", 1 << 13),
            ("burnCoverage", 1 << 14),
            ("leakPosition", 1 << 15),
            ("burnTexture", 1 << 16),
            ("warmth", 1 << 17),
            ("dust", 1 << 18),
            ("scratches", 1 << 19),
        ]
        for (key, bit) in scalarOrder where (present & bit) != 0 {
            out[key] = try r.num()
        }
        return out
    }

    private static func decodeFilmEdgeLayout(_ r: inout Reader) throws -> [String: Any] {
        let present = try r.uvarint()
        let boolValues: UInt8 = (present & ((1 << 2) | (1 << 4))) != 0 ? try r.u8() : 0
        var out: [String: Any] = [:]
        if (present & (1 << 0)) != 0 {
            let i = Int(try r.u8())
            out["format"] = i < wireEdgeFormats.count ? wireEdgeFormats[i] : "unknown_\(i)"
        }
        if (present & (1 << 1)) != 0 {
            let i = Int(try r.u8())
            out["frame35"] = i < wireFrames35.count ? wireFrames35[i] : "unknown_\(i)"
        }
        if (present & (1 << 2)) != 0 { out["panoramaCropped"] = (boolValues & 1) != 0 }
        if (present & (1 << 3)) != 0 { out["apertureScale"] = try r.num() }
        if (present & (1 << 4)) != 0 { out["cinePerforations"] = (boolValues & 2) != 0 }
        if (present & (1 << 5)) != 0 {
            let i = Int(try r.u8())
            out["sourcePerforations"] = i < wireSourcePerforations.count ? wireSourcePerforations[i] : "unknown_\(i)"
        }
        if (present & (1 << 6)) != 0 {
            let i = Int(try r.u8())
            out["rollFrame"] = i < wireRollFrames.count ? wireRollFrames[i] : "unknown_\(i)"
        }
        if (present & (1 << 7)) != 0 {
            let i = Int(try r.u8())
            out["rollGate"] = i < wireRollGates.count ? wireRollGates[i] : "unknown_\(i)"
        }
        if (present & (1 << 8)) != 0 {
            let gateMask = try r.u8()
            var gate: [String: Any] = [:]
            let order = ["softness", "wear", "holderBlur", "holderDetail", "tilt", "bulge"]
            for (bit, key) in order.enumerated() where (gateMask & UInt8(1 << bit)) != 0 {
                gate[key] = try r.num()
            }
            out["gate"] = gate
        }
        if (present & (1 << 9)) != 0 {
            let lenU64 = try r.uvarint()
            guard lenU64 <= UInt64(r.remaining), let len = Int(exactly: lenU64) else { throw Failure.notFormula }
            var dr = Reader(Data(try r.slice(len)))
            out["distress"] = try decodeDistress(&dr)
        }
        if (present & (1 << 10)) != 0 { out["printZoom"] = try r.num() }
        if (present & (1 << 11)) != 0 { out["scanZoom"] = try r.num() }
        return out
    }

    private static func decodeDateBack(_ r: inout Reader) throws -> [String: Any] {
        let present = try r.uvarint()
        let boolValues: UInt8 = (present & ((1 << 0) | (1 << 4) | (1 << 9) | (1 << 12))) != 0 ? try r.u8() : 0
        var out: [String: Any] = [:]
        if (present & (1 << 0)) != 0 { out["enabled"] = (boolValues & 1) != 0 }
        if (present & (1 << 1)) != 0 {
            let i = Int(try r.u8())
            out["style"] = i < wireDateStyles.count ? wireDateStyles[i] : "unknown_\(i)"
        }
        if (present & (1 << 2)) != 0 {
            let i = Int(try r.u8())
            out["content"] = i < wireDateContents.count ? wireDateContents[i] : "unknown_\(i)"
        }
        if (present & (1 << 3)) != 0 {
            let i = Int(try r.u8())
            out["autoboyPhrase"] = i < wireAutoboyPhrases.count ? wireAutoboyPhrases[i] : "unknown_\(i)"
        }
        if (present & (1 << 4)) != 0 { out["dualDateAndCaption"] = (boolValues & 2) != 0 }
        if (present & (1 << 5)) != 0 {
            let i = Int(try r.u8())
            out["dualArrangement"] = i < wireDualArrangements.count ? wireDualArrangements[i] : "unknown_\(i)"
        }
        if (present & (1 << 6)) != 0 {
            let i = Int(try r.u8())
            out["ledTone"] = i < wireLEDTones.count ? wireLEDTones[i] : "unknown_\(i)"
        }
        if (present & (1 << 7)) != 0 { out["intensity"] = try r.num() }
        if (present & (1 << 8)) != 0 { out["scale"] = try r.num() }
        if (present & (1 << 9)) != 0 { out["cameraFixedVerticalRotation"] = (boolValues & 4) != 0 }
        if (present & (1 << 10)) != 0 {
            let i = Int(try r.u8())
            out["corner"] = i < wireCorners.count ? wireCorners[i] : "unknown_\(i)"
        }
        if (present & (1 << 12)) != 0 { out["randomPhrase"] = (boolValues & 8) != 0 }
        if (present & (1 << 13)) != 0 {
            let i = Int(try r.u8())
            out["verticalHold"] = i < wireVerticalHolds.count ? wireVerticalHolds[i] : "unknown_\(i)"
        }
        if (present & (1 << 11)) != 0 { out["overrideDate"] = try r.str() }
        return out
    }
}
