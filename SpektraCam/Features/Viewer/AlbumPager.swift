import SwiftUI
import UIKit

/// UIKit owns page transitions. Selection changes only when a swipe completes.
struct AlbumPager: UIViewControllerRepresentable {
    let photos: [LibraryPhoto]
    let images: LibraryImages
    @Binding var selection: UUID
    var bottomInset: CGFloat = 132
    var zoomedBottomInset: CGFloat = 132
    var usePortraitReference = true
    var showOriginal = false

    fileprivate struct ViewportStyle: Equatable {
        var bottomInset: CGFloat
        var zoomedBottomInset: CGFloat
        var usePortraitReference: Bool
        var showOriginal: Bool
    }
    private var viewportStyle: ViewportStyle {
        ViewportStyle(
            bottomInset: bottomInset,
            zoomedBottomInset: zoomedBottomInset,
            usePortraitReference: usePortraitReference,
            showOriginal: showOriginal)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(
            transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.view.backgroundColor = .clear
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        context.coordinator.showSelection(in: controller)
        return controller
    }
    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncPages(photos: photos, style: viewportStyle)
        context.coordinator.showSelection(in: controller)
    }
    static func dismantleUIViewController(
        _ controller: UIPageViewController, coordinator: Coordinator
    ) {
        controller.dataSource = nil
        controller.delegate = nil
        coordinator.pages.removeAll()
    }
    final class Page: UIHostingController<AlbumPhotoPage> {
        let photoID: UUID
        var renderKey: String
        fileprivate var style: ViewportStyle
        fileprivate init(
            photo: LibraryPhoto, images: LibraryImages, style: ViewportStyle
        ) {
            photoID = photo.id
            renderKey = photo.renderKey
            self.style = style
            super.init(
                rootView: AlbumPhotoPage(
                    photo: photo, images: images, bottomInset: style.bottomInset,
                    zoomedBottomInset: style.zoomedBottomInset,
                    usePortraitReference: style.usePortraitReference,
                    showOriginal: style.showOriginal))
            view.backgroundColor = .clear
        }
        @MainActor required dynamic init?(coder: NSCoder) {
            fatalError("init(coder:) is unavailable")
        }
    }
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate
    {
        var parent: AlbumPager
        var pages: [UUID: Page] = [:]
        private var transitioning = false
        private var requestedDuringTransition: UUID?
        private var transitionSelection: UUID?
        init(_ parent: AlbumPager) { self.parent = parent }
        fileprivate func syncPages(photos: [LibraryPhoto], style: ViewportStyle) {
            for (id, page) in pages where page.style != style {
                guard let photo = photos.first(where: { $0.id == id }) else { continue }
                page.style = style
                page.renderKey = photo.renderKey
                page.rootView = AlbumPhotoPage(
                    photo: photo, images: parent.images, bottomInset: style.bottomInset,
                    zoomedBottomInset: style.zoomedBottomInset,
                    usePortraitReference: style.usePortraitReference,
                    showOriginal: style.showOriginal)
            }
        }
        private func page(_ photo: LibraryPhoto) -> Page {
            let style = parent.viewportStyle
            if let page = pages[photo.id] {
                if page.renderKey != photo.renderKey || page.style != style {
                    page.renderKey = photo.renderKey
                    page.style = style
                    page.rootView = AlbumPhotoPage(
                        photo: photo, images: parent.images, bottomInset: style.bottomInset,
                        zoomedBottomInset: style.zoomedBottomInset,
                        usePortraitReference: style.usePortraitReference,
                        showOriginal: style.showOriginal)
                }
                return page
            }
            let page = Page(photo: photo, images: parent.images, style: style)
            pages[photo.id] = page
            return page
        }
        func showSelection(in controller: UIPageViewController) {
            guard !transitioning else {
                if parent.selection != transitionSelection {
                    requestedDuringTransition = parent.selection
                }
                return
            }
            guard let photo = parent.photos.first(where: { $0.id == parent.selection }) else {
                return
            }
            let target = page(photo)
            guard (controller.viewControllers?.first as? Page)?.photoID != photo.id else { return }
            // Filmstrip taps are immediate; they never overlap a native swipe animation.
            controller.setViewControllers([target], direction: .forward, animated: false)
            trim(around: photo.id)
        }
        private func trim(around id: UUID) {
            guard let index = parent.photos.firstIndex(where: { $0.id == id }) else { return }
            let ids = Set(
                parent.photos[max(0, index - 1)...min(parent.photos.count - 1, index + 1)].map(\.id)
            )
            pages = pages.filter { ids.contains($0.key) }
        }
        func pageViewController(
            _ controller: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            neighbor(of: viewController, offset: -1)
        }
        func pageViewController(
            _ controller: UIPageViewController, viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            neighbor(of: viewController, offset: 1)
        }
        private func neighbor(of controller: UIViewController, offset: Int) -> Page? {
            guard let current = controller as? Page,
                let index = parent.photos.firstIndex(where: { $0.id == current.photoID }),
                parent.photos.indices.contains(index + offset)
            else { return nil }
            return page(parent.photos[index + offset])
        }
        func pageViewController(
            _ controller: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            transitioning = true
            transitionSelection = parent.selection
            requestedDuringTransition = nil
        }
        func pageViewController(
            _ controller: UIPageViewController, didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController], transitionCompleted completed: Bool
        ) {
            transitioning = false
            guard let visible = controller.viewControllers?.first as? Page else { return }
            let requested = requestedDuringTransition
            requestedDuringTransition = nil
            transitionSelection = nil
            if let requested {
                parent.selection = requested
                showSelection(in: controller)
            } else {
                parent.selection = visible.photoID
                trim(around: visible.photoID)
            }
        }
    }
}
