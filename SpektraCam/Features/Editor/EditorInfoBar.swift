import SwiftUI

struct EditorInfoBar: View {
    let session: EditorSession
    let showingOriginal: Bool
    var location: String? = nil
    var onInteraction: (() -> Void)? = nil
    var onExpandedChange: ((Bool) -> Void)? = nil
    var maxExpandedHeight: CGFloat = 560
    var look: LookActions? = nil
    var formulae: FormulaStrip? = nil
    @AppStorage(EditorDefaults.compareUsesCropKey) private var compareUsesCrop = true
    var body: some View {
        let titles = EditRecipe.infoTitles(
            session.recipe, luts: session.luts,
            isRAW: session.photo.sourceDescription?.isRAW == true,
            formatLabel: session.photo.metadata.formatLabel)
        let originalStats = compareUsesCrop ? session.croppedOriginalHistogram : session.originalHistogram
        VStack(spacing: 2) {
            PhotoInfoPanel(
                title: titles.title, subtitle: titles.subtitle, metadata: session.photo.metadata,
                location: location,
                histogram: showingOriginal ? originalStats : session.histogram,
                identifier: "editor", onInteraction: onInteraction,
                onExpandedChange: onExpandedChange, maxExpandedHeight: maxExpandedHeight,
                look: look, formulae: formulae)
            if session.previewWasReduced {
                Text(
                    String(
                        localized: "editor.preview_reduced",
                        defaultValue: "Preview reduced to 720 px to fit available memory.")
                )
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
