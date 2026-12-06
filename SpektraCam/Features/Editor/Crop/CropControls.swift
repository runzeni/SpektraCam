import SwiftUI

/// Contextual crop controls sit above the persistent system toolbar.
struct CropControls: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var crop: CropSelection
    @Binding var geometry: ImageGeometry
    let imageAspect: CGFloat
    var filmGate: FilmEdgeLayout? = nil
    let rotateLeft: () -> Void
    let flipHorizontal: () -> Void
    let flipVertical: () -> Void
    let reset: () -> Void
    let cancel: () -> Void
    let done: () -> Void
    let canReset: Bool
    var showsBackground = true
    var outerMargin: CGFloat = 16
    var onSelectFilmFrame: ((FilmEdgeLayout.FrameChoice) -> Void)? = nil
    var onSetFilmOrientation: ((CropOrientation) -> Void)? = nil
    var onStraightenEditingChanged: (Bool) -> Void = { _ in }

    @State private var straightenInteracting = false

    private let common: [CropAspect] = [
        .free, .original, .square, .threeTwo, .fourThree, .fiveFour, .sevenFive, .sixteenNine,
    ]

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if !showsBackground {
                    ScrollView { controls }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else if typeSize.isAccessibilitySize {
                    ScrollView { controls }
                        .frame(height: 280)
                        .clipped()
                } else {
                    controls
                }
            }
            HStack(spacing: 8) {
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), action: cancel)
                    .adaptiveGlassButton()
                    .accessibilityIdentifier("crop.cancel")
                Button(String(localized: "editor.reset", defaultValue: "Reset"), action: reset)
                    .adaptiveGlassButton().disabled(!canReset)
                    .accessibilityLabel(String(localized: "editor.reset_crop", defaultValue: "Reset Crop"))
                    .accessibilityIdentifier("crop.reset")
                Spacer()
                Button(String(localized: "common.done", defaultValue: "Done"),
                    systemImage: "checkmark", action: done)
                    .adaptiveGlassButton(prominent: true).foregroundStyle(.onAccent)
                    .accessibilityIdentifier("crop.done")
            }
            .controlSize(.regular).frame(minHeight: 44)
            .padding(.horizontal, showsBackground ? outerMargin : WorkspaceGrid.panelHorizontalPadding)
            .padding(.bottom, showsBackground ? 8 : 12)
        }
        .background {
            if showsBackground { Rectangle().fill(.background) }
        }
        .onChange(of: geometry.straightenDegrees) { _, angle in
                if angle == 0 {
                    geometry.framingX = 0
                    geometry.framingY = 0
                }
            }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let filmGate {
                filmFrameControls(filmGate)
            } else {
                aspectControls
            }

            ViewThatFits(in: .horizontal) {
                HStack {
                    transformButtons
                    Spacer()
                    if showsOrientationButtons { orientationButtons }
                }
                VStack(spacing: 8) {
                    HStack { transformButtons }
                    if showsOrientationButtons { HStack { orientationButtons } }
                }
            }

            straightenControls
        }
        .padding(.horizontal, showsBackground ? outerMargin : WorkspaceGrid.panelHorizontalPadding)
        .padding(.vertical, 8)
    }

    private func filmFrameControls(_ filmGate: FilmEdgeLayout) -> some View {
        let selection = Binding(
            get: { filmGate.frameChoice },
            set: { choice in onSelectFilmFrame?(choice) }
        )
        return HStack(spacing: 8) {
            Text(String(localized: "crop.film_frame", defaultValue: "Film frame"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Menu {
                Picker(selection: selection) {
                    ForEach(FilmEdgeLayout.FrameChoice.section135) { choice in
                        Text(choice.menuTitle).tag(choice)
                    }
                } label: {
                    Text(verbatim: "135")
                }
                .pickerStyle(.inline)
                Picker(selection: selection) {
                    ForEach(FilmEdgeLayout.FrameChoice.section120) { choice in
                        Text(choice.menuTitle).tag(choice)
                    }
                } label: {
                    Text(verbatim: "120")
                }
                .pickerStyle(.inline)
            } label: {
                CapsuleActionSurface {
                    HStack(spacing: 5) {
                        Text(filmGate.frameChoice.closedTitle)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityLabel(String(localized: "crop.film_frame", defaultValue: "Film frame"))
            .accessibilityValue(filmGate.frameChoice.closedTitle)
            .accessibilityIdentifier("crop.filmGate")
        }
    }

    private var aspectControls: some View {
        HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(common) { aspect in
                            Button(aspect.title) {
                                selectAspect(aspect)
                            }
                            .capsuleActionButton(selected: crop.aspect == aspect)
                            .accessibilityAddTraits(crop.aspect == aspect ? .isSelected : [])
                            .accessibilityIdentifier("crop.ratio.\(aspect.id)")
                        }
                    }
                }.scrollIndicators(.hidden)
                Menu {
                    ForEach(
                        CropAspect.allCases.filter { !common.contains($0) }
                    ) { aspect in
                        Button(aspect.title) { selectAspect(aspect) }
                    }
                } label: {
                    PhotoActionMenuLabel(
                        title: String(localized: "crop.more", defaultValue: "More"),
                        systemImage: "ellipsis"
                    )
                }
                .accessibilityLabel(
                    String(localized: "crop.more_aspect_ratios", defaultValue: "More Aspect Ratios")
                )
                .accessibilityIdentifier("crop.moreRatios")
        }
    }

    private func selectAspect(_ aspect: CropAspect) {
        if crop.aspect == aspect && aspect.isRotatable(imageAspect: imageAspect) {
            crop.toggleOrientation(imageAspect: imageAspect)
        } else {
            crop.setAspect(aspect, imageAspect: imageAspect)
        }
        Haptics.selection()
    }

    private var showsOrientationButtons: Bool {
        if let filmGate { return !filmGate.isSquare }
        return crop.aspect.isRotatable(imageAspect: imageAspect)
    }

    private var straightenControls: some View {
        let detentBinding = Binding(
            get: { geometry.straightenDegrees },
            set: { next in
                let wasZero = abs(geometry.straightenDegrees) < 1e-6
                let snapped = (straightenInteracting && abs(next) <= 0.22) ? 0.0 : next
                if snapped == 0.0 && !wasZero {
                    Haptics.selection()
                }
                geometry.straightenDegrees = snapped
            }
        )
        return VStack(spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(String(localized: "crop.straighten", defaultValue: "Straighten"))
                        Spacer()
                        straightenValue
                    }
                    VStack(alignment: .leading) {
                        Text(String(localized: "crop.straighten", defaultValue: "Straighten"))
                        straightenValue
                    }
                }.font(.footnote)
                DefaultSlider(
                    value: detentBinding, range: -45...45, step: 0.1, defaultValue: 0.0,
                    title: String(localized: "crop.straighten", defaultValue: "Straighten"),
                    identifier: "crop.straighten",
                    fillOrigin: 0.0,
                    onEditingChanged: { active in
                        straightenInteracting = active
                        onStraightenEditingChanged(active)
                    }
                )
                .accessibilityLabel(
                    String(localized: "crop.straighten", defaultValue: "Straighten")
                )
                .accessibilityValue(
                    String(
                        localized: "crop.straighten_degrees",
                        defaultValue:
                            "\(geometry.straightenDegrees.formatted(.number.precision(.fractionLength(1)))) degrees"
                    )
                )
                .accessibilityIdentifier("crop.straighten")
        }
    }

    private var transformButtons: some View {
        Group {
            transform(
                String(localized: "crop.rotate_left", defaultValue: "Rotate Left"),
                symbol: "rotate.left", action: rotateLeft)
            transform(
                String(localized: "crop.flip_horizontal", defaultValue: "Flip Horizontal"),
                symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                action: flipHorizontal)
            transform(
                String(localized: "crop.flip_vertical", defaultValue: "Flip Vertical"),
                symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                action: flipVertical)
        }
    }
    private func transform(_ title: String, symbol: String, action: @escaping () -> Void)
        -> some View
    {
        Button(title, systemImage: symbol, action: action)
            .photoActionStyle()
            .accessibilityLabel(title)
    }

    private var orientationButtons: some View {
        let activeOrientation = crop.resolvedOrientation(imageAspect: imageAspect)
        return Group {
            Button(
                String(localized: "crop.portrait", defaultValue: "Portrait"),
                systemImage: "rectangle.portrait"
            ) {
                if filmGate != nil, let onSetFilmOrientation {
                    onSetFilmOrientation(.portrait)
                } else {
                    crop.setOrientation(.portrait, imageAspect: imageAspect)
                }
            }
            .capsuleActionButton(selected: activeOrientation == .portrait)
            .accessibilityAddTraits(activeOrientation == .portrait ? .isSelected : [])
            .accessibilityIdentifier("crop.portrait")
            Button(
                String(localized: "crop.landscape", defaultValue: "Landscape"),
                systemImage: "rectangle"
            ) {
                if filmGate != nil, let onSetFilmOrientation {
                    onSetFilmOrientation(.landscape)
                } else {
                    crop.setOrientation(.landscape, imageAspect: imageAspect)
                }
            }
            .capsuleActionButton(selected: activeOrientation == .landscape)
            .accessibilityAddTraits(activeOrientation == .landscape ? .isSelected : [])
            .accessibilityIdentifier("crop.landscape")
        }.labelStyle(.titleAndIcon)
    }

    private var straightenValue: some View {
        Button(geometry.straightenDegrees.formatted(.number.precision(.fractionLength(1))) + "°") {
            geometry.straightenDegrees = 0
        }
        .monospacedDigit()
        .accessibilityLabel(
            String(localized: "crop.reset_straightening", defaultValue: "Reset Straightening"))
    }
}
