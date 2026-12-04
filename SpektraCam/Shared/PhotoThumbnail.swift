import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One standard circular action size (`44 × 44` visible circle and touch target, matching native
/// navigation bar items) shared across toolbars, floating photo actions, Compare, Loupe, and Crop.
private struct CircularActionSurface<Content: View>: View {
    var selected = false
    var prominent = false
    var destructive = false
    var isPressed = false
    var diameter: CGFloat = 44
    var iconSize: CGFloat = 17
    @ViewBuilder let content: () -> Content
    @Environment(\.isEnabled) private var isEnabled

    private var activeFill: Bool { isEnabled && (prominent || selected) }

    private var foreground: AnyShapeStyle {
        if !isEnabled { return AnyShapeStyle(Color.secondary.opacity(0.42)) }
        if activeFill { return AnyShapeStyle(.onAccent) }
        if destructive { return AnyShapeStyle(Color.red) }
        return AnyShapeStyle(Color.primary)
    }

    var body: some View {
        content()
            .labelStyle(.iconOnly)
            .imageScale(.large)
            .font(.system(size: iconSize, weight: activeFill ? .semibold : .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(foreground)
            .frame(width: diameter, height: diameter)
            .modifier(CircularActionGlassModifier(activeFill: activeFill))
            .scaleEffect(isPressed ? 0.95 : 1.0)
            .opacity(isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .contentShape(.circle)
    }
}

private struct CircularActionGlassModifier: ViewModifier {
    let activeFill: Bool
    @Environment(\.appAccent) private var accent

    func body(content: Content) -> some View {
        if activeFill {
            content
                .background(accent.color, in: .circle)
                .overlay {
                    Circle().strokeBorder(
                        Color.white.opacity(accent == .mono ? 0.14 : 0.22),
                        lineWidth: 0.75
                    )
                }
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        } else if #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(.regularMaterial, in: .circle)
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

private struct PhotoActionButtonStyle: ButtonStyle {
    var selected = false
    var prominent = false
    var diameter: CGFloat = 44
    var iconSize: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        CircularActionSurface(
            selected: selected,
            prominent: prominent,
            destructive: configuration.role == .destructive,
            isPressed: configuration.isPressed,
            diameter: diameter,
            iconSize: iconSize
        ) {
            configuration.label
        }
    }
}

/// Matching `40 × 40` / `44 × 44` circular surface for `Menu` labels (History, Revert, Crop overflow).
struct PhotoActionMenuLabel: View {
    let title: String
    let systemImage: String
    var selected = false
    var prominent = false
    var isPressed = false

    var body: some View {
        CircularActionSurface(selected: selected, prominent: prominent, isPressed: isPressed) {
            Label(title, systemImage: systemImage)
        }
    }
}

extension View {
    func photoActionStyle(selected: Bool = false, prominent: Bool = false) -> some View {
        buttonStyle(PhotoActionButtonStyle(selected: selected, prominent: prominent))
    }
}

/// Reuse the root camera presentation from the library, photo and editor.
private struct CameraActionKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var openCamera: (() -> Void)? {
        get { self[CameraActionKey.self] }
        set { self[CameraActionKey.self] = newValue }
    }
}

struct CameraButton: View {
    var prominent = false
    @Environment(\.openCamera) private var openCamera
    var body: some View {
        Button(
            String(localized: "camera.camera", defaultValue: "Camera"),
            systemImage: "camera"
        ) {
            Haptics.impact(.light)
            openCamera?()
        }
        .buttonStyle(
            PhotoActionButtonStyle(
                prominent: true,
                diameter: prominent ? 52 : 44,
                iconSize: prominent ? 19 : 17
            )
        )
        .disabled(openCamera == nil)
        .accessibilityLabel(String(localized: "camera.camera", defaultValue: "Camera"))
        .accessibilityIdentifier("camera.open")
    }
}

/// A small cached image. Status badges use one style in every gallery cell.
struct PhotoThumbnail: View {
    let photo: LibraryPhoto
    let images: LibraryImages
    var showsBadges = true
    var bypassesPause = false
    var placeholder: UIImage? = nil
    @State private var loaded: (id: UUID, image: UIImage)?
    @State private var failed = false
    private var displayedImage: UIImage? {
        if let loaded, loaded.id == photo.id { return loaded.image }
        return placeholder
    }
    var body: some View {
        Color(uiColor: .secondarySystemBackground)
            .overlay {
                if let image = displayedImage {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .clipped().contentShape(.rect)
            .overlay(alignment: .topLeading) {
                if showsBadges && photo.isRAW { PhotoBadge(text: "RAW").padding(6) }
            }
            .overlay(alignment: .bottomLeading) {
                if showsBadges && photo.isStarred {
                    PhotoBadge(symbol: "star.fill", compact: true)
                        .accessibilityIdentifier("photo.badge.starred")
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showsBadges && photo.hasEdits {
                    PhotoBadge(symbol: PhotoBadge.editedSymbol).padding(6)
                }
            }
            .task(id: "\(photo.id)-\(photo.renderKey)") {
                failed = false
                if let cached = await images.cachedThumbnail(photo) {
                    guard !Task.isCancelled else { return }
                    loaded = (photo.id, UIImage(cgImage: cached))
                    return
                }
                do {
                    let frame = bypassesPause
                        ? try await images.cameraThumbnail(photo)
                        : try await images.image(photo, thumbnail: true)
                    try Task.checkCancellation()
                    loaded = (photo.id, UIImage(cgImage: frame))
                } catch { if !Task.isCancelled { failed = true } }
            }
            .onDisappear { loaded = nil }
            .accessibilityHidden(true)
    }
}

struct PhotoBadge: View {
    static let editedSymbol = "slider.horizontal.3"
    var text: String? = nil
    var symbol: String? = nil
    var compact = false
    var body: some View {
        Group {
            if let text {
                Text(text)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: compact ? 12 : 16, weight: .semibold))
            }
        }
        .accessibilityLabel(
            text ?? String(localized: "photo.edited", defaultValue: "Edited")
        )
        .accessibilityIdentifier(symbol == nil ? "photo.badge.raw" : "photo.badge.edited")
        .font(.system(.caption2, design: .monospaced).weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(minHeight: compact ? 14 : 18)
        .padding(.horizontal, compact ? 4 : 6).padding(.vertical, compact ? 2 : 4)
        .foregroundStyle(.white).background(.black.opacity(0.6), in: .rect(cornerRadius: 4))
    }
}

struct LibraryThumbnail: View {
    let photo: LibraryPhoto
    let images: LibraryImages
    let selecting: Bool
    let selected: Bool
    @Environment(\.appAccent) private var accent
    var body: some View {
        PhotoThumbnail(photo: photo, images: images).aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).symbolRenderingMode(.palette)
                        .foregroundStyle(
                            selected ? AnyShapeStyle(.onAccent) : AnyShapeStyle(.white),
                            selected ? accent.color : .white)
                        .shadow(radius: 2).padding(7)
                }
            }
            .accessibilityHidden(true)
    }
}
