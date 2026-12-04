#if canImport(UIKit)
import SwiftUI
import UIKit

/// Exact-height UICollectionView gallery with deterministic day headers and stepped pinch zoom.
struct LibraryCollectionGrid: UIViewRepresentable {
    let sections: [(day: Date, photos: [LibraryPhoto])]
    let images: LibraryImages
    let formulae: [Formula]
    let installedLUTs: LUTLibrary
    let canPasteLook: Bool
    let showsHeaders: Bool
    let selecting: Bool
    let selection: Set<UUID>
    @Binding var columnCount: Int
    let columnTiers: [Int]
    let scrollRevision: Int
    var headerHorizontalInset: CGFloat = 16
    var bottomContentPadding: CGFloat = 52
    let dayTitle: (Date) -> String
    let onTapPhoto: (UUID) -> Void
    let onSelectPhoto: (UUID) -> Void
    let onToggleStar: (UUID) -> Void
    let onCopyLook: (UUID) -> Void
    let onPasteLook: (UUID) -> Void
    let onApplyFormula: (Formula, UUID) -> Void
    let onDeletePhoto: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UICollectionView {
        let coordinator = context.coordinator
        let layout = UICollectionViewCompositionalLayout { sectionIndex, _ in
            coordinator.sectionLayout(for: sectionIndex)
        }
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.allowsSelection = true
        collectionView.contentInset = UIEdgeInsets(
            top: 0, left: 0, bottom: bottomContentPadding, right: 0)
        collectionView.delegate = coordinator
        collectionView.accessibilityIdentifier = "library.grid"

        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewCell, UUID> {
            cell, _, photoID in
            guard let photo = coordinator.photosByID[photoID] else { return }
            let isSelected = coordinator.parent.selecting && coordinator.parent.selection.contains(photoID)
            cell.contentConfiguration = UIHostingConfiguration {
                LibraryThumbnail(
                    photo: photo, images: coordinator.parent.images,
                    selecting: coordinator.parent.selecting,
                    selected: isSelected)
            }
            .margins(.all, 0)
            cell.isAccessibilityElement = true
            cell.accessibilityTraits = isSelected ? [.button, .selected] : .button
            cell.accessibilityIdentifier = "library.photo.\(photo.id)"
            cell.accessibilityLabel = Self.accessibilitySummary(for: photo)
            cell.accessibilityValue = photo.hasEdits
                ? String(localized: "photo.edited", defaultValue: "Edited")
                : String(localized: "photo.original", defaultValue: "Original")
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { view, _, indexPath in
            let currentSections = coordinator.parent.sections
            guard currentSections.indices.contains(indexPath.section) else { return }
            let title = coordinator.parent.dayTitle(currentSections[indexPath.section].day)
            view.contentConfiguration = UIHostingConfiguration {
                Text(title)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, coordinator.parent.headerHorizontalInset)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
            }
            .margins(.all, 0)
        }

        let dataSource = UICollectionViewDiffableDataSource<Date, UUID>(
            collectionView: collectionView
        ) { cv, indexPath, itemID in
            cv.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: itemID)
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
        coordinator.collectionView = collectionView
        coordinator.dataSource = dataSource

        let pinch = UIPinchGestureRecognizer(
            target: coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = coordinator
        collectionView.addGestureRecognizer(pinch)

        coordinator.applyUpdate(from: self, initial: true)
        return collectionView
    }

    func updateUIView(_ uiView: UICollectionView, context: Context) {
        context.coordinator.applyUpdate(from: self, initial: false)
    }

    private static func accessibilitySummary(for photo: LibraryPhoto) -> String {
        String(
            localized: "library.photo_accessibility_summary",
            defaultValue:
                "\(photo.filename), \(photo.isRAW ? "RAW" : photo.metadata.formatLabel), \(photo.date.formatted(date: .abbreviated, time: .shortened))")
    }

    final class Coordinator: NSObject, UICollectionViewDelegate, UIGestureRecognizerDelegate {
        struct CellState: Equatable {
            let renderKey: String
            let isStarred: Bool
            let selecting: Bool
            let selected: Bool
        }

        var parent: LibraryCollectionGrid
        weak var collectionView: UICollectionView?
        var dataSource: UICollectionViewDiffableDataSource<Date, UUID>?
        var photosByID: [UUID: LibraryPhoto] = [:]
        private var cellStates: [UUID: CellState] = [:]
        private var lastColumns = 0
        private var lastShowsHeaders = true
        private var lastScrollRevision = -1
        private var lastHeaderInset: CGFloat = 16
        private var lastBottomPadding: CGFloat = 52

        init(parent: LibraryCollectionGrid) {
            self.parent = parent
        }

        func sectionLayout(for _: Int) -> NSCollectionLayoutSection {
            let cols = max(1, parent.columnCount)
            let totalSpacing = CGFloat(cols - 1) * 2
            let itemFraction = 1.0 / CGFloat(cols)
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(itemFraction),
                heightDimension: .fractionalHeight(1.0))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupHeight = NSCollectionLayoutDimension.fractionalWidth(itemFraction)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: groupHeight)
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: groupSize, repeatingSubitem: item, count: cols)
            group.interItemSpacing = .fixed(2)
            _ = totalSpacing

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 2
            if parent.showsHeaders {
                let headerSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0),
                    heightDimension: .absolute(44))
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: headerSize,
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top)
                section.boundarySupplementaryItems = [header]
            }
            return section
        }

        func applyUpdate(from next: LibraryCollectionGrid, initial: Bool) {
            let layoutChanged = next.columnCount != lastColumns || next.showsHeaders != lastShowsHeaders
            let headerInsetChanged = !initial && abs(next.headerHorizontalInset - lastHeaderInset) > 0.5
            let bottomPaddingChanged = abs(next.bottomContentPadding - lastBottomPadding) > 0.5
            let scrollRequested = !initial && next.scrollRevision != lastScrollRevision
            self.parent = next
            self.lastColumns = next.columnCount
            self.lastShowsHeaders = next.showsHeaders
            self.lastScrollRevision = next.scrollRevision
            self.lastHeaderInset = next.headerHorizontalInset
            self.lastBottomPadding = next.bottomContentPadding
            if initial || bottomPaddingChanged {
                collectionView?.contentInset.bottom = next.bottomContentPadding
            }

            var map: [UUID: LibraryPhoto] = [:]
            var nextStates: [UUID: CellState] = [:]
            var changedIDs: [UUID] = []

            var snapshot = NSDiffableDataSourceSnapshot<Date, UUID>()
            for section in next.sections {
                snapshot.appendSections([section.day])
                var ids: [UUID] = []
                ids.reserveCapacity(section.photos.count)
                for photo in section.photos {
                    map[photo.id] = photo
                    ids.append(photo.id)
                    let state = CellState(
                        renderKey: photo.renderKey,
                        isStarred: photo.isStarred,
                        selecting: next.selecting,
                        selected: next.selecting && next.selection.contains(photo.id))
                    nextStates[photo.id] = state
                    if let prev = cellStates[photo.id], prev != state {
                        changedIDs.append(photo.id)
                    }
                }
                snapshot.appendItems(ids, toSection: section.day)
            }
            photosByID = map
            cellStates = nextStates

            let validChanged = changedIDs.filter { map[$0] != nil }
            if !validChanged.isEmpty {
                snapshot.reconfigureItems(validChanged)
            }
            if headerInsetChanged {
                snapshot.reloadSections(next.sections.map(\.day))
            }
            dataSource?.apply(snapshot, animatingDifferences: false)

            if layoutChanged, !initial {
                collectionView?.collectionViewLayout.invalidateLayout()
            }
            if scrollRequested, let cv = collectionView {
                cv.layoutIfNeeded()
                cv.setContentOffset(CGPoint(x: 0, y: -cv.adjustedContentInset.top), animated: false)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            guard let id = dataSource?.itemIdentifier(for: indexPath) else { return }
            parent.onTapPhoto(id)
        }

        func collectionView(
            _ collectionView: UICollectionView,
            contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let indexPath = indexPaths.first,
                let id = dataSource?.itemIdentifier(for: indexPath),
                let photo = photosByID[id]
            else { return nil }
            return UIContextMenuConfiguration(identifier: id as NSUUID, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                var actions: [UIMenuElement] = []
                actions.append(
                    UIAction(
                        title: String(localized: "common.select", defaultValue: "Select"),
                        image: UIImage(systemName: "checkmark.circle")
                    ) { _ in self.parent.onSelectPhoto(id) }
                )
                actions.append(
                    UIAction(
                        title: photo.isStarred
                            ? String(localized: "library.unstar", defaultValue: "Unstar")
                            : String(localized: "library.star", defaultValue: "Star"),
                        image: UIImage(systemName: photo.isStarred ? "star.slash" : "star")
                    ) { _ in self.parent.onToggleStar(id) }
                )
                if photo.hasEdits {
                    actions.append(
                        UIAction(
                            title: String(localized: "look.copy", defaultValue: "Copy Look"),
                            image: UIImage(systemName: "slider.horizontal.2.square.on.square")
                        ) { _ in self.parent.onCopyLook(id) }
                    )
                }
                if self.parent.canPasteLook {
                    actions.append(
                        UIAction(
                            title: String(localized: "look.paste", defaultValue: "Paste Look…"),
                            image: UIImage(systemName: "slider.horizontal.2.square.badge.arrow.down")
                        ) { _ in self.parent.onPasteLook(id) }
                    )
                }
                if !self.parent.formulae.isEmpty {
                    let formulaActions = self.parent.formulae.map { formula in
                        let disabled = formula.problem(luts: self.parent.installedLUTs) != nil
                        return UIAction(
                            title: formula.name,
                            attributes: disabled ? .disabled : []
                        ) { _ in self.parent.onApplyFormula(formula, id) }
                    }
                    actions.append(
                        UIMenu(
                            title: String(localized: "formula.apply", defaultValue: "Apply Formula"),
                            image: UIImage(systemName: "flask"),
                            children: formulaActions
                        )
                    )
                }
                actions.append(
                    UIAction(
                        title: String(localized: "common.delete", defaultValue: "Delete"),
                        image: UIImage(systemName: "trash"),
                        attributes: .destructive
                    ) { _ in self.parent.onDeletePhoto(id) }
                )
                return UIMenu(children: actions)
            }
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard recognizer.state == .changed,
                let cv = collectionView,
                !parent.columnTiers.isEmpty
            else { return }
            let tiers = parent.columnTiers
            guard let currentIndex = tiers.firstIndex(of: parent.columnCount)
                ?? tiers.indices.min(by: { abs(tiers[$0] - parent.columnCount) < abs(tiers[$1] - parent.columnCount) })
            else { return }
            let nextIndex: Int?
            if recognizer.scale > 1.28, currentIndex > 0 {
                nextIndex = currentIndex - 1
            } else if recognizer.scale < 0.76, currentIndex + 1 < tiers.count {
                nextIndex = currentIndex + 1
            } else {
                nextIndex = nil
            }
            guard let targetIndex = nextIndex else { return }
            recognizer.scale = 1.0
            let location = recognizer.location(in: cv)
            let anchorID = cv.indexPathForItem(at: location).flatMap { dataSource?.itemIdentifier(for: $0) }
            Haptics.selection()
            parent.columnCount = tiers[targetIndex]
            if let anchorID {
                DispatchQueue.main.async { [weak self, weak cv] in
                    guard let self, let cv, let path = self.dataSource?.indexPath(for: anchorID) else { return }
                    cv.scrollToItem(at: path, at: .centeredVertically, animated: false)
                }
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
#endif
