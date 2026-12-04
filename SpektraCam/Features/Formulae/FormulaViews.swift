import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import UniformTypeIdentifiers

extension Formula {
    /// Why a formula cannot be applied here, or nil when it can.
    @MainActor func problem(luts: LUTLibrary) -> String? {
        if parts.isEmpty {
            return String(
                localized: "formula.error.newer",
                defaultValue: "This formula needs a newer version of SpektraCam.")
        }
        guard let missing = missingLUTs(installed: Set(luts.items.map(\.id))).first else { return nil }
        return missing.name.isEmpty
            ? String(localized: "formula.lut_missing_unnamed", defaultValue: "Needs a LUT that is not installed")
            : String(localized: "formula.lut_missing", defaultValue: "Needs LUT: \(missing.name)")
    }
    /// "F·C200 → F·CA II", or the parts alone when there is no Look.
    @MainActor func summary(luts: LUTLibrary) -> String {
        guard parts.contains(.look) else {
            if parts == [.frame], recipe.crop.hasPortableFrame {
                return "\(EditRecipe.Part.frame.title) · \(recipe.crop.aspect.title)"
            }
            return parts.map(\.title).joined(separator: " · ")
        }
        if recipe.look.enabled, recipe.look.mode == .lut {
            // A LUT that is not installed is still named, from the formula's own record of it.
            let names = recipe.look.activeSlots.compactMap { slot -> String? in
                guard let id = slot.id else { return nil }
                return luts.name(id) ?? self.luts.first { $0.id == id }?.name ?? ""
            }.filter { !$0.isEmpty }
            return (["3D LUT"] + names).joined(separator: " · ")
        }
        let names = recipe.lookNames(luts: luts)
        return [names.film, names.print].compactMap { $0 }.joined(separator: " → ")
    }
}

/// Saved formulae in the information panel: tap one to apply it, import one, or save the current look.
struct FormulaStrip: View {
    let library: PhotoLibrary
    /// The photo to preview each formula on. Nil shows names only: while the editor is open
    /// it owns the renderer, and library images wait.
    var photo: LibraryPhoto? = nil
    var activeFormulaID: UUID? = nil
    var canSave = true
    var canImport = true
    let identifier: String
    var importer: Binding<FormulaImportController>? = nil
    let apply: (Formula) -> Void
    let save: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    sectionTitle.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    importButton.fixedSize(horizontal: true, vertical: false)
                    saveButton.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle
                    HStack(spacing: 8) {
                        importButton.fixedSize(horizontal: true, vertical: false)
                        saveButton.fixedSize(horizontal: true, vertical: false)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle
                    importButton
                    saveButton
                }
            }
            if library.formulae.allItems.isEmpty {
                Text(
                    String(
                        localized: "formula.strip_hint",
                        defaultValue: "Save this look to use it again on other photos.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(library.formulae.allOrdered) { formula in
                            let problem = formula.problem(luts: library.luts)
                            formulaButton(formula, problem: problem)
                                .disabled(problem != nil)
                                .accessibilityLabel(formula.name)
                                .accessibilityValue(problem ?? "")
                                .accessibilityIdentifier(identifier + ".formula." + formula.name)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sectionTitle: some View {
        Text(String(localized: "formula.formulae", defaultValue: "Formulae"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var importButton: some View {
        if let importer {
            Menu {
                FormulaImportMenuItems(controller: importer, identifierPrefix: identifier + ".formula")
            } label: {
                CapsuleActionSurface {
                    Text(String(localized: "formula.import_action", defaultValue: "Import Formula"))
                }
            }
            .disabled(!canImport)
            .accessibilityIdentifier(identifier + ".formula.import")
        }
    }

    private var saveButton: some View {
        Button(String(localized: "formula.save_as", defaultValue: "Save as Formula…"), action: save)
            .capsuleActionButton()
            .disabled(!canSave).accessibilityIdentifier(identifier + ".formula.save")
    }

    @ViewBuilder private func formulaButton(_ formula: Formula, problem: String?) -> some View {
        let isActive = activeFormulaID == formula.id
        let isFavorite = library.formulae.favorites.contains(formula.id)
        if let photo {
            Button {
                apply(formula)
            } label: {
                tile(formula, photo: photo, problem: problem, isActive: isActive, isFavorite: isFavorite)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                apply(formula)
            } label: {
                HStack(spacing: 4) {
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                            .accessibilityHidden(true)
                    }
                    Text(formula.name)
                }
            }
            .capsuleActionButton(selected: isActive)
        }
    }

    private func tile(
        _ formula: Formula, photo: LibraryPhoto, problem: String?, isActive: Bool, isFavorite: Bool
    ) -> some View {
        VStack(spacing: 4) {
            Group {
                if problem == nil, let preview = library.preview(photo, applying: formula) {
                    PhotoThumbnail(photo: preview, images: library.images, showsBadges: false)
                } else {
                    Color(uiColor: .secondarySystemBackground).overlay {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 56, height: 70).clipShape(.rect(cornerRadius: 6))
            .overlay {
                if isActive {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.yellow)
                        .shadow(color: .black.opacity(0.45), radius: 1, y: 0.5)
                        .padding(3)
                        .accessibilityHidden(true)
                }
            }
            Text(formula.name)
                .font(.caption2)
                .foregroundStyle(problem == nil ? Color.primary : Color.secondary)
                .lineLimit(1)
                .frame(width: 64)
        }
        .contentShape(.rect)
    }
}

/// Name a formula and choose what it carries (Look, Frame, Darkroom).
/// Scene exposure, white balance, and rotation stay with each photo.
struct SaveFormulaSheet: View {
    private static let saveableParts: [EditRecipe.Part] = [.look, .frame, .darkroom]
    private struct SaveConflict {
        let existing: Formula
        let alternativeName: String
    }

    let library: PhotoLibrary
    let recipe: EditRecipe
    let neutralTemperature: Double?
    var onSaved: ((Formula) -> Void)? = nil
    @State private var name: String
    @State private var note: String
    @State private var selection: Set<EditRecipe.Part>
    @State private var saving = false
    @State private var conflict: SaveConflict?
    @State private var failure: String?
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss
    private let available: [EditRecipe.Part]

    init(
        library: PhotoLibrary, recipe: EditRecipe, neutralTemperature: Double? = nil,
        onSaved: ((Formula) -> Void)? = nil
    ) {
        self.library = library
        self.recipe = recipe
        self.neutralTemperature = neutralTemperature
        self.onSaved = onSaved
        let availableParts = LookClip(recipe)
            .parts(neutralTemperature: neutralTemperature)
            .filter { $0 != .exposure }
        available = availableParts
        let lookEdited = recipe.hasEditedLook
        let frameEdited = availableParts.contains(.frame)
        let darkroomEdited = availableParts.contains(.darkroom)
        var initial: Set<EditRecipe.Part> = []
        if lookEdited || (!frameEdited && !darkroomEdited) { initial.insert(.look) }
        if frameEdited { initial.insert(.frame) }
        if darkroomEdited { initial.insert(.darkroom) }
        _selection = State(initialValue: initial)
        if let appliedID = recipe.appliedFormula?.id,
            let existing = library.formulae.items.first(where: { $0.id == appliedID })
        {
            _name = State(initialValue: existing.name)
            _note = State(initialValue: existing.note)
        } else {
            _name = State(initialValue: "")
            _note = State(initialValue: "")
        }
    }
    private var chosen: Set<EditRecipe.Part> { selection.intersection(available) }

    var body: some View {
        let names = recipe.lookNames(luts: library.luts)
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "formula.name", defaultValue: "Name"), text: $name)
                        .focused($naming).submitLabel(.done)
                        .accessibilityIdentifier("formula.save.name")
                    TextField(
                        String(localized: "formula.notes", defaultValue: "Notes"), text: $note, axis: .vertical
                    )
                    .lineLimit(1...4).accessibilityIdentifier("formula.save.note")
                } footer: {
                    Text([names.film, names.print].compactMap { $0 }.joined(separator: " → "))
                }
                Section {
                    PartToggles(
                        parts: Self.saveableParts, available: available, selection: $selection,
                        identifier: "formula.save.part")
                } header: {
                    Text(String(localized: "formula.include", defaultValue: "Include"))
                } footer: {
                    Text(
                        String(
                            localized: "formula.save.framing_note",
                            defaultValue: "Scene exposure, white balance, and rotation stay with each photo."))
                }
            }
            .navigationTitle(String(localized: "formula.new", defaultValue: "New Formula"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(
                        String(localized: "common.cancel", defaultValue: "Cancel"), systemImage: "xmark"
                    ) { dismiss() }.labelStyle(.iconOnly).buttonBorderShape(.circle)
                        .accessibilityIdentifier("formula.save.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save", defaultValue: "Save"), action: attemptSave)
                        .disabled(
                            saving || chosen.isEmpty
                                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                        .accessibilityIdentifier("formula.save.confirm")
                }
            }
            .onAppear { naming = true }
            .alert(
                conflict.map {
                    String(
                        localized: "formula.conflict.title",
                        defaultValue: "“\($0.existing.name)” Already Exists")
                } ?? "",
                isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
                presenting: conflict
            ) { item in
                Button(
                    String(
                        localized: "formula.conflict.update",
                        defaultValue: "Update “\(item.existing.name)”")
                ) {
                    commitUpdate(item.existing)
                }
                .accessibilityIdentifier("formula.save.conflict.update")
                Button(
                    String(
                        localized: "formula.conflict.save_copy",
                        defaultValue: "Save as “\(item.alternativeName)”")
                ) {
                    commitSaveNew(named: item.alternativeName)
                }
                .accessibilityIdentifier("formula.save.conflict.copy")
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
                    .accessibilityIdentifier("formula.save.conflict.cancel")
            } message: { _ in
                Text(
                    String(
                        localized: "formula.conflict.message",
                        defaultValue: "Update the existing formula or save a new copy."))
            }
            .failureAlert(String(localized: "formula.new", defaultValue: "New Formula"), message: $failure)
        }
        .presentationDetents([.medium, .large])
    }
    private func attemptSave() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let existing = library.formulae.items.first(where: {
            $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            let alt = (try? Formula.uniqueName(trimmed, existing: library.formulae.allItems.map(\.name)))
                ?? "\(trimmed)_1"
            conflict = SaveConflict(existing: existing, alternativeName: alt)
            return
        }
        commitSaveNew(named: trimmed)
    }
    private func commitSaveNew(named targetName: String) {
        saving = true
        Task {
            do {
                let references = library.luts.items.map { Formula.LUT(id: $0.id, name: $0.name, size: $0.size) }
                let saved = try await library.formulae.save(
                    Formula(
                        name: targetName, note: note, parts: chosen, from: recipe, luts: references,
                        neutralTemperature: neutralTemperature))
                Haptics.notification(.success)
                onSaved?(saved)
                dismiss()
            } catch { failure = error.localizedDescription }
            saving = false
        }
    }
    private func commitUpdate(_ existing: Formula) {
        saving = true
        Task {
            do {
                let references = library.luts.items.map { Formula.LUT(id: $0.id, name: $0.name, size: $0.size) }
                let updated = try await library.formulae.update(
                    Formula(
                        id: existing.id, created: existing.created,
                        name: existing.name, note: note, parts: chosen, from: recipe, luts: references,
                        neutralTemperature: neutralTemperature))
                Haptics.notification(.success)
                onSaved?(updated)
                dismiss()
            } catch { failure = error.localizedDescription }
            saving = false
        }
    }
}

enum ManagerTab: String, CaseIterable, Identifiable {
    case formulae, luts
    var id: Self { self }
    var title: String {
        switch self {
        case .formulae: String(localized: "formula.formulae", defaultValue: "Formulae")
        case .luts: String(localized: "lut.luts", defaultValue: "LUTs")
        }
    }
}

/// Formulae and the LUTs they may call for: one shared navigation bar so switching tabs
/// preserves UIKit's native sliding segmented control transition.
struct LibraryManagerView: View {
    let library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var tab = ManagerTab.formulae
    @State private var path: [UUID] = []
    @State private var formulaSearch = ""
    @State private var lutSearch = ""

    private var searchBinding: Binding<String> {
        Binding(
            get: { tab == .formulae ? formulaSearch : lutSearch },
            set: { if tab == .formulae { formulaSearch = $0 } else { lutSearch = $0 } }
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch tab {
                case .formulae:
                    FormulaLibraryView(library: library, path: $path, search: $formulaSearch)
                case .luts:
                    LUTLibraryContent(library: library, search: $lutSearch)
                }
            }
            .navigationTitle(tab.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: searchBinding)
            .navigationDestination(for: UUID.self) { FormulaDetailView(library: library, id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "common.close", defaultValue: "Close"), systemImage: "xmark") {
                        dismiss()
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .accessibilityIdentifier(
                        tab == .formulae ? "formula.library.close" : "lut.library.close")
                }
                ToolbarItem(placement: .principal) { ManagerTabPicker(tab: $tab) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ManagerTabPicker: View {
    @Binding var tab: ManagerTab
    var body: some View {
        Picker(String(localized: "formula.manager", defaultValue: "Formulae and LUTs"), selection: $tab) {
            ForEach(ManagerTab.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).frame(minWidth: 160, maxWidth: 220).accessibilityIdentifier("manager.tab")
    }
}

/// The same native list as the LUT manager: search, select, rename, reorder and delete.
struct FormulaLibraryView: View {
    let library: PhotoLibrary
    @Binding var path: [UUID]
    @Binding var search: String
    @State private var selection = Set<UUID>()
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var working = false
    @State private var failure: String?
    @State private var renaming: Formula?
    @State private var name = ""
    @State private var note = ""
    @State private var importer = FormulaImportController()
    private var formulae: FormulaLibrary { library.formulae }
    private var userMatches: [Formula] {
        formulae.items.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }
    private var builtInMatches: [Formula] {
        formulae.builtInItems.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List(selection: $selection) {
            if !userMatches.isEmpty {
                Section(
                    builtInMatches.isEmpty
                        ? ""
                        : String(localized: "formula.section.mine", defaultValue: "My Formulae")
                ) {
                    ForEach(userMatches) { formula in
                        formulaRow(formula, builtIn: false)
                    }
                    .onMove { offsets, destination in
                        guard search.isEmpty, !working else { return }
                        run { try await formulae.move(from: offsets, to: destination) }
                    }
                    .moveDisabled(!search.isEmpty || working)
                }
            }
            if !builtInMatches.isEmpty {
                Section(String(localized: "formula.section.built_in", defaultValue: "Built-in")) {
                    ForEach(builtInMatches) { formula in
                        formulaRow(formula, builtIn: true)
                    }
                }
            }
        }
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .overlay {
            if formulae.allItems.isEmpty {
                ContentUnavailableView(
                    String(localized: "formula.empty", defaultValue: "No Formulae"),
                    systemImage: "flask",
                    description: Text(
                        String(
                            localized: "formula.empty_hint",
                            defaultValue: "Save a look as a formula from a photo’s information panel.")))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    editing
                        ? String(localized: "common.cancel", defaultValue: "Cancel")
                        : String(localized: "common.select", defaultValue: "Select")
                ) {
                    editing.toggle()
                    selection.removeAll()
                }
                .disabled(working || formulae.items.isEmpty)
                .accessibilityIdentifier("formula.library.select")
            }
            ToolbarItem(placement: .bottomBar) {
                // A formula arrives as its file, as a card's code in a picture, or as a link.
                Menu {
                    FormulaImportMenuItems(controller: $importer, identifierPrefix: "formula")
                    if !formulae.hiddenBuiltInIDs.isEmpty {
                        Divider()
                        Button(
                            String(localized: "formula.restore_built_ins", defaultValue: "Restore Built-ins"),
                            systemImage: "arrow.counterclockwise"
                        ) {
                            run { try await formulae.restoreBuiltIns() }
                        }
                    }
                } label: {
                    Label(String(localized: "common.import", defaultValue: "Import"), systemImage: "plus")
                }
                .disabled(working).accessibilityIdentifier("formula.import")
            }
            AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
            AdaptiveToolbarItem(placement: .bottomBar, background: .hidden) {
                Text(
                    String(
                        localized: "formula.item_count",
                        defaultValue: "\(formulae.items.count) formulae")
                )
                .font(.footnote).foregroundStyle(.secondary)
            }
            AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button(
                    String(localized: "common.delete", defaultValue: "Delete"),
                    systemImage: "trash", role: .destructive
                ) { confirmDelete = true }
                .disabled(!editing || selection.isEmpty || working)
                .accessibilityIdentifier("formula.delete")
                .confirmationDialog(
                    String(localized: "formula.delete_confirm", defaultValue: "Delete selected formulae?"),
                    isPresented: $confirmDelete, titleVisibility: .visible
                ) {
                    Button(
                        String(localized: "formula.delete", defaultValue: "Delete Formulae"),
                        role: .destructive
                    ) {
                        let ids = selection
                        run {
                            try await formulae.remove(ids)
                            selection.removeAll()
                            editing = false
                        }
                    }
                } message: {
                    Text(
                        String(
                            localized: "formula.delete_message",
                            defaultValue: "Existing photo edits stay unchanged."))
                }
            }
        }
        .task { do { try await formulae.load() } catch { failure = error.localizedDescription } }
        .formulaImportHost(library: library, controller: $importer)
        .alert(
            String(localized: "formula.rename", defaultValue: "Rename Formula"),
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField(String(localized: "formula.name", defaultValue: "Name"), text: $name)
                .accessibilityIdentifier("formula.rename.name")
            TextField(String(localized: "formula.notes", defaultValue: "Notes"), text: $note)
                .accessibilityIdentifier("formula.rename.note")
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {
                renaming = nil
            }
            Button(String(localized: "common.save", defaultValue: "Save")) {
                guard let formula = renaming else { return }
                let (newName, newNote) = (name, note)
                renaming = nil
                run { try await formulae.rename(formula.id, name: newName, note: newNote) }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .failureAlert(String(localized: "formula.formulae", defaultValue: "Formulae"), message: $failure)
    }
    @ViewBuilder private func formulaRow(_ formula: Formula, builtIn: Bool) -> some View {
        if editing && !builtIn {
            row(formula).tag(formula.id)
        } else {
            let favorite = formulae.favorites.contains(formula.id)
            Button {
                path.append(formula.id)
            } label: {
                HStack {
                    row(formula)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary).accessibilityIdentifier("formula.row." + formula.name)
            .contextMenu {
                ShareLink(
                    item: formulae.file(formula),
                    preview: SharePreview(formula.name, image: Image(systemName: "flask"))
                ) {
                    Label(
                        String(localized: "export.share", defaultValue: "Share"),
                        systemImage: "square.and.arrow.up")
                }
                if !builtIn {
                    Button(String(localized: "lut.rename", defaultValue: "Rename"), systemImage: "pencil") {
                        rename(formula)
                    }
                }
                Button(
                    String(localized: "formula.duplicate", defaultValue: "Duplicate"),
                    systemImage: "plus.square.on.square"
                ) {
                    run {
                        try await formulae.duplicate(formula.id)
                    }
                }
                favoriteButton(formula, favorite)
                if builtIn {
                    Button(
                        String(localized: "formula.hide", defaultValue: "Hide"),
                        systemImage: "eye.slash",
                        role: .destructive
                    ) {
                        run { try await formulae.setHiddenBuiltIn(formula.id, true) }
                    }
                }
            }
            .swipeActions(edge: .trailing) {
                if builtIn {
                    Button(String(localized: "formula.hide", defaultValue: "Hide")) {
                        run { try await formulae.setHiddenBuiltIn(formula.id, true) }
                    }
                    .tint(.gray)
                } else {
                    Button(String(localized: "lut.rename", defaultValue: "Rename")) { rename(formula) }
                        .tint(.gray)
                }
            }
            .swipeActions(edge: .leading) { favoriteButton(formula, favorite).tint(.yellow) }
        }
    }

    private func row(_ formula: Formula) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if formulae.favorites.contains(formula.id) {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                        .accessibilityLabel(String(localized: "formula.favorite", defaultValue: "Favorite"))
                }
                Text(formula.name).lineLimit(2)
            }
            Text(formula.summary(luts: library.luts)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if formula.parts.count > 1 || !formula.parts.contains(.look) {
                Text(formula.parts.map(\.title).joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !formula.note.isEmpty {
                Text(formula.note).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if let problem = formula.problem(luts: library.luts) {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(.orange)
            } else if !formula.unreadable.isEmpty {
                Label(
                    String(
                        localized: "formula.newer_parts",
                        defaultValue: "Some settings need a newer SpektraCam."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption2).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
    private func favoriteButton(_ formula: Formula, _ favorite: Bool) -> some View {
        Button(
            favorite
                ? String(localized: "formula.unfavorite", defaultValue: "Unfavorite")
                : String(localized: "formula.favorite", defaultValue: "Favorite"),
            systemImage: favorite ? "star.slash" : "star"
        ) { run { try await formulae.setFavorite(formula.id, !favorite) } }
    }
    private func rename(_ formula: Formula) {
        name = formula.name
        note = formula.note
        renaming = formula
    }
    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            do { try await work() } catch { failure = error.localizedDescription }
            working = false
        }
    }
}
