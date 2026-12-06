import SwiftUI
import UIKit

/// A feature-local workspace; the owning editor retains the session, history and export lifecycle.
struct DarkroomView: View {
    let image: UIImage
    /// Stacked puts the controls under the print; side by side puts them in a column beside it.
    var workspace = WorkspaceLayout.stacked
    var outerMargin: CGFloat = 16
    var systemVerticalBar = false
    @Binding var layout: PrintLayout?
    @Binding var edge: FilmEdgeLayout?
    @Binding var edgeSelection: FilmEdgeSelection?
    var cleanDistress: Binding<FilmEdgeDistress?> = .constant(nil)
    var dateBack: Binding<DateBackConfig?> = .constant(nil)
    var captureDate: Date? = nil
    var metadata: PhotoMetadata? = nil
    var renderedEdge: FilmEdgeLayout? = nil
    var resolvedType: FilmEdgeType = .negativePrint
    var adjustCrop: () -> Void = {}
    var matchPaperCrop: () -> Void = {}
    var selectedTab: Binding<Tab?>? = nil
    var printSourceSize: CGSize? = nil
    var imageReady = true
    var imageSubRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var canvasFill: Color? = nil
    var canvasFillRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onEdgeEditingChanged: (Bool) -> Void = { _ in }
    var onDateEditingChanged: (Bool) -> Void = { _ in }
    var onDiscreteLayoutChange: ((PrintLayout?) -> Void)? = nil
    var onDiscreteEdgeChange: ((FilmEdgeLayout?) -> Void)? = nil
    var onDiscreteCleanDistressChange: ((FilmEdgeDistress?) -> Void)? = nil
    var onDiscreteDateBackChange: ((DateBackConfig?) -> Void)? = nil
    var onSwitchPresentation: ((Bool) -> Void)? = nil
    var onDistressEdited: ((FilmEdgeDistress?) -> Void)? = nil
    /// Full-resolution pixels for the loupe, when the workspace has rendered them.
    var loupeImage: UIImage? = nil
    var loupeRefining = false
    var loupeWidth: CGFloat? = nil
    var loupePatch: PhotoRenderer.Detail? = nil
    var onLoupeInspect: ((CGRect) -> Void)? = nil
    @Binding var showLoupe: Bool
    var loupeAnchor: Binding<CGPoint?>? = nil
    @State private var fallbackLoupeAnchor: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("darkroom.light.on") private var tableLit = true
    @State private var expanded = false
    @State private var fallbackTab: Tab = .cleanPrint
    enum Tab: String { case cleanPrint, filmEdge, distress, date }
    private var activeTab: Tab { selectedTab?.wrappedValue ?? fallbackTab }
    private func setTab(_ next: Tab) {
        fallbackTab = next
        selectedTab?.wrappedValue = next
    }
    private var resolvedLoupeAnchor: Binding<CGPoint?> { loupeAnchor ?? $fallbackLoupeAnchor }
    /// A film-edge enlarger print starts on 5 × 7; anything else starts as the photo itself.
    private var current: PrintLayout {
        if let layout { return layout }
        if case .enlarger = content { return .enlargerDefault }
        return PrintLayout()
    }
    private var sourceSize: CGSize { printSourceSize ?? image.size }
    private var isEnlargerPrint: Bool {
        guard edge != nil, let activeEdge = renderedEdge ?? edge else { return false }
        return activeEdge.distress.enlargerPrint || (renderedEdge == nil && resolvedType == .negativePrint)
    }
    /// What is on the sheet: the picture, or a film-edge canvas with or without its own easel.
    private var content: PrintGeometry.Content {
        guard edge != nil, let activeEdge = renderedEdge ?? edge else { return .picture }
        return isEnlargerPrint ? .enlarger(frame: activeEdge.easelFrame(canvas: sourceSize)) : .scan
    }

    private static let lightBoxPaperInset: CGFloat = 13

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LightTableBackdrop(lit: tableLit)
                Group {
                    if workspace == .sideBySide {
                        let topInset: CGFloat = systemVerticalBar ? 10 : WorkspaceGrid.topOverlayOffset
                        HStack(spacing: WorkspaceGrid.columnSpacing) {
                            preview(
                                paperInsets: EdgeInsets(
                                    top: Self.lightBoxPaperInset,
                                    leading: Self.lightBoxPaperInset,
                                    bottom: Self.lightBoxPaperInset,
                                    trailing: 2),
                                controlInsets: EdgeInsets(
                                    top: topInset,
                                    leading: outerMargin,
                                    bottom: WorkspaceGrid.sideBySideBottomGap,
                                    trailing: 0))
                            inspector(height: nil)
                                .frame(width: WorkspaceLayout.panelWidth(in: proxy.size.width))
                                .padding(.top, topInset)
                                .padding(.bottom, WorkspaceGrid.sideBySideBottomGap)
                                .padding(.trailing, systemVerticalBar ? outerMargin : 0)
                        }
                    } else {
                        let collapsedHeight = min(202, max(160, proxy.size.height * 0.42))
                        let expandedHeight = min(400, max(collapsedHeight, proxy.size.height - 156))
                        let collapsedReserve = 36 + 8 + collapsedHeight + 14
                        ZStack(alignment: .bottom) {
                            preview(
                                paperInsets: EdgeInsets(
                                    top: Self.lightBoxPaperInset,
                                    leading: Self.lightBoxPaperInset,
                                    bottom: collapsedReserve,
                                    trailing: Self.lightBoxPaperInset),
                                controlInsets: EdgeInsets(
                                    top: 12,
                                    leading: outerMargin,
                                    bottom: collapsedReserve,
                                    trailing: outerMargin))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { expanded = false }
                                }
                                .allowsHitTesting(expanded)
                                .accessibilityHidden(true)
                            inspector(height: expanded ? expandedHeight : collapsedHeight)
                                .padding(.horizontal, outerMargin)
                                .padding(.bottom, WorkspaceGrid.stackedBottomGap)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if let saved = selectedTab?.wrappedValue {
                if saved == .filmEdge && edge == nil {
                    setTab(.cleanPrint)
                } else if saved == .cleanPrint && edge != nil {
                    setTab(.filmEdge)
                } else {
                    setTab(saved)
                }
            } else {
                setTab(edge != nil ? .filmEdge : .cleanPrint)
            }
        }
        .onChange(of: edge != nil) { oldHasEdge, hasEdge in
            if oldHasEdge && !hasEdge && cleanDistress.wrappedValue == nil && activeTab != .date {
                setTab(.cleanPrint)
            } else if activeTab != .distress && activeTab != .date {
                setTab(hasEdge ? .filmEdge : .cleanPrint)
            }
        }
        .onDisappear {
            onEditingChanged(false)
            onEdgeEditingChanged(false)
            onDateEditingChanged(false)
        }
    }

    private func preview(paperInsets: EdgeInsets, controlInsets: EdgeInsets) -> some View {
        PrintPreview(image: imageReady ? image : nil, imageSize: sourceSize, layout: current, content: content,
                     paperInsets: paperInsets,
                     imageSubRect: imageSubRect, canvasFill: canvasFill, canvasFillRect: canvasFillRect,
                     paperColor: (isEnlargerPrint && imageReady && canvasFill == nil) ? PaperTone.color(of: image) : .white,
                     loupeImage: loupeImage, loupeRefining: loupeRefining, loupeWidth: loupeWidth,
                     loupePatch: loupePatch, onLoupeInspect: onLoupeInspect,
                     showLoupe: showLoupe, tableLit: tableLit, loupeAnchor: resolvedLoupeAnchor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                LightTableSwitch(lit: $tableLit)
                    .padding(.leading, controlInsets.leading)
                    .padding(.bottom, controlInsets.bottom)
            }
            .overlay(alignment: .topLeading) {
                Button(showLoupe ? String(localized: "darkroom.hide_loupe", defaultValue: "Hide loupe")
                                 : String(localized: "darkroom.show_loupe", defaultValue: "Show loupe"),
                       systemImage: "magnifyingglass") {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                        showLoupe.toggle()
                    }
                }
                .photoActionStyle(selected: showLoupe)
                .accessibilityAddTraits(showLoupe ? .isSelected : [])
                .accessibilityIdentifier("darkroom.loupe.toggle")
                .padding(.leading, controlInsets.leading)
                .padding(.top, controlInsets.top)
            }
    }

    /// `height` is nil when the controls fill their column and have nothing to expand into.
    private func inspector(height: CGFloat?) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                PanelTabs(
                    options: [
                        (Tab.cleanPrint, String(localized: "darkroom.clean_print", defaultValue: "Clean print")),
                        (.filmEdge, String(localized: "darkroom.film_edge", defaultValue: "Film edge")),
                        (.distress, String(localized: "darkroom.distress", defaultValue: "Distress")),
                        (.date, String(localized: "darkroom.date", defaultValue: "Date")),
                    ],
                    selection: Binding(
                        get: { activeTab },
                        set: { next in
                            setTab(next)
                            switch next {
                            case .cleanPrint:
                                if edge != nil {
                                    if let onSwitchPresentation { onSwitchPresentation(false) } else { edge = nil }
                                }
                            case .filmEdge:
                                if edge == nil {
                                    if let onSwitchPresentation { onSwitchPresentation(true) } else { edge = FilmEdgeLayout.newDefault() }
                                }
                            case .distress, .date:
                                break
                            }
                        }),
                    prefix: "darkroom.")
                if height != nil { PanelExpansionButton(expanded: $expanded, identifier: "darkroom.expand") }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch activeTab {
                    case .cleanPrint:
                        paperControls
                        cleanPrintFramingRow
                        if showsEasel { easelControls }
                    case .filmEdge:
                        edgeControls
                        paperControls
                        if showsEasel { easelControls }
                    case .distress:
                        distressControls
                    case .date:
                        dateBackControls
                    }
                }
                .font(.footnote)
                .padding(.horizontal, WorkspaceGrid.panelHorizontalPadding)
                .padding(.vertical, WorkspaceGrid.panelVerticalPadding)
            }
            .accessibilityIdentifier("darkroom.controls")
            .frame(maxWidth: .infinity, maxHeight: height == nil ? .infinity : nil, alignment: .top)
            .frame(height: height, alignment: .top)
            .clipped()
            .adaptiveGlassRect(cornerRadius: WorkspaceGrid.inspectorCornerRadius)
        }
    }

    private enum FormatChoice: String { case film35, roll120 }
    /// Auto, or one of the film-edge types (by raw value).
    private struct EdgeChoice: RawRepresentable, Hashable {
        let rawValue: String
        static let auto = EdgeChoice(rawValue: "auto")
    }
    private var fallbackEdge: FilmEdgeLayout { FilmEdgeLayout.previewFallback }
    private var formatChoice: FormatChoice {
        guard let edge else { return .film35 }
        return edge.format == .roll120 ? .roll120 : .film35
    }
    /// Change the film edge, starting from the default when there is none yet.
    private func setEdge(_ change: (inout FilmEdgeLayout) -> Void) {
        var next = edge ?? FilmEdgeLayout.newDefault()
        change(&next)
        edge = next
    }
    private func setDiscreteEdge(_ change: (inout FilmEdgeLayout) -> Void) {
        var next = edge ?? FilmEdgeLayout.newDefault()
        change(&next)
        if let onDiscreteEdgeChange { onDiscreteEdgeChange(next) } else { edge = next }
    }
    private func edgeBinding<Value>(_ path: WritableKeyPath<FilmEdgeLayout, Value>) -> Binding<Value> {
        Binding(get: { (edge ?? fallbackEdge)[keyPath: path] }, set: { value in setEdge { $0[keyPath: path] = value } })
    }
    /// A zoom stored as a fraction and shown as a percentage, kept inside its range.
    private func percentBinding(_ path: WritableKeyPath<FilmEdgeLayout, Double>, in range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { (edge ?? fallbackEdge)[keyPath: path] * 100 }, set: { value in
            setEdge { $0[keyPath: path] = min(max(value / 100, range.lowerBound), range.upperBound) }
        })
    }
    private var edgeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            // One row: Auto follows Develop; a type pins the edge. Auto keeps the last pinned type.
            PanelTabs(
                options: [(EdgeChoice.auto, String(localized: "common.auto", defaultValue: "Auto"))]
                    + FilmEdgeType.allCases.map { (EdgeChoice(rawValue: $0.rawValue), $0.title) },
                selection: Binding(get: {
                    let current = edgeSelection ?? FilmEdgeSelection()
                    return current.mode == .automatic ? .auto : EdgeChoice(rawValue: current.manualType.rawValue)
                }, set: { choice in
                    var next = edgeSelection ?? FilmEdgeSelection()
                    if let type = FilmEdgeType(rawValue: choice.rawValue) {
                        next.mode = .manual
                        next.manualType = type
                    } else {
                        next.mode = .automatic
                    }
                    edgeSelection = next
                }),
                prefix: "darkroom.edge.type.",
                surface: .inPanel)
            if (edgeSelection ?? FilmEdgeSelection()).mode == .automatic {
                LabeledContent(String(localized: "darkroom.edge.from_develop", defaultValue: "From Develop"), value: resolvedType.title)
                    .font(.caption).accessibilityIdentifier("darkroom.edge.resolved")
            }
            PanelTabs(
                options: [(FormatChoice.film35, "35 mm"), (.roll120, "120")],
                selection: Binding(get: { formatChoice }, set: { choice in
                    setEdge { $0.setFormat(choice == .roll120 ? .roll120 : .film35) }
                }),
                prefix: "darkroom.edge.format.",
                surface: .inPanel)
            if (edge ?? fallbackEdge).format == .film35 {
                PanelTabs(
                    options: FilmEdgeLayout.Frame35.allCases.map { ($0, $0.title) },
                    selection: Binding(
                        get: { (edge ?? fallbackEdge).frame35 },
                        set: { frame in setEdge { $0.setFrame35(frame) } }),
                    prefix: "darkroom.edge.frame35.",
                    surface: .inPanel)
                if (edge ?? fallbackEdge).frame35 == .panorama {
                    AdaptiveToggle(
                        String(localized: "darkroom.frame35.crop_panorama", defaultValue: "Crop panorama bars"),
                        isOn: Binding(
                            get: { (edge ?? fallbackEdge).panoramaCropped },
                            set: { cropped in setDiscreteEdge { $0.panoramaCropped = cropped } }
                        )
                    )
                    .accessibilityIdentifier("darkroom.edge.cropPanorama")
                }
                PanelTabs(
                    options: [
                        (.auto, String(localized: "common.auto", defaultValue: "Auto")),
                        (.stillKS, String(localized: "darkroom.perforations.still", defaultValue: "35 mm still (KS)")),
                        (.cineBH, String(localized: "darkroom.perforations.cine", defaultValue: "35 mm cine (BH)")),
                    ],
                    selection: edgeBinding(\.sourcePerforations),
                    prefix: "darkroom.edge.perforations.",
                    surface: .inPanel)
            }
            if edge?.format == .roll120 {
                PanelTabs(
                    options: FilmEdgeLayout.RollFrame.allCases.map { ($0, $0.title) },
                    selection: edgeBinding(\.rollFrame),
                    prefix: "darkroom.edge.frame.",
                    surface: .inPanel)
                PanelTabs(
                    options: FilmEdgeLayout.RollGate.allCases.map { ($0, $0.title) },
                    selection: edgeBinding(\.rollGate),
                    prefix: "darkroom.edge.body.",
                    surface: .inPanel)
            }
            ViewThatFits(in: .horizontal) {
                HStack { gateSize; Spacer(); cropButton }
                VStack(alignment: .leading, spacing: 6) { gateSize; cropButton }
            }
            Divider().padding(.vertical, 4)
            gateControls
            if resolvedType == .negativePrint { zoomControl } else { scanZoomControl }
            Divider().padding(.vertical, 4)
            handlingControls
            Divider().padding(.vertical, 4)
        }
    }

    // MARK: Gate — the camera and holder. Fixed per setup, remembered for the next edit.
    private var dateConfig: DateBackConfig { dateBack.wrappedValue ?? DateBackConfig() }
    private func setDateBack(_ change: (inout DateBackConfig) -> Void) {
        var next = dateConfig
        change(&next)
        let stored: DateBackConfig? = next.enabled ? next : nil
        dateBack.wrappedValue = stored
    }
    private func setDiscreteDateBack(_ change: (inout DateBackConfig) -> Void) {
        var next = dateConfig
        change(&next)
        let stored: DateBackConfig? = next.enabled ? next : nil
        if let onDiscreteDateBackChange {
            onDiscreteDateBackChange(stored)
        } else {
            dateBack.wrappedValue = stored
        }
    }
    private var dateBackControls: some View {
        let cfg = dateConfig
        let styles = cfg.resolvedStylesAvailable(for: edge)
        let activeStyle = styles.contains(cfg.style) ? cfg.style : cfg.resolvedStyle
        let activeKind = cfg.imprintKind
        let showsDateFormat = activeStyle.isRebate || activeKind == .date || activeKind == .dateAndCaption
        let showsCaption = !activeStyle.isRebate && (activeKind == .caption || activeKind == .dateAndCaption)
        let showsCustomDate = cfg.content.isDateFormat || activeKind == .dateAndCaption
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveToggle(
                String(localized: "darkroom.date.enable", defaultValue: "Date & Data Back"),
                isOn: Binding(
                    get: { cfg.enabled },
                    set: { enabled in setDiscreteDateBack { $0.enabled = enabled } }
                )
            )
            .accessibilityIdentifier("darkroom.date.enabled")

            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "darkroom.date.style", defaultValue: "Style"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                PanelTabs(
                    options: styles.map { ($0, $0.title) },
                    selection: Binding(
                        get: { activeStyle },
                        set: { nextStyle in setDiscreteDateBack { $0.selectStyle(nextStyle) } }
                    ),
                    prefix: "darkroom.date.style.",
                    isSelectionActive: cfg.enabled,
                    surface: .inPanel
                )
            }

            if cfg.enabled {
                if !activeStyle.isRebate {
                    PanelTabs(
                        options: DateBackConfig.ImprintKind.allCases.map { ($0, $0.title) },
                        selection: Binding(
                            get: { activeKind },
                            set: { nextKind in setDiscreteDateBack { $0.selectImprintKind(nextKind) } }
                        ),
                        prefix: "darkroom.date.mode.",
                        surface: .inPanel
                    )
                }

                if showsDateFormat {
                    let dateOptions: [DateBackConfig.ContentMode] = activeStyle.isRebate
                        ? [.exifSummary] + DateBackConfig.ContentMode.dateFormats
                        : DateBackConfig.ContentMode.dateFormats
                    let currentMode = dateOptions.contains(cfg.content) ? cfg.content : .yyMMDD
                    HStack {
                        Text(String(localized: "darkroom.date.format", defaultValue: "Format"))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            ForEach(dateOptions) { mode in
                                Button(mode.title) {
                                    setDiscreteDateBack {
                                        if mode == .exifSummary {
                                            $0.selectImprintKind(.exif)
                                        } else {
                                            $0.selectDateContent(mode)
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(currentMode.title)
                                Image(systemName: "chevron.up.chevron.down").font(.caption2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.14), in: .capsule)
                        }
                        .menuOrder(.fixed)
                        .accessibilityIdentifier("darkroom.date.content")
                    }
                }

                if showsCaption {
                    HStack {
                        Text(String(localized: "darkroom.date.preset_phrase", defaultValue: "Caption"))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            Section {
                                Button {
                                    setDiscreteDateBack {
                                        $0.randomPhrase = true
                                        $0.rerollPhrase()
                                        $0.enabled = true
                                    }
                                } label: {
                                    if cfg.randomPhrase {
                                        Label(
                                            String(
                                                localized: "darkroom.date.random_caption",
                                                defaultValue: "Random"),
                                            systemImage: "checkmark")
                                    } else {
                                        Text(
                                            String(
                                                localized: "darkroom.date.random_caption",
                                                defaultValue: "Random"))
                                    }
                                }
                                .accessibilityIdentifier("darkroom.date.phrase.random")
                            }
                            Section {
                                ForEach(DateBackConfig.AutoboyPhrase.sectionEnglish) { phrase in
                                    Button(phrase.stampText) {
                                        setDiscreteDateBack {
                                            $0.randomPhrase = false
                                            $0.autoboyPhrase = phrase
                                            $0.enabled = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: "English")
                            }
                            Section {
                                ForEach(DateBackConfig.AutoboyPhrase.sectionJapanese) { phrase in
                                    Button(phrase.stampText) {
                                        setDiscreteDateBack {
                                            $0.randomPhrase = false
                                            $0.autoboyPhrase = phrase
                                            $0.enabled = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: "日本語")
                            }
                            Section {
                                ForEach(DateBackConfig.AutoboyPhrase.sectionSpanish) { phrase in
                                    Button(phrase.stampText) {
                                        setDiscreteDateBack {
                                            $0.randomPhrase = false
                                            $0.autoboyPhrase = phrase
                                            $0.enabled = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: "Español")
                            }
                            Section {
                                ForEach(DateBackConfig.AutoboyPhrase.sectionFrench) { phrase in
                                    Button(phrase.stampText) {
                                        setDiscreteDateBack {
                                            $0.randomPhrase = false
                                            $0.autoboyPhrase = phrase
                                            $0.enabled = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: "Français")
                            }
                            Section {
                                ForEach(DateBackConfig.AutoboyPhrase.sectionGerman) { phrase in
                                    Button(phrase.stampText) {
                                        setDiscreteDateBack {
                                            $0.randomPhrase = false
                                            $0.autoboyPhrase = phrase
                                            $0.enabled = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: "Deutsch")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if cfg.randomPhrase {
                                    Text(
                                        String(
                                            localized: "darkroom.date.random_caption",
                                            defaultValue: "Random"))
                                    Text(verbatim: "·").foregroundStyle(.secondary)
                                }
                                Text(cfg.autoboyPhrase.stampText)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.caption2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.14), in: .capsule)
                        }
                        .menuOrder(.fixed)
                        .accessibilityIdentifier("darkroom.date.phrase")
                        Button(
                            String(
                                localized: "darkroom.date.reroll_caption",
                                defaultValue: "Randomize caption"),
                            systemImage: "dice"
                        ) {
                            setDiscreteDateBack {
                                $0.rerollPhrase()
                                $0.enabled = true
                            }
                        }
                        .panelIconButton()
                        .accessibilityIdentifier("darkroom.date.phraseSeed")
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "darkroom.date.tone", defaultValue: "LED Spectrum"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    PanelTabs(
                        options: DateBackConfig.LEDTone.allCases.map { ($0, $0.title) },
                        selection: Binding(
                            get: { cfg.ledTone },
                            set: { tone in
                                setDiscreteDateBack {
                                    $0.enabled = true
                                    $0.ledTone = tone
                                }
                            }
                        ),
                        prefix: "darkroom.date.tone.",
                        surface: .inPanel
                    )
                }

                NumericControl(
                    title: String(localized: "darkroom.date.intensity", defaultValue: "Exposure"),
                    value: Binding(
                        get: { cfg.intensity },
                        set: { v in
                            setDateBack {
                                $0.enabled = true
                                $0.intensity = min(max(v, -1.5), 1.5)
                            }
                        }
                    ),
                    range: -1.5...1.5, step: 0.1, minimum: -1.5, maximum: 1.5, unit: "EV",
                    identifier: "darkroom.date.intensity", defaultValue: 0.0, fillOrigin: 0.0,
                    onEditingChanged: onDateEditingChanged)

                NumericControl(
                    title: String(localized: "darkroom.date.size", defaultValue: "Size"),
                    value: Binding(
                        get: { cfg.resolvedScale * 100 },
                        set: { v in
                            setDateBack {
                                $0.enabled = true
                                $0.scale = min(max(v / 100, DateBackConfig.scaleRange.lowerBound),
                                               DateBackConfig.scaleRange.upperBound)
                            }
                        }
                    ),
                    range: 60...160, step: 5, minimum: 60, maximum: 160, unit: "%",
                    identifier: "darkroom.date.size", defaultValue: 100, fillOrigin: 100,
                    onEditingChanged: onDateEditingChanged)

                if !activeStyle.isRebate {
                    if cfg.isEffectiveDual {
                        PanelTabs(
                            options: DateBackConfig.DualArrangement.allCases.map { ($0, $0.title) },
                            selection: Binding(
                                get: { cfg.dualArrangement },
                                set: { arrangement in
                                    setDiscreteDateBack {
                                        $0.enabled = true
                                        $0.dualArrangement = arrangement
                                    }
                                }
                            ),
                            prefix: "darkroom.date.dual.",
                            surface: .inPanel
                        )
                    } else {
                        PanelTabs(
                            options: DateBackConfig.Corner.allCases.map { ($0, $0.title) },
                            selection: Binding(
                                get: { cfg.corner },
                                set: { corner in
                                    setDiscreteDateBack {
                                        $0.enabled = true
                                        $0.corner = corner
                                    }
                                }
                            ),
                            prefix: "darkroom.date.corner.",
                            surface: .inPanel
                        )
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "darkroom.date.vertical_hold", defaultValue: "Vertical Hold"))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        PanelTabs(
                            options: DateBackConfig.VerticalHold.allCases.map { ($0, $0.title) },
                            selection: Binding(
                                get: { cfg.verticalHold },
                                set: { hold in
                                    setDiscreteDateBack {
                                        $0.enabled = true
                                        $0.verticalHold = hold
                                    }
                                }
                            ),
                            prefix: "darkroom.date.hold.",
                            surface: .inPanel
                        )
                    }
                }

                if showsCustomDate {
                    AdaptiveToggle(
                        String(localized: "darkroom.date.custom_date", defaultValue: "Custom date"),
                        isOn: Binding(
                            get: { cfg.overrideDate != nil },
                            set: { custom in
                                setDiscreteDateBack {
                                    $0.enabled = true
                                    $0.overrideDate = custom ? (captureDate ?? Date()) : nil
                                }
                            }
                        )
                    )
                    .accessibilityIdentifier("darkroom.date.customDateToggle")
                    if let chosen = cfg.overrideDate {
                        DatePicker(
                            String(localized: "darkroom.date.date_picker", defaultValue: "Stamp Date"),
                            selection: Binding(
                                get: { chosen },
                                set: { newDate in
                                    setDiscreteDateBack {
                                        $0.enabled = true
                                        $0.overrideDate = newDate
                                    }
                                }
                            ),
                            displayedComponents: cfg.content == .dateAndTime ? [.date, .hourAndMinute] : [.date]
                        )
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("darkroom.date.picker")
                    }
                }
            }
        }
    }

    private var gate: FilmEdgeGate { edge?.gate ?? FilmEdgeGate() }
    private var gateControls: some View {
        let activeEdge = edge ?? fallbackEdge
        let defaultGateScale = (activeEdge.format == .film35 && activeEdge.frame35 == .full) ? 101.5 : 100.0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "darkroom.gate", defaultValue: "Gate")).foregroundStyle(.secondary)
                if gate.kind == nil {
                    Text(String(localized: "darkroom.distress.custom", defaultValue: "Custom"))
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            PanelTabs(
                options: FilmEdgeGate.Kind.allCases.map { ($0, $0.title) },
                selection: Binding(get: { gate.kind ?? .natural }, set: { kind in setEdge { $0.gate = FilmEdgeGate(kind) } }),
                prefix: "darkroom.gate.", isSelectionActive: gate.kind != nil, surface: .inPanel)
            NumericControl(
                title: String(localized: "darkroom.gate.size", defaultValue: "Gate size"),
                value: percentBinding(\.apertureScale, in: FilmEdgeLayout.apertureScaleRange),
                range: 96...104, step: 0.1, minimum: 96, maximum: 104, unit: "%",
                identifier: "darkroom.gate.size", defaultValue: defaultGateScale, fillOrigin: 100,
                onEditingChanged: onEdgeEditingChanged)
        }
    }

    // MARK: Handling — how the negative sits in the gate and carrier.
    private var handlingControls: some View {
        let d = (edge ?? fallbackEdge).distress
        let tiltChanged = abs(d.tilt * d.amount - d.effective.tilt) > 1e-6
        let bulgeChanged = abs(d.bulge * d.amount - d.effective.bulge) > 1e-6
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "darkroom.distress.handling", defaultValue: "Handling"))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(
                    String(localized: "darkroom.handling.new_seed", defaultValue: "New handling"),
                    systemImage: "dice"
                ) {
                    setDiscreteEdge { $0.distress.rerollHandling(seed: UInt32.random(in: 1...UInt32.max)) }
                }
                .panelIconButton().accessibilityIdentifier("darkroom.handling.seed")
            }
            distressSlider(
                String(localized: "darkroom.distress.extra_tilt", defaultValue: "Crooked loading"), \.tilt,
                step: 0.05, unit: "°", identifier: "tilt", fillOrigin: 0)
            if abs(d.amount - 1) > 0.005 {
                let eff = abs(d.effective.tilt) < 1e-6 ? 0.0 : d.effective.tilt
                let effectiveTilt = eff.formatted(
                    .number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))
                ) + "°"
                let clamped = tiltChanged || abs(d.tilt * d.amount) > 3 + 1e-6
                Text(
                    clamped
                        ? String(localized: "darkroom.distress.effective_clamped", defaultValue: "Rendered: \(effectiveTilt) (clamped)")
                        : String(localized: "darkroom.distress.effective", defaultValue: "Effective: \(effectiveTilt)"))
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("darkroom.distress.tilt.effective")
            }
            distressSlider(
                String(localized: "darkroom.distress.curl", defaultValue: "Film curl"), \.bulge,
                scale: 100, step: 1, unit: "%", identifier: "bulge", fillOrigin: 0)
            if abs(d.amount - 1) > 0.005 {
                let pct = abs(d.effective.bulge) < 1e-6 ? 0.0 : d.effective.bulge * 100
                let effectiveBulge = pct.formatted(
                    .number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false))
                ) + "%"
                let clamped = bulgeChanged || abs(d.bulge * d.amount) > 1.5 + 1e-6
                Text(
                    clamped
                        ? String(localized: "darkroom.distress.effective_clamped", defaultValue: "Rendered: \(effectiveBulge) (clamped)")
                        : String(localized: "darkroom.distress.effective", defaultValue: "Effective: \(effectiveBulge)"))
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("darkroom.distress.bulge.effective")
            }
            if formatChoice == .film35 {
                distressSlider(
                    String(localized: "darkroom.distress.hole_variation", defaultValue: "Sprocket variation"),
                    \.holeVariation, scale: 100, step: 1, unit: "%", identifier: "holeVariation")
            }
        }
    }

    // MARK: Distress — surface fog, light leaks, dust and scratches on both Clean print and Film edge.
    private var distress: FilmEdgeDistress {
        edge?.distress ?? cleanDistress.wrappedValue ?? .cleanPrintFallback
    }
    private func setDistress(_ change: (inout FilmEdgeDistress) -> Void) {
        if edge != nil {
            var updatedDistress: FilmEdgeDistress?
            setEdge {
                change(&$0.distress)
                updatedDistress = $0.distress
            }
            onDistressEdited?(updatedDistress)
        } else {
            var next = cleanDistress.wrappedValue ?? .cleanPrintFallback
            change(&next)
            let normalized: FilmEdgeDistress? = (next.cleanPrintPreset == .clean && !next.scratchesInImage) ? nil : next
            cleanDistress.wrappedValue = normalized
            onDistressEdited?(normalized)
        }
    }
    private func setDiscreteDistress(_ change: (inout FilmEdgeDistress) -> Void) {
        if edge != nil {
            var updatedDistress: FilmEdgeDistress?
            setDiscreteEdge {
                change(&$0.distress)
                updatedDistress = $0.distress
            }
            onDistressEdited?(updatedDistress)
        } else {
            var next = cleanDistress.wrappedValue ?? .cleanPrintFallback
            change(&next)
            let normalized: FilmEdgeDistress? = (next.cleanPrintPreset == .clean && !next.scratchesInImage) ? nil : next
            if let onDiscreteCleanDistressChange {
                onDiscreteCleanDistressChange(normalized)
            } else {
                cleanDistress.wrappedValue = normalized
            }
            onDistressEdited?(normalized)
        }
    }
    private func distressBinding(_ path: WritableKeyPath<FilmEdgeDistress, Double>, scale: Double = 1) -> Binding<Double> {
        Binding(get: { distress[keyPath: path] * scale }, set: { value in
            let range = FilmEdgeDistress.ranges[path] ?? (0...1)
            setDistress { $0[keyPath: path] = min(max(value / scale, range.lowerBound), range.upperBound) }
        })
    }
    private var distressControls: some View {
        let burnActive = distress.isLeakEnabled && distress.leakShape == .burn
        let activePreset = edge != nil ? distress.preset : distress.cleanPrintPreset
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "darkroom.distress", defaultValue: "Distress")).foregroundStyle(.secondary)
                if activePreset == nil {
                    Text(String(localized: "darkroom.distress.custom", defaultValue: "Custom"))
                        .font(.caption).foregroundStyle(.tertiary).accessibilityIdentifier("darkroom.distress.customLabel")
                }
                Spacer()
                Button(String(localized: "darkroom.distress.new_seed", defaultValue: "New pattern"), systemImage: "dice") {
                    setDiscreteDistress { $0.rerollPattern(seed: UInt32.random(in: 1...UInt32.max)) }
                }
                .panelIconButton().accessibilityIdentifier("darkroom.distress.seed")
            }
            PanelTabs(
                options: FilmEdgeDistress.Preset.allCases.map { ($0, $0.title) },
                selection: Binding(
                    get: { activePreset ?? .lab },
                    set: { preset in
                        let hasEdge = edge != nil
                        setDiscreteDistress {
                            if hasEdge { $0.apply(preset) } else { $0.applyCleanPrintPreset(preset) }
                        }
                    }),
                prefix: "darkroom.distress.", isSelectionActive: activePreset != nil, surface: .inPanel)
            distressSlider(String(localized: "darkroom.distress.amount", defaultValue: "Amount"), \.amount,
                           scale: 100, step: 1, unit: "%", identifier: "amount")
            Divider().padding(.vertical, 2)
            distressGroup(String(localized: "darkroom.distress.light", defaultValue: "Fog and leaks")) {
                HStack(spacing: 6) {
                    PanelTabs(
                        options: FilmEdgeDistress.LeakShape.allCases.map { ($0, $0.title) },
                        selection: Binding(
                            get: { distress.leakShape },
                            set: { shape in setDiscreteDistress { $0.toggleLeakShape(shape) } }
                        ),
                        prefix: "darkroom.distress.shape.",
                        isSelectionActive: distress.isLeakEnabled,
                        surface: .inPanel,
                        onReselect: { shape in setDiscreteDistress { $0.toggleLeakShape(shape) } }
                    )
                    Button(
                        String(
                            localized: "darkroom.distress.reroll_leak",
                            defaultValue: "Randomize leak"),
                        systemImage: "dice"
                    ) {
                        setDiscreteDistress { $0.rerollLeak() }
                    }
                    .panelIconButton()
                    .accessibilityIdentifier("darkroom.distress.leakSeed")
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(String(localized: "darkroom.distress.leak_shape", defaultValue: "Leak shape"))
                .accessibilityIdentifier("darkroom.distress.leakShape")
                Picker(String(localized: "darkroom.distress.leak_kind", defaultValue: "Leak path"), selection: Binding(
                    get: { distress.leakKind }, set: { kind in setDistress {
                        if $0.leakKind != kind { $0.warmth = FilmEdgeDistress.defaultWarmth(kind) }
                        $0.leakKind = kind
                    } })) {
                    Text(String(localized: "darkroom.distress.leak_back", defaultValue: "Back (door, seal)")).tag(FilmEdgeDistress.LeakKind.back)
                    Text(String(localized: "darkroom.distress.leak_front", defaultValue: "Front (through lens)")).tag(FilmEdgeDistress.LeakKind.front)
                }.pickerStyle(.segmented).disabled(burnActive).accessibilityIdentifier("darkroom.distress.leakKind")
                distressSlider(String(localized: "darkroom.distress.leak_strength", defaultValue: "Leak"), \.leak,
                               scale: 100, step: 1, unit: "%", identifier: "leak")
                if abs(distress.amount - 1) > 0.005 && distress.isLeakEnabled {
                    let effectiveLeak = (distress.effective.leak * 100).formatted(.number.precision(.fractionLength(0))) + "%"
                    Text(String(localized: "darkroom.distress.effective", defaultValue: "Effective: \(effectiveLeak)"))
                        .font(.caption2).foregroundStyle(.secondary)
                        .accessibilityIdentifier("darkroom.distress.leak.effective")
                }
                if burnActive {
                    distressSlider(
                        String(localized: "darkroom.distress.burn_coverage", defaultValue: "Coverage"),
                        \.burnCoverage, scale: 100, step: 1, unit: "%", identifier: "burnCoverage")
                    distressSlider(
                        String(localized: "darkroom.distress.burn_texture", defaultValue: "Burn texture"),
                        \.burnTexture, scale: 100, step: 1, unit: "%", identifier: "burnTexture")
                } else {
                    distressSlider(String(localized: "darkroom.distress.leak_size", defaultValue: "Leak size"), \.leakSize,
                                   step: 0.5, unit: "mm", identifier: "leakSize")
                }
                distressSlider(String(localized: "darkroom.distress.leak_position", defaultValue: "Leak position"), \.leakPosition,
                               scale: 100, step: 1, unit: "%", identifier: "leakPosition")
                distressSlider(String(localized: "darkroom.distress.edge_fog", defaultValue: "Edge fog"), \.edgeFog,
                               scale: 100, step: 1, unit: "%", identifier: "fog")
            }
            Divider().padding(.vertical, 2)
            distressGroup(String(localized: "darkroom.distress.damage", defaultValue: "Dust and scratches")) {
                distressSlider(String(localized: "darkroom.distress.dust", defaultValue: "Dust"), \.dust,
                               scale: 100, step: 1, unit: "%", identifier: "dust")
                HStack(alignment: .bottom, spacing: 10) {
                    distressSlider(String(localized: "darkroom.distress.scratches", defaultValue: "Scratches"), \.scratches,
                                   scale: 100, step: 1, unit: "%", identifier: "scratches")
                    Button(String(localized: "darkroom.distress.scratches_in_image", defaultValue: "In photo")) {
                        setDiscreteDistress {
                            $0.scratchesInImage.toggle()
                            if $0.scratchesInImage && $0.scratches <= 1e-6 {
                                $0.scratches = 0.10
                            }
                        }
                    }
                    .capsuleActionButton(selected: distress.scratchesInImage)
                    .accessibilityValue(
                        distress.scratchesInImage
                            ? String(localized: "common.on", defaultValue: "On")
                            : String(localized: "common.off", defaultValue: "Off"))
                    .accessibilityIdentifier("darkroom.distress.scratchesInImage")
                }
            }
        }
    }
    private func distressGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
    private func distressSlider(_ title: String, _ path: WritableKeyPath<FilmEdgeDistress, Double>, scale: Double = 1,
                                step: Double, unit: String, identifier: String, fillOrigin: Double? = nil) -> some View {
        let range = FilmEdgeDistress.ranges[path] ?? (0...1)
        let scaled = (range.lowerBound * scale)...(range.upperBound * scale)
        let baselinePreset: FilmEdgeDistress.Preset = {
            if edge == nil {
                if let active = distress.cleanPrintPreset { return active }
                for candidate in FilmEdgeDistress.Preset.allCases {
                    var probe = distress
                    probe[keyPath: path] = candidate.values(seed: distress.seed)[keyPath: path]
                    if probe.cleanPrintPreset == candidate { return candidate }
                }
                return .clean
            }
            if let active = distress.preset { return active }
            for candidate in FilmEdgeDistress.Preset.allCases {
                var probe = distress
                probe[keyPath: path] = candidate.values(seed: distress.seed)[keyPath: path]
                if probe.preset == candidate { return candidate }
            }
            return .lab
        }()
        let presetDefault = path == \.amount
            ? 1.0
            : baselinePreset.values(seed: distress.seed)[keyPath: path]
        return NumericControl(
            title: title, value: distressBinding(path, scale: scale), range: scaled, step: step,
            minimum: scaled.lowerBound, maximum: scaled.upperBound, unit: unit,
            identifier: "darkroom.distress." + identifier,
            defaultValue: presetDefault * scale,
            fillOrigin: fillOrigin ?? scaled.lowerBound, onEditingChanged: onEdgeEditingChanged)
    }
    // MARK: Enlarger — the head's height sets how much of the frame the easel opening shows.
    private var zoomControl: some View {
        let border = (edge ?? fallbackEdge).easelBorder
        func mm(_ v: Double) -> String { abs(v).formatted(.number.precision(.fractionLength(2))) }
        let readout = abs(border.ends) < 0.005
            ? String(localized: "darkroom.easel.on_edge", defaultValue: "On the frame edge")
            : border.ends > 0
                ? String(localized: "darkroom.easel.rebate", defaultValue: "Rebate \(mm(border.ends)) × \(mm(border.sides)) mm")
                : String(localized: "darkroom.easel.cropped", defaultValue: "Crop \(mm(border.ends)) × \(mm(border.sides)) mm")
        return VStack(alignment: .leading, spacing: 3) {
            NumericControl(
                title: String(localized: "darkroom.easel.zoom", defaultValue: "Enlarger zoom"),
                value: percentBinding(\.printZoom, in: FilmEdgeLayout.printZoomRange),
                range: 90...110, step: 0.5, minimum: 90, maximum: 110, unit: "%",
                identifier: "darkroom.easel.zoom", defaultValue: 93, fillOrigin: 100,
                onEditingChanged: onEdgeEditingChanged)
            Text(readout).font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("darkroom.easel.readout")
        }
    }
    /// The scan's counterpart to the enlarger zoom: how far past the frame the scanner's crop reaches.
    private var scanZoomControl: some View {
        NumericControl(
            title: String(localized: "darkroom.edge.scan_zoom", defaultValue: "Scan framing"),
            value: percentBinding(\.scanZoom, in: FilmEdgeLayout.scanZoomRange),
            range: 75...105, step: 0.5, minimum: 75, maximum: 105, unit: "%",
            identifier: "darkroom.edge.scanZoom", defaultValue: 90, fillOrigin: 100,
            onEditingChanged: onEdgeEditingChanged)
    }
    // MARK: Easel — blades on the paper: their edge and how they were set.
    /// Blades show wherever there is a border (or a film-edge enlarger print, which has its own).
    private var showsEasel: Bool {
        if case .enlarger = content { return true }
        return content == .picture && current.resolvedMargin(content) > 0
    }
    private var easelControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "darkroom.easel", defaultValue: "Easel")).foregroundStyle(.secondary)
                Spacer()
                Toggle(String(localized: "darkroom.easel.hand_set", defaultValue: "Hand-set"), isOn: binding(\.handSet))
                    .fixedSize().accessibilityIdentifier("darkroom.easel.handSet")
                Button(String(localized: "darkroom.easel.new_placement", defaultValue: "New placement"), systemImage: "dice") {
                    var next = current
                    next.easelSeed = UInt32.random(in: 2...UInt32.max)
                    layout = next
                }
                .panelIconButton().accessibilityIdentifier("darkroom.easel.seed")
            }
            PanelTabs(
                options: Easel.Kind.allCases.map { ($0, $0.title) },
                selection: binding(\.blade),
                prefix: "darkroom.easel.blade.",
                surface: .inPanel)
        }
    }
    private var gateSize: some View {
        Text((edge ?? fallbackEdge).gateTitle(portrait: sourceSize.height > sourceSize.width))
            .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("darkroom.edge.gate")
    }
    private var cropButton: some View {
        Button(String(localized: "darkroom.edge.adjust_crop", defaultValue: "Adjust crop"), systemImage: "crop", action: adjustCrop)
            .capsuleActionButton()
            .accessibilityIdentifier("darkroom.edge.adjustCrop")
    }
    private var cleanPrintFramingRow: some View {
        let imageAspect = sourceSize.width / max(1, sourceSize.height)
        let sheetAspect = current.paperAspect(imageAspect: imageAspect)
        let canMatchPaper = current.paper != .asImage && abs(imageAspect - sheetAspect) > 0.012
        let dims = "\(Int(sourceSize.width.rounded())) × \(Int(sourceSize.height.rounded()))"
        let summary = Text(dims)
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .accessibilityIdentifier("darkroom.clean.cropSummary")
        let matchButton = Button(
            String(localized: "darkroom.clean.match_paper", defaultValue: "Match paper"),
            systemImage: "aspectratio",
            action: matchPaperCrop
        )
        .capsuleActionButton()
        .accessibilityIdentifier("darkroom.clean.matchPaper")
        let cleanCropButton = Button(
            String(localized: "darkroom.edge.adjust_crop", defaultValue: "Adjust crop"),
            systemImage: "crop",
            action: adjustCrop
        )
        .capsuleActionButton()
        .accessibilityIdentifier("darkroom.clean.adjustCrop")

        return VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 2)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    summary
                    Spacer(minLength: 8)
                    if canMatchPaper { matchButton }
                    cleanCropButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    summary
                    HStack(spacing: 8) {
                        if canMatchPaper { matchButton }
                        cleanCropButton
                    }
                }
            }
        }
    }

    // MARK: Paper — the sheet and the easel's white border.
    private var paperControls: some View {
        // Percent of the sheet's long side; below zero the picture runs past the sheet's edge.
        let fill = PrintGeometry.fillMargin(imageSize: sourceSize, layout: current, content: content)
        let margin = current.fill ? fill : current.resolvedMargin(content)
        let filled = current.fill
        let activeBorder = PrintLayout.Border.activePreset(margin: margin, fill: filled)
        func setMargin(_ value: Double) {
            var next = current
            next.fill = false
            next.margin = min(max(value, PrintLayout.marginRange.lowerBound), PrintLayout.marginRange.upperBound)
            layout = next
        }
        func setFullBleed() {
            var next = current
            next.fill = true
            next.margin = nil
            let value = next.isDefault ? nil : next
            if let onDiscreteLayoutChange { onDiscreteLayoutChange(value) } else { layout = value }
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PanelTabs(
                    options: PrintLayout.Paper.allCases.map { ($0, $0.title) },
                    selection: binding(\.paper),
                    prefix: "darkroom.paper.",
                    surface: .inPanel
                )
                .accessibilityIdentifier("darkroom.paper")
                if current.paper.isRotatable {
                    Button(String(localized: "darkroom.rotate_paper", defaultValue: "Rotate paper"), systemImage: "rotate.right") {
                        var next = current
                        let landscape = current.paperAspect(imageAspect: sourceSize.width / sourceSize.height) > 1
                        next.orientation = landscape ? .portrait : .landscape
                        layout = next
                    }
                    .panelIconButton().accessibilityIdentifier("darkroom.rotatePaper")
                }
            }
            // Presets for the usual widths; No border sets true short-side full bleed.
            PanelTabs(
                options: PrintLayout.Border.allCases.map { ($0, $0.title) },
                selection: Binding(
                    get: { activeBorder ?? .none },
                    set: { border in
                        if border == .none { setFullBleed() } else { setMargin(border.margin) }
                    }),
                prefix: "darkroom.border.", isSelectionActive: activeBorder != nil, surface: .inPanel)
            HStack(alignment: .bottom, spacing: 10) {
                NumericControl(
                    title: String(localized: "darkroom.border", defaultValue: "Border"),
                    value: Binding(get: { margin * 100 }, set: { setMargin($0 / 100) }),
                    range: (PrintLayout.marginRange.lowerBound * 100)...(PrintLayout.marginRange.upperBound * 100), step: 0.5,
                    minimum: PrintLayout.marginRange.lowerBound * 100, maximum: PrintLayout.marginRange.upperBound * 100, unit: "%",
                    identifier: "darkroom.border",
                    defaultValue: { var d = current; d.margin = nil; d.fill = false; return d.resolvedMargin(content) * 100 }(),
                    fillOrigin: 0, onEditingChanged: onEditingChanged)
                Button(String(localized: "darkroom.fill", defaultValue: "Fill"), action: setFullBleed)
                    .capsuleActionButton(selected: filled)
                    .accessibilityValue(filled ? String(localized: "common.on", defaultValue: "On") : String(localized: "common.off", defaultValue: "Off"))
                    .accessibilityIdentifier("darkroom.fill")
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<PrintLayout, Value>) -> Binding<Value> {
        Binding(get: { current[keyPath: keyPath] }, set: { value in
            var next = current
            next[keyPath: keyPath] = value
            layout = next.isDefault ? nil : next
        })
    }
}

private struct PrintPreview: View {
    let image: UIImage?
    let imageSize: CGSize
    let layout: PrintLayout
    var content = PrintGeometry.Content.picture
    var paperInsets = EdgeInsets(top: 13, leading: 13, bottom: 13, trailing: 13)
    var imageSubRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var canvasFill: Color? = nil
    var canvasFillRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The sheet continues the print's own unexposed margin.
    var paperColor = Color.white
    var loupeImage: UIImage? = nil
    var loupeRefining = false
    /// Pixel width the loupe's full-resolution frame will have, known before it is rendered.
    var loupeWidth: CGFloat? = nil
    var loupePatch: PhotoRenderer.Detail? = nil
    var onLoupeInspect: ((CGRect) -> Void)? = nil
    var showLoupe = false
    var tableLit = true
    @Binding var loupeAnchor: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let unitSquare = CGRect(x: 0, y: 0, width: 1, height: 1)
    var body: some View {
        GeometryReader { viewport in
            ZStack {
                if let geometry = PrintGeometry(imageSize: imageSize, layout: layout, longEdge: 1000, content: content) {
                    let blades = bladeMask(geometry)
                    let availW = max(1, viewport.size.width - paperInsets.leading - paperInsets.trailing)
                    let availH = max(1, viewport.size.height - paperInsets.top - paperInsets.bottom)
                    let fit = min(availW / geometry.paperSize.width,
                                  availH / geometry.paperSize.height)
                    let paper = CGSize(width: geometry.paperSize.width * fit, height: geometry.paperSize.height * fit)
                    let centerX = paperInsets.leading + availW / 2
                    let centerY = paperInsets.top + availH / 2
                    let paperFrame = CGRect(x: centerX - paper.width / 2,
                                            y: centerY - paper.height / 2,
                                            width: paper.width, height: paper.height)
                    let loupeCenter = DarkroomLoupe.resolvedCenter(
                        anchor: loupeAnchor, paperFrame: paperFrame, bounds: viewport.size
                    )
                    PrintSheet(image: image, size: paper,
                               imageRect: CGRect(x: geometry.imageRect.minX * fit, y: geometry.imageRect.minY * fit,
                                                 width: geometry.imageRect.width * fit, height: geometry.imageRect.height * fit),
                               imageSubRect: imageSubRect, canvasFill: canvasFill, canvasFillRect: canvasFillRect,
                               paper: paperColor, blades: blades)
                    .shadow(color: .black.opacity(0.18), radius: 7, x: 0, y: 4)
                    .position(x: centerX, y: centerY)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "darkroom.print_preview", defaultValue: "Print preview"))
                    .accessibilityValue(layout.paper.title + ", " + (geometry.paperSize.width > geometry.paperSize.height
                        ? String(localized: "crop.landscape", defaultValue: "Landscape")
                        : String(localized: "crop.portrait", defaultValue: "Portrait")))
                    .accessibilityIdentifier("darkroom.preview")
                    ZStack {
                        if showLoupe {
                            DarkroomLoupe(
                                image: loupeImage ?? image,
                                imageSubRect: loupeImage != nil ? Self.unitSquare : imageSubRect,
                                canvasFill: loupeImage != nil ? nil : canvasFill,
                                canvasFillRect: loupeImage != nil ? Self.unitSquare : canvasFillRect,
                                center: loupeCenter,
                                imageFrame: CGRect(x: paperFrame.minX + geometry.imageRect.minX * fit,
                                                   y: paperFrame.minY + geometry.imageRect.minY * fit,
                                                   width: geometry.imageRect.width * fit, height: geometry.imageRect.height * fit),
                                paperFrame: paperFrame, bounds: viewport.size,
                                refining: loupeRefining || image == nil || (loupeImage == nil && loupePatch == nil),
                                surround: LightTableBackdrop.surround(lit: tableLit), paper: paperColor,
                                fullWidth: loupeWidth, patch: loupePatch,
                                blades: blades,
                                onInspect: onLoupeInspect,
                                anchor: $loupeAnchor)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                        }
                    }
                    .frame(width: DarkroomLoupe.diameter, height: DarkroomLoupe.diameter)
                    .position(loupeCenter)
                    .allowsHitTesting(showLoupe)
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            .coordinateSpace(name: DarkroomLoupe.viewportCoordinateSpace)
        }
    }
    /// The clean print's blade mask, at the loupe's resolution so its edge holds up at 100 %.
    private func bladeMask(_ geometry: PrintGeometry) -> CGImage? {
        guard geometry.magnification > 0 else { return nil }
        let long = min(4096, max(loupeWidth.map { $0 * max(1, imageSize.height / imageSize.width) } ?? 0,
                                 max(imageSize.width, imageSize.height), 1000))
        let k = long / max(imageSize.width, imageSize.height)
        return Easel.mask(width: Int((imageSize.width * k).rounded()), height: Int((imageSize.height * k).rounded()),
                          magnification: geometry.magnification, kind: layout.blade, seed: layout.easelSeed)
    }
}

#if DEBUG
private enum DarkroomFixture {
    static let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { context in
        UIColor(red: 0.4, green: 0.58, blue: 0.68, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        UIColor(red: 0.24, green: 0.37, blue: 0.31, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: 220, width: 600, height: 180))
        UIColor(red: 0.86, green: 0.76, blue: 0.57, alpha: 1).setFill()
        context.fill(CGRect(x: 60, y: 180, width: 180, height: 150))
    }
}

#Preview("Clean print") {
    @Previewable @State var layout: PrintLayout? = nil
    DarkroomView(image: DarkroomFixture.image, layout: $layout, edge: .constant(nil), edgeSelection: .constant(nil), showLoupe: .constant(true))
}

#Preview("Portrait paper · Larger text") {
    @Previewable @State var layout: PrintLayout? = {
        var value = PrintLayout()
        value.paper = .eightByTen
        value.orientation = .portrait
        value.margin = 0.08
        return value
    }()
    DarkroomView(image: DarkroomFixture.image, layout: $layout, edge: .constant(nil), edgeSelection: .constant(nil), showLoupe: .constant(true))
        .environment(\.dynamicTypeSize, .accessibility1)
}
#endif
