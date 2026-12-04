import SwiftUI

/// Native Liquid Glass on iOS 26+, with native Material and bordered controls on iOS 17–18.
struct AdaptiveToolbarSpacer: ToolbarContent {
    enum Kind { case fixed, flexible }
    let kind: Kind
    let placement: ToolbarItemPlacement

    init(_ kind: Kind = .flexible, placement: ToolbarItemPlacement = .automatic) {
        self.kind = kind
        self.placement = placement
    }

    var body: some ToolbarContent {
        if #available(iOS 26.0, macOS 26.0, *) {
            switch kind {
            case .fixed:
                ToolbarSpacer(.fixed, placement: placement)
            case .flexible:
                ToolbarSpacer(.flexible, placement: placement)
            }
        } else if kind == .flexible {
            ToolbarItem(placement: placement) { Spacer() }
        }
    }
}

struct AdaptiveToolbarItem<Content: View>: ToolbarContent {
    enum Background { case automatic, visible, hidden }
    let placement: ToolbarItemPlacement
    var background: Background = .automatic
    @ViewBuilder let content: () -> Content

    var body: some ToolbarContent {
        if #available(iOS 26.0, macOS 26.0, *) {
            switch background {
            case .automatic:
                ToolbarItem(placement: placement, content: content)
            case .visible:
                ToolbarItem(placement: placement, content: content)
                    .sharedBackgroundVisibility(.visible)
            case .hidden:
                ToolbarItem(placement: placement, content: content)
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            ToolbarItem(placement: placement, content: content)
        }
    }
}

extension View {
    @ViewBuilder func adaptiveGlassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else {
            if prominent {
                buttonStyle(.borderedProminent)
            } else {
                buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder func adaptiveGlassRect(cornerRadius: CGFloat, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: .rect(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: cornerRadius))
        }
    }

    @ViewBuilder func adaptiveGlassCapsule(interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            background(.regularMaterial, in: .capsule)
        }
    }

    @ViewBuilder func adaptiveGlassCircle(interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
        } else {
            background(.regularMaterial, in: .circle)
        }
    }

    @ViewBuilder func adaptiveGlassDefault() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect()
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: 16))
        }
    }

    @ViewBuilder func adaptiveGlassID<ID: Hashable & Sendable>(
        _ id: ID, in namespace: Namespace.ID
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder func adaptiveInitialTopScrollAnchor() -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            defaultScrollAnchor(.top, for: .initialOffset)
        } else {
            defaultScrollAnchor(.top)
        }
    }

    /// Vibrancy-aware capsule button for actions inside Liquid Glass / Material surfaces.
    /// Avoids glass-on-glass nesting while adapting foreground and border legibility over
    /// both dark and light photo backdrops in every accent (including monochrome).
    func capsuleActionButton(selected: Bool = false) -> some View {
        buttonStyle(CapsuleActionButtonStyle(selected: selected))
    }

    /// Circular vibrancy-aware icon button for controls nested inside glass/material inspectors
    /// and popovers, matching the `44 × 44` touch footprint without glass-on-glass nesting.
    func panelIconButton() -> some View {
        buttonStyle(PanelIconButtonStyle())
    }
}

struct PanelIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(
                isEnabled ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.secondary.opacity(0.55))
            )
            .frame(width: 30, height: 30)
            .background {
                Circle()
                    .fill(
                        Color.primary.opacity(
                            isEnabled ? (configuration.isPressed ? 0.16 : 0.09) : 0.03))
                    .overlay {
                        Circle().strokeBorder(
                            Color.primary.opacity(isEnabled ? 0.22 : 0.08),
                            lineWidth: 0.75)
                    }
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .frame(width: 34, height: 34)
            .contentShape(Rectangle().inset(by: -5))
    }
}

struct CapsuleActionButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        CapsuleActionSurface(selected: selected, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

struct CapsuleActionSurface<Content: View>: View {
    var selected = false
    var isPressed = false
    @ViewBuilder let content: () -> Content
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appAccent) private var accent

    var body: some View {
        content()
            .font(.footnote.weight(selected ? .semibold : .medium))
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minHeight: 30)
            .foregroundStyle(
                selected
                    ? AnyShapeStyle(.onAccent)
                    : (isEnabled
                        ? AnyShapeStyle(Color.primary)
                        : AnyShapeStyle(Color.secondary.opacity(0.55)))
            )
            .background {
                if selected {
                    Capsule().fill(accent.color)
                } else if isEnabled {
                    Capsule()
                        .fill(Color.primary.opacity(isPressed ? 0.16 : 0.09))
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.75)
                        }
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.03))
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                        }
                }
            }
            .opacity(isPressed ? 0.85 : 1)
            .contentShape(.capsule)
    }
}

/// Shared circular dismiss control for modal sheets, preserving the localized "Done" label.
struct SheetDismissButton: View {
    let action: () -> Void
    var body: some View {
        Button(
            String(localized: "common.done", defaultValue: "Done"),
            systemImage: "xmark", action: action
        )
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
    }
}
