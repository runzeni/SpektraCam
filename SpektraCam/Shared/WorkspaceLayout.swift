import SwiftUI
import UIKit

/// Shared grid constants keeping outer rails, hang-lines, gutters, and panel radii aligned
/// across Library, PhotoDetailView, EditorView, DarkroomView, and CameraView.
nonisolated enum WorkspaceGrid {
    static let topOverlayOffset: CGFloat = 4
    static let belowBubbleSpacing: CGFloat = 8
    static let stackedBottomGap: CGFloat = 6
    static let sideBySideBottomGap: CGFloat = 8
    static let columnSpacing: CGFloat = 10
    static let inspectorCornerRadius: CGFloat = 22
    static let panelHorizontalPadding: CGFloat = 14
    static let panelVerticalPadding: CGFloat = 12

    static func defaultOuterMargin(width: CGFloat, systemVerticalBar: Bool, isPad: Bool) -> CGFloat {
        if isPad { return 12 }
        if width >= 414 { return 20 }
        return 16
    }
}

/// How the editor and Darkroom arrange themselves in the space they are given.
///
/// The decision follows the container's size, never the device or its orientation: iPad,
/// iPhone Duo's two displays, Split View and Stage Manager all hand the app arbitrary sizes.
/// A space taller than it is wide keeps the iPhone layout, with controls over the bottom of
/// the photo. A space wider than it is tall puts the controls in a column beside the photo
/// and the tools in a rail on the trailing edge.
nonisolated enum WorkspaceLayout: Equatable, Sendable {
    case stacked, sideBySide

    init(_ size: CGSize) {
        self = size.width > size.height && size.width >= 560 ? .sideBySide : .stacked
    }

    /// Width of the controls column: compact to preserve horizontal photo space on Duo and iPad.
    static func panelWidth(in width: CGFloat) -> CGFloat {
        min(320, max(272, (width * 0.28).rounded()))
    }
}

extension View {
    /// Report whether the system is showing its bars vertically along a side, as iPhone Duo
    /// does on its outer display and on its inner display in landscape. Toolbar items made of a
    /// title and a symbol move there on their own; custom views do not.
    @ViewBuilder func onSystemVerticalBar(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 27.1, *) { modifier(VerticalBarProbe(action: action)) } else { self }
    }

    @ViewBuilder func onSystemVerticalBarEdge(_ action: @escaping (HorizontalEdge?) -> Void) -> some View {
        if #available(iOS 27.1, *) { modifier(VerticalBarEdgeProbe(action: action)) } else { self }
    }

    /// Observe the enclosing `UINavigationBar`'s live horizontal button inset so custom overlays
    /// and floating rails lock onto the exact same leading/trailing rail as native bar buttons.
    func onNavigationBarMargin(_ action: @escaping (CGFloat) -> Void) -> some View {
        background(NavigationBarMarginProbe(action: action).allowsHitTesting(false))
    }
}

private struct NavigationBarMarginProbe: UIViewControllerRepresentable {
    let action: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(action: action)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.action = action
        controller.measure()
    }

    final class Controller: UIViewController {
        var action: (CGFloat) -> Void
        private var lastEmitted: CGFloat?
        private var awaitingTransition = false

        init(action: @escaping (CGFloat) -> Void) {
            self.action = action
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            let empty = UIView()
            empty.isUserInteractionEnabled = false
            empty.backgroundColor = .clear
            view = empty
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
                (self: Self, _) in
                self.measure()
            }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            measure()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            measure()
        }

        func measure() {
            guard let navController = navigationController else { return }
            if let coordinator = navController.transitionCoordinator {
                if !awaitingTransition {
                    awaitingTransition = true
                    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                        self?.awaitingTransition = false
                        self?.measure()
                    }
                }
                return
            }
            let navBar = navController.navigationBar
            guard !navBar.isHidden, navBar.bounds.width > 0 else { return }

            var leadingCandidate: CGFloat?
            var trailingCandidate: CGFloat?
            collectBarButtonInsets(
                in: navBar, navBar: navBar,
                leading: &leadingCandidate, trailing: &trailingCandidate)

            guard let rawInset = trailingCandidate ?? leadingCandidate else { return }
            let rounded = (rawInset * 2).rounded() / 2
            if let lastEmitted, abs(lastEmitted - rounded) <= 0.25 { return }
            lastEmitted = rounded
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.action(rounded)
            }
        }

        private func collectBarButtonInsets(
            in view: UIView,
            navBar: UINavigationBar,
            leading: inout CGFloat?,
            trailing: inout CGFloat?
        ) {
            for subview in view.subviews where !subview.isHidden && subview.alpha > 0.01 {
                let isButton = subview is UIControl
                    || String(describing: type(of: subview)).contains("Button")
                if isButton {
                    let frame = subview.convert(subview.bounds, to: navBar)
                    if frame.width >= 36, frame.width <= 160,
                       frame.height >= 28,
                       frame.minY >= -4, frame.maxY <= navBar.bounds.height + 8
                    {
                        let left = frame.minX
                        let right = navBar.bounds.width - frame.maxX
                        if (8...28).contains(left) {
                            leading = leading.map { min($0, left) } ?? left
                        }
                        if (8...28).contains(right) {
                            trailing = trailing.map { min($0, right) } ?? right
                        }
                        continue
                    }
                }
                collectBarButtonInsets(
                    in: subview, navBar: navBar, leading: &leading, trailing: &trailing)
            }
        }
    }
}

@available(iOS 27.1, *)
private struct VerticalBarProbe: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge
    let action: (Bool) -> Void
    func body(content: Content) -> some View {
        content.onChange(of: edge != nil, initial: true) { _, vertical in action(vertical) }
    }
}

@available(iOS 27.1, *)
private struct VerticalBarEdgeProbe: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge
    let action: (HorizontalEdge?) -> Void
    func body(content: Content) -> some View {
        content.onChange(of: edge, initial: true) { _, newEdge in action(newEdge) }
    }
}
