import SwiftUI
import UIKit

/// The same camera action occupies the trailing corner of every photo workspace.
/// Library keeps its prominent floating camera control.
struct PhotoWorkspaceCameraToolbar: ToolbarContent {
    var body: some ToolbarContent {
        AdaptiveToolbarItem(placement: .topBarTrailing, background: .hidden) { CameraButton() }
    }
}

struct WorkspaceHistoryItem {
    var title: String
    var systemImage: String? = nil
    var identifier: String? = nil
    var isEnabled: Bool = true
    var isDestructive: Bool = false
    var keepsMenuPresented: Bool = false
    var action: () -> Void
}

/// Shared circular history menu trigger for Editor (`History`) and Photos (`Revert`).
/// Navigation-bar items use a UIKit menu button hosting `PhotoActionMenuLabel` so `ToolbarItem`
/// keeps the exact `44 × 44` circle styling; floating controls use a native SwiftUI `Menu`.
struct WorkspaceHistoryMenu: View {
    enum Placement { case floating, navigationBar, systemBar }

    let title: String
    let identifier: String
    var placement: Placement = .floating
    let sections: [[WorkspaceHistoryItem]]

    var body: some View {
        switch placement {
        case .systemBar:
            Menu(title, systemImage: "arrow.uturn.backward") {
                menuSections
            }
            .menuOrder(.fixed)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
        case .floating, .navigationBar:
            ToolbarHistoryMenu(title: title, identifier: identifier, sections: sections)
                .frame(width: 44, height: 44)
        }
    }

    @ViewBuilder private var menuSections: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
            if !section.isEmpty {
                Section {
                    ForEach(Array(section.enumerated()), id: \.offset) { _, item in
                        systemHistoryButton(item)
                    }
                }
            }
        }
    }

    @ViewBuilder private func systemHistoryButton(_ item: WorkspaceHistoryItem) -> some View {
        let base = Group {
            if let systemImage = item.systemImage {
                Button(
                    item.title,
                    systemImage: systemImage,
                    role: item.isDestructive ? .destructive : nil,
                    action: item.action
                )
            } else {
                Button(
                    item.title,
                    role: item.isDestructive ? .destructive : nil,
                    action: item.action
                )
            }
        }
        .disabled(!item.isEnabled)
        .menuActionDismissBehavior(item.keepsMenuPresented ? .disabled : .automatic)

        if let itemIdentifier = item.identifier {
            base.accessibilityIdentifier(itemIdentifier)
        } else {
            base
        }
    }

    /// Unified master History menu shared across Photo page, Editor, and Darkroom.
    static func masterSections(
        canUndo: Bool,
        canRedo: Bool,
        canResetCrop: Bool,
        canResetEditor: Bool,
        canResetDarkroom: Bool,
        canRevertToOriginal: Bool,
        undo: @escaping () -> Void,
        redo: @escaping () -> Void,
        resetCrop: @escaping () -> Void,
        resetEditor: @escaping () -> Void,
        resetDarkroom: @escaping () -> Void,
        revertToOriginal: @escaping () -> Void
    ) -> [[WorkspaceHistoryItem]] {
        [
            [
                WorkspaceHistoryItem(
                    title: String(localized: "editor.undo", defaultValue: "Undo"),
                    systemImage: "arrow.uturn.backward",
                    identifier: "history.undo",
                    isEnabled: canUndo,
                    keepsMenuPresented: true,
                    action: undo
                ),
                WorkspaceHistoryItem(
                    title: String(localized: "editor.redo", defaultValue: "Redo"),
                    systemImage: "arrow.uturn.forward",
                    identifier: "history.redo",
                    isEnabled: canRedo,
                    keepsMenuPresented: true,
                    action: redo
                ),
            ],
            [
                WorkspaceHistoryItem(
                    title: String(localized: "editor.reset_crop", defaultValue: "Reset Crop"),
                    identifier: "crop.reset.menu",
                    isEnabled: canResetCrop,
                    keepsMenuPresented: true,
                    action: resetCrop
                ),
                WorkspaceHistoryItem(
                    title: String(
                        localized: "editor.reset_editor_edits",
                        defaultValue: "Reset Editor Edits"),
                    identifier: "editor.reset",
                    isEnabled: canResetEditor,
                    keepsMenuPresented: true,
                    action: resetEditor
                ),
                WorkspaceHistoryItem(
                    title: String(
                        localized: "darkroom.reset_edits",
                        defaultValue: "Reset Darkroom Edits"),
                    identifier: "darkroom.reset",
                    isEnabled: canResetDarkroom,
                    keepsMenuPresented: true,
                    action: resetDarkroom
                ),
            ],
            [
                WorkspaceHistoryItem(
                    title: String(
                        localized: "library.revert_to_original",
                        defaultValue: "Revert to Original"),
                    identifier: "history.revert",
                    isEnabled: canRevertToOriginal,
                    isDestructive: true,
                    keepsMenuPresented: false,
                    action: revertToOriginal
                ),
            ],
        ]
    }
}

private struct ToolbarHistoryMenu: UIViewRepresentable {
    let title: String
    let identifier: String
    let sections: [[WorkspaceHistoryItem]]

    func makeUIView(context: Context) -> ContainerView {
        ContainerView()
    }

    func updateUIView(_ uiView: ContainerView, context: Context) {
        uiView.configure(
            title: title,
            identifier: identifier,
            isEnabled: context.environment.isEnabled,
            colorScheme: context.environment.colorScheme,
            accent: context.environment.appAccent,
            sections: sections
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ContainerView, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }

    final class ContainerView: UIView {
        private final class HighlightButton: UIButton {
            var onHighlightChanged: ((Bool) -> Void)?
            override var isHighlighted: Bool {
                didSet {
                    if oldValue != isHighlighted { onHighlightChanged?(isHighlighted) }
                }
            }
        }

        private struct ItemDescriptor: Equatable {
            let title: String
            let systemImage: String?
            let identifier: String?
            let isEnabled: Bool
            let isDestructive: Bool
            let keepsMenuPresented: Bool

            init(_ item: WorkspaceHistoryItem) {
                title = item.title
                systemImage = item.systemImage
                identifier = item.identifier
                isEnabled = item.isEnabled
                isDestructive = item.isDestructive
                keepsMenuPresented = item.keepsMenuPresented
            }
        }

        private let hosting = UIHostingController(rootView: AnyView(EmptyView()))
        private let button = HighlightButton(type: .custom)
        private var currentTitle = ""
        private var currentEnabled = true
        private var currentColorScheme: ColorScheme = .dark
        private var currentAccent: AppAccent = .magenta
        private var currentSections: [[WorkspaceHistoryItem]] = []
        private var currentDescriptors: [[ItemDescriptor]]?

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
            backgroundColor = .clear
            hosting.safeAreaRegions = []
            hosting.view.backgroundColor = .clear
            hosting.view.isUserInteractionEnabled = false
            hosting.view.accessibilityElementsHidden = true
            addSubview(hosting.view)

            button.backgroundColor = .clear
            button.showsMenuAsPrimaryAction = true
            button.onHighlightChanged = { [weak self] _ in self?.refreshLabel() }
            addSubview(button)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: CGSize { CGSize(width: 44, height: 44) }

        override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: 44, height: 44) }

        override func layoutSubviews() {
            super.layoutSubviews()
            hosting.view.frame = bounds
            button.frame = bounds
        }

        private func refreshLabel() {
            hosting.rootView = AnyView(
                PhotoActionMenuLabel(
                    title: currentTitle,
                    systemImage: "arrow.uturn.backward",
                    isPressed: button.isHighlighted
                )
                .environment(\.isEnabled, currentEnabled)
                .environment(\.colorScheme, currentColorScheme)
                .environment(\.appAccent, currentAccent)
            )
        }

        private func invokeAction(section: Int, item: Int) {
            guard currentSections.indices.contains(section),
                  currentSections[section].indices.contains(item)
            else { return }
            currentSections[section][item].action()
        }

        private func makeMenu(from descriptors: [[ItemDescriptor]]) -> UIMenu {
            UIMenu(
                title: "",
                identifier: UIMenu.Identifier("workspace.history.root"),
                children: descriptors.enumerated().compactMap { sectionIndex, items in
                    guard !items.isEmpty else { return nil }
                    let actions = items.enumerated().map { itemIndex, descriptor -> UIAction in
                        var attributes: UIMenuElement.Attributes = []
                        if !descriptor.isEnabled { attributes.insert(.disabled) }
                        if descriptor.isDestructive { attributes.insert(.destructive) }
                        if descriptor.keepsMenuPresented { attributes.insert(.keepsMenuPresented) }
                        let actionIdentifier = UIAction.Identifier(
                            descriptor.identifier ?? "workspace.history.item.\(sectionIndex).\(itemIndex)"
                        )
                        let action = UIAction(
                            title: descriptor.title,
                            image: descriptor.systemImage.flatMap { UIImage(systemName: $0) },
                            identifier: actionIdentifier,
                            attributes: attributes
                        ) { [weak self] _ in
                            self?.invokeAction(section: sectionIndex, item: itemIndex)
                        }
                        if let itemIdentifier = descriptor.identifier {
                            action.accessibilityIdentifier = itemIdentifier
                        }
                        return action
                    }
                    return UIMenu(
                        title: "",
                        identifier: UIMenu.Identifier("workspace.history.section.\(sectionIndex)"),
                        options: .displayInline,
                        children: actions
                    )
                }
            )
        }

        func configure(
            title: String,
            identifier: String,
            isEnabled: Bool,
            colorScheme: ColorScheme,
            accent: AppAccent,
            sections: [[WorkspaceHistoryItem]]
        ) {
            currentTitle = title
            currentEnabled = isEnabled
            currentColorScheme = colorScheme
            currentAccent = accent
            currentSections = sections
            refreshLabel()
            button.isEnabled = isEnabled
            button.accessibilityLabel = title
            button.accessibilityIdentifier = identifier

            let descriptors = sections.map { $0.map(ItemDescriptor.init) }
            if descriptors != currentDescriptors || button.menu == nil {
                currentDescriptors = descriptors
                let menu = makeMenu(from: descriptors)
                button.menu = menu
                button.contextMenuInteraction?.updateVisibleMenu { _ in menu }
            }
        }
    }
}
