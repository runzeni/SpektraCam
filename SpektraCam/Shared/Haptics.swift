import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Centralized tactile feedback honoring the user's System haptic setting.
nonisolated enum Haptics {
    static let enabledKey = "app.hapticsEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    @MainActor static func selection() {
        #if canImport(UIKit)
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    #if canImport(UIKit)
    @MainActor static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    @MainActor static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
    #else
    enum ImpactStyle { case light, medium, rigid, soft }
    enum NotificationType { case success, warning, error }
    @MainActor static func impact(_ style: ImpactStyle = .light) {}
    @MainActor static func notification(_ type: NotificationType) {}
    #endif
}
