import CoreText
import SwiftUI

/// Bundled open-source Inter variable font (SIL OFL 1.1) with optical sizing and OpenType
/// tabular numerals (`tnum`), falling back natively to PingFang SC for CJK glyphs on iOS.
enum FormulaCardFont {
    private static let registered: Bool = {
        if let url = Bundle.main.url(forResource: "Inter-VF", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    static var isInterAvailable: Bool {
        _ = registered
        let desc = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: "Inter"] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(desc, 14, nil)
        return (CTFontCopyFamilyName(font) as String) == "Inter"
    }

    static func inter(size: CGFloat, weight: CGFloat, opsz: CGFloat = 14, tabular: Bool = false) -> Font {
        _ = registered
        let variations: [NSNumber: NSNumber] = [
            NSNumber(value: 0x77676874 as UInt32): NSNumber(value: Double(weight)),  // 'wght'
            NSNumber(value: 0x6F70737A as UInt32): NSNumber(value: Double(opsz)),    // 'opsz'
        ]
        var attrs: [CFString: Any] = [
            kCTFontFamilyNameAttribute: "Inter",
            kCTFontVariationAttribute: variations,
        ]
        if tabular {
            attrs[kCTFontFeatureSettingsAttribute] = [
                [
                    kCTFontOpenTypeFeatureTag: "tnum",
                    kCTFontOpenTypeFeatureValue: 1,
                ]
            ]
        }
        let descriptor = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        let ctFont = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        if (CTFontCopyFamilyName(ctFont) as String) == "Inter" {
            return Font(ctFont)
        }
        let fallbackWeight: Font.Weight = weight >= 600 ? .semibold : (weight >= 500 ? .medium : .regular)
        let fallback = Font.system(size: size, weight: fallbackWeight)
        return tabular ? fallback.monospacedDigit() : fallback
    }
}

/// The formula as a card: its name, the process in plain words and a code that carries the
/// whole formula. It is an ordinary picture, so it survives every app that strips metadata,
/// and anyone can read the process without SpektraCam.
///
/// The card is drawn at one fixed size in fixed colours: it must come out the same whatever
/// the phone's appearance or text size.
struct FormulaCard: View {
    static let size = CGSize(width: 360, height: 450)
    static let exportScale: CGFloat = 3
    static let margin: CGFloat = 20
    static let photoHeight: CGFloat = 164
    /// Room for the unboxed code: 4 px/module up to `FormulaCode.coarseSide` (93), 3 px/module up to `maxSide` (125).
    static let codeSide: CGFloat = 126

    let name: String
    let note: String
    let process: FormulaProcess
    let code: FormulaCode?
    var photo: UIImage? = nil

    static let paper = Color(red: 247 / 255.0, green: 246 / 255.0, blue: 241 / 255.0)
    static let ink = Color(red: 20 / 255.0, green: 20 / 255.0, blue: 19 / 255.0)
    static let mutedInk = Color(red: 112 / 255.0, green: 109 / 255.0, blue: 102 / 255.0)
    private static var primaryRule: Color { ink.opacity(0.88) }
    private static var rowHairline: Color { ink.opacity(0.11) }

    private enum Line: Identifiable {
        case title(String)
        case row(String, FormulaProcess.Row)
        case more(Int)
        var id: String {
            switch self {
            case .title(let title): "title." + title
            case .row(let stage, let row): stage + "." + row.id
            case .more: "more"
            }
        }
    }
    /// The process as lines that fit; what does not fit is counted, and is in the code.
    private var lines: [Line] {
        let budget = photo == nil ? 17 : (note.isEmpty ? 9 : 8)
        var all: [Line] = []
        for stage in process.stages {
            all.append(.title(stage.title))
            all += stage.rows.map { .row(stage.id.rawValue, $0) }
        }
        guard all.count > budget else { return all }
        var kept = Array(all.prefix(budget - 1))
        if case .title = kept.last { kept.removeLast() }
        let shown = kept.filter { if case .row = $0 { true } else { false } }.count
        return kept + [.more(process.rowCount - shown)]
    }

    var body: some View {
        let liveWidth = Self.size.width - 2 * Self.margin
        let shownLines = lines
        VStack(alignment: .leading, spacing: 0) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: liveWidth, height: Self.photoHeight).clipped().padding(.bottom, 10)
            }
            Text(String(localized: "formula.card.kicker", defaultValue: "Formula"))
                .font(FormulaCardFont.inter(size: 8.5, weight: 500, opsz: 14))
                .foregroundStyle(Self.mutedInk)
            Text(name)
                .font(FormulaCardFont.inter(size: 21, weight: 600, opsz: 28))
                .tracking(-0.4)
                .foregroundStyle(Self.ink)
                .lineLimit(photo == nil ? 2 : 1)
                .minimumScaleFactor(0.6)
                .padding(.top, 2)
            if !note.isEmpty {
                Text(note)
                    .font(FormulaCardFont.inter(size: 9.8, weight: 400, opsz: 14))
                    .foregroundStyle(Self.mutedInk)
                    .lineSpacing(1.5)
                    .lineLimit(2)
                    .padding(.top, 3)
            }
            Rectangle()
                .fill(Self.primaryRule)
                .frame(height: 2.0 / Self.exportScale)
                .padding(.top, photo == nil ? 9 : 8)
                .padding(.bottom, 4)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shownLines.enumerated()), id: \.element.id) { index, line in
                        switch line {
                        case .title(let title):
                            Text(title)
                                .font(FormulaCardFont.inter(size: 8.5, weight: 600, opsz: 14))
                                .foregroundStyle(Self.ink)
                                .padding(.top, index == 0 ? 2 : 6)
                                .padding(.bottom, 2)
                        case .row(_, let row):
                            VStack(spacing: 0) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(row.label)
                                        .font(FormulaCardFont.inter(size: 10.3, weight: 400, opsz: 14))
                                        .foregroundStyle(Self.mutedInk)
                                        .layoutPriority(1)
                                    Spacer(minLength: 4)
                                    Text(row.value)
                                        .font(FormulaCardFont.inter(size: 10.3, weight: 500, opsz: 14, tabular: true))
                                        .foregroundStyle(Self.ink)
                                        .multilineTextAlignment(.trailing)
                                }
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(height: 16)
                                Rectangle()
                                    .fill(Self.rowHairline)
                                    .frame(height: 1.0 / Self.exportScale)
                            }
                        case .more(let count):
                            Text(
                                String(
                                    localized: "formula.card.more",
                                    defaultValue: "+ \(count) more, all in the code")
                            )
                            .font(FormulaCardFont.inter(size: 8.5, weight: 400, opsz: 14))
                            .foregroundStyle(Self.mutedInk)
                            .padding(.top, 3)
                            .frame(height: 14)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let code {
                        FormulaCodeView(code: code, pixelScale: Self.exportScale)
                            .foregroundStyle(Self.ink)
                            .frame(width: Self.codeSide, height: Self.codeSide)
                            .padding(.bottom, 9.2)
                    }
                }
                .frame(width: Self.codeSide)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(maxHeight: .infinity)
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                Text(verbatim: "SpektraCam")
                    .font(FormulaCardFont.inter(size: 8.4, weight: 500, opsz: 14))
                    .foregroundStyle(Self.mutedInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(
                    code != nil
                        ? String(localized: "formula.card.scan", defaultValue: "Scan to get this formula")
                        : String(
                            localized: "formula.card.no_code",
                            defaultValue: "Too detailed for a code. Ask for the formula file.")
                )
                .font(FormulaCardFont.inter(size: 8.0, weight: 400, opsz: 14))
                .foregroundStyle(Self.mutedInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.codeSide)
            }
        }
        .padding(Self.margin)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .foregroundStyle(Self.ink)
        .background(Self.paper)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.medium)
    }

    /// The card as a picture, 1080 × 1350.
    @MainActor func image() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = Self.exportScale
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// Make a formula's card: choose a photo to show the look on, or none, then share the picture.
struct FormulaCardSheet: View {
    let library: PhotoLibrary
    let formula: Formula
    @Environment(\.dismiss) private var dismiss
    @State private var photoID: UUID?
    @State private var photo: UIImage?
    @State private var working = false
    @State private var file: URL?
    @State private var failure: String?
    @State private var showAllPhotos = false
    /// The formula's code, made once; nil inside when the formula is too large for one.
    @State private var code: FormulaCode??
    /// The newest photos, as candidates to show the look on, plus the active pick if older.
    private var candidates: [LibraryPhoto] {
        let recent = Array(library.photos.suffix(12).reversed())
        if let photoID, !recent.contains(where: { $0.id == photoID }), let chosen = library.photo(photoID) {
            return [chosen] + recent
        }
        return recent
    }

    var body: some View {
        let card = FormulaCard(
            name: formula.name, note: formula.note, process: FormulaProcess(formula, luts: library.luts),
            code: code ?? nil, photo: photo)
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    card.opacity(code == nil ? 0 : 1)
                        .clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                        .overlay { if working || code == nil { ProgressView().controlSize(.large) } }
                        .accessibilityElement(children: .ignore).accessibilityLabel(formula.name)
                        .accessibilityIdentifier("formula.card")
                    if !candidates.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(String(localized: "formula.card.photo", defaultValue: "Photo"))
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Spacer()
                                Button(String(localized: "formula.card.all_photos", defaultValue: "All Photos…")) {
                                    showAllPhotos = true
                                }
                                .font(.caption.weight(.medium))
                                .accessibilityIdentifier("formula.card.allPhotos")
                            }
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    choice(nil) {
                                        Color(uiColor: .secondarySystemBackground).overlay {
                                            Image(systemName: "nosign").foregroundStyle(.secondary)
                                        }
                                    }
                                    .accessibilityLabel(String(localized: "formula.card.no_photo", defaultValue: "No photo"))
                                    .accessibilityIdentifier("formula.card.photo.none")
                                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                                        choice(candidate.id) {
                                            PhotoThumbnail(
                                                photo: library.preview(candidate, applying: formula) ?? candidate,
                                                images: library.images,
                                                showsBadges: false,
                                                bypassesPause: true)
                                        }
                                        .accessibilityLabel(candidate.filename)
                                        .accessibilityIdentifier("formula.card.photo.\(index)")
                                    }
                                }
                                .padding(.horizontal, 2).padding(.vertical, 3)
                            }
                            .scrollIndicators(.hidden)
                        }
                        .frame(width: FormulaCard.size.width, alignment: .leading)
                    }
                }
                .padding(.vertical, 16).frame(maxWidth: .infinity)
            }
            .navigationTitle(String(localized: "formula.card.title", defaultValue: "Formula Card"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close", defaultValue: "Close"), systemImage: "xmark") {
                        dismiss()
                    }
                    .labelStyle(.iconOnly).accessibilityIdentifier("formula.card.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let file {
                        ShareLink(item: file, preview: SharePreview(formula.name, image: Image(systemName: "flask"))) {
                            Label(String(localized: "export.share", defaultValue: "Share"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("formula.card.share")
                    } else {
                        ProgressView()
                    }
                }
            }
            .task(id: photoID) { await prepare() }
            .sheet(isPresented: $showAllPhotos) {
                FormulaCardPhotoPickerSheet(library: library, formula: formula, selection: $photoID)
            }
            .failureAlert(String(localized: "formula.card.title", defaultValue: "Formula Card"), message: $failure)
        }
    }
    private func choice(_ id: UUID?, @ViewBuilder label: () -> some View) -> some View {
        Button {
            photoID = id
        } label: {
            label().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 6))
                .overlay {
                    if photoID == id {
                        RoundedRectangle(cornerRadius: 7).inset(by: -2.5).strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain).accessibilityAddTraits(photoID == id ? .isSelected : [])
    }
    /// Develop the chosen photo with the formula, then write the card where the share sheet reads it.
    private func prepare() async {
        file = nil
        if code == nil {
            code = .some(
                (try? library.formulae.linkSourceData(for: formula))
                    .flatMap { try? FormulaLink.url(for: $0) }
                    .flatMap { FormulaCode($0.absoluteString) })
        }
        var picture: UIImage?
        if let photoID, let chosen = library.photo(photoID) {
            working = true
            defer { working = false }
            do {
                guard let preview = library.preview(chosen, applying: formula) else {
                    throw LibraryFiles.Failure.image
                }
                picture = UIImage(cgImage: try await library.images.unpausedImage(preview, thumbnail: false))
            } catch {
                if Task.isCancelled { return }
                failure = error.localizedDescription
            }
            if Task.isCancelled { return }
        }
        photo = picture
        let card = FormulaCard(
            name: formula.name, note: formula.note, process: FormulaProcess(formula, luts: library.luts),
            code: code ?? nil, photo: picture)
        guard let data = card.image()?.pngData() else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "FormulaCard-" + formula.id.uuidString, isDirectory: true)
        let safe = String(formula.name.map { "/:\\".contains($0) ? "-" : $0 })
        let url = folder.appendingPathComponent(safe).appendingPathExtension("png")
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            file = url
        } catch { failure = error.localizedDescription }
    }
}

/// Grid picker showing every photo in the library with this formula previewed.
private struct FormulaCardPhotoPickerSheet: View {
    let library: PhotoLibrary
    let formula: Formula
    @Binding var selection: UUID?
    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    tile(id: nil) {
                        Color(uiColor: .secondarySystemBackground).overlay {
                            Image(systemName: "nosign").font(.title3).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel(String(localized: "formula.card.no_photo", defaultValue: "No photo"))
                    .accessibilityIdentifier("formula.card.picker.none")

                    ForEach(Array(library.photos.reversed())) { item in
                        tile(id: item.id) {
                            PhotoThumbnail(
                                photo: library.preview(item, applying: formula) ?? item,
                                images: library.images,
                                showsBadges: false,
                                bypassesPause: true)
                        }
                        .accessibilityLabel(item.filename)
                    }
                }
                .padding(.top, 2)
            }
            .navigationTitle(String(localized: "formula.card.photo", defaultValue: "Photo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDismissButton { dismiss() }
                }
            }
        }
    }

    private func tile(id: UUID?, @ViewBuilder content: () -> some View) -> some View {
        let selected = selection == id
        return Button {
            selection = id
            dismiss()
        } label: {
            content()
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if selected {
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2.5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.onAccent, Color.accentColor)
                            .shadow(radius: 2)
                            .padding(6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
