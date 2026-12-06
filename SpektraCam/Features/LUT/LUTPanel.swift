import SwiftUI
import UniformTypeIdentifiers

struct LUTPanel: View {
    let session: EditorSession
    let library: PhotoLibrary
    @State private var picker: Slot?
    private enum Slot: Int, Identifiable {
        case first, second
        var id: Self { self }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                slot(
                    .first, title: String(localized: "lut.lut_1", defaultValue: "LUT 1"),
                    value: session.recipe.look.first)
                slot(
                    .second, title: String(localized: "lut.lut_2", defaultValue: "LUT 2"),
                    value: session.recipe.look.second)
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "lut.effects_preset", defaultValue: "Effects Preset"))
                        .font(.caption.weight(.semibold))
                    Menu {
                        ForEach(FilmStock.films) { stock in
                            Button {
                                session.update(key: "look.effectsStock") {
                                    $0.selectLUTEffectsStock(stock)
                                }
                            } label: {
                                if stock.id == session.recipe.lutEffectsStockID {
                                    Label(stock.name, systemImage: "checkmark")
                                } else {
                                    Text(stock.name)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Text(
                                FilmStock.all.first { $0.id == session.recipe.lutEffectsStockID }?.name
                                    ?? session.recipe.lutEffectsStockID
                            )
                            .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("lut.effectsPreset")
                }
            }
            .padding(.horizontal, WorkspaceGrid.panelHorizontalPadding)
            .padding(.vertical, WorkspaceGrid.panelVerticalPadding)
        }
        .sheet(item: $picker) { slot in
            LUTLibraryView(
                library: library,
                assigned: slot == .first
                    ? session.recipe.look.first.id : session.recipe.look.second.id
            ) { id in
                session.update(key: "look.slot.\(slot.rawValue)") {
                    if slot == .first { $0.look.first.id = id } else { $0.look.second.id = id }
                }
            }
        }
    }
    private func slot(_ slot: Slot, title: String, value: EditRecipe.LUTSlot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold))
            Button {
                picker = slot
            } label: {
                HStack {
                    Text(
                        library.luts.name(value.id)
                            ?? (value.id == nil
                                ? String(localized: "lut.choose_lut", defaultValue: "Choose LUT")
                                : String(
                                    localized: "lut.lut_not_found", defaultValue: "LUT not found"))
                    )
                    .lineLimit(2).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                }
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                        }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lut.slot.\(slot.rawValue)")
            NumericControl(
                title: String(localized: "common.mix", defaultValue: "Mix"),
                value: Binding(
                    get: {
                        (slot == .first
                            ? session.recipe.look.first.mix : session.recipe.look.second.mix)
                            * 100
                    },
                    set: { value in
                        session.update(key: "look.mix.\(slot.rawValue)") {
                            if slot == .first {
                                $0.look.first.mix = value / 100
                            } else {
                                $0.look.second.mix = value / 100
                            }
                        }
                    }), range: 0...100, step: 1, minimum: 0, maximum: 100, unit: "%",
                identifier: "lut.mix.\(slot.rawValue)", defaultValue: slot == .first ? 100 : 0,
                fillOrigin: 0,
                onEditingChanged: {
                    session.setInteraction(key: "look.mix.\(slot.rawValue)", active: $0)
                }
            )
            .disabled(value.id == nil)
        }
    }
}

/// A single native list assigns LUTs and manages the installed files.
struct LUTLibraryView: View {
    let library: PhotoLibrary
    var assigned: String? = nil
    var choose: ((String?) -> Void)? = nil
    @State private var search = ""
    var body: some View {
        NavigationStack {
            LUTLibraryContent(
                library: library, assigned: assigned, choose: choose, search: $search,
                showsCloseButton: true
            )
            .searchable(text: $search)
            .navigationTitle(
                choose == nil
                    ? String(localized: "lut.manager", defaultValue: "LUT Manager")
                    : String(localized: "lut.luts", defaultValue: "LUTs")
            )
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

/// Reusable LUT management list body shared between the standalone sheet and LibraryManagerView.
struct LUTLibraryContent: View {
    let library: PhotoLibrary
    var assigned: String? = nil
    var choose: ((String?) -> Void)? = nil
    @Binding var search: String
    var showsCloseButton = false
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<String>()
    @State private var editing = false
    @State private var showImport = false
    @State private var confirmDelete = false
    @State private var working = false
    @State private var progress = String(
        localized: "lut.updating_luts", defaultValue: "Updating LUTs…")
    @State private var failure: String?
    @State private var renaming: InstalledLUT?
    @State private var name = ""
    private var userMatches: [InstalledLUT] {
        library.luts.items.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        }
    }
    private var builtInMatches: [InstalledLUT] {
        let userIDs = Set(library.luts.items.map(\.id))
        return library.luts.builtInItems.filter {
            !userIDs.contains($0.id)
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        List(selection: $selection) {
            if !editing, let choose {
                Button(String(localized: "lut.none", defaultValue: "None")) {
                    choose(nil)
                    dismiss()
                }.foregroundStyle(.primary)
                    .accessibilityIdentifier("lut.none")
            }
            if !userMatches.isEmpty {
                Section(
                    builtInMatches.isEmpty
                        ? ""
                        : String(localized: "lut.section.mine", defaultValue: "My LUTs")
                ) {
                    ForEach(userMatches) { item in
                        lutRow(item, builtIn: false)
                    }
                    .onMove { offsets, destination in
                        guard search.isEmpty, !working else { return }
                        working = true
                        Task {
                            do { try await library.luts.move(from: offsets, to: destination) } catch {
                                failure = error.localizedDescription
                            }
                            working = false
                        }
                    }
                    .moveDisabled(!search.isEmpty || working)
                }
            }
            if !builtInMatches.isEmpty {
                Section(String(localized: "formula.section.built_in", defaultValue: "Built-in")) {
                    ForEach(builtInMatches) { item in
                        lutRow(item, builtIn: true)
                    }
                }
            }
        }
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .overlay {
            if working {
                ImportProgress(text: progress)
            } else if library.luts.allItems.isEmpty && choose == nil {
                ContentUnavailableView(
                    String(localized: "lut.empty", defaultValue: "No LUTs"),
                    systemImage: "cube.transparent",
                    description: Text(
                        String(
                            localized: "lut.empty_hint",
                            defaultValue: "Import .cube 3D LUT files to use them in Develop.")))
            }
        }
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button(
                        String(localized: "common.close", defaultValue: "Close"), systemImage: "xmark"
                    ) { dismiss() }.labelStyle(.iconOnly)
                        .buttonBorderShape(.circle).accessibilityIdentifier("lut.library.close")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    editing
                        ? String(localized: "common.cancel", defaultValue: "Cancel")
                        : String(localized: "common.select", defaultValue: "Select")
                ) {
                    editing.toggle()
                    selection.removeAll()
                }
                .disabled(working || library.luts.items.isEmpty).accessibilityIdentifier(
                    "lut.library.select")
            }
            ToolbarItem(placement: .bottomBar) {
                if library.luts.hiddenBuiltInIDs.isEmpty {
                    Button(
                        String(localized: "common.import", defaultValue: "Import"),
                        systemImage: "plus"
                    ) { showImport = true }
                    .disabled(working).accessibilityIdentifier("lut.import")
                } else {
                    Menu {
                        Button(
                            String(localized: "library.from_files", defaultValue: "From Files"),
                            systemImage: "folder"
                        ) { showImport = true }
                        Divider()
                        Button(
                            String(localized: "formula.restore_built_ins", defaultValue: "Restore Built-ins"),
                            systemImage: "arrow.counterclockwise"
                        ) {
                            run { try await library.luts.restoreBuiltIns() }
                        }
                    } label: {
                        Label(String(localized: "common.import", defaultValue: "Import"), systemImage: "plus")
                    }
                    .disabled(working).accessibilityIdentifier("lut.import")
                }
            }
            AdaptiveToolbarSpacer(.flexible, placement: .bottomBar)
            AdaptiveToolbarItem(placement: .bottomBar, background: .hidden) {
                Text(
                    String(
                        localized: "lut.item_count",
                        defaultValue: "\(library.luts.items.count) LUTs")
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
                .accessibilityIdentifier("lut.delete")
                .confirmationDialog(
                    String(
                        localized: "lut.delete_confirm",
                        defaultValue: "Delete selected LUTs?"), isPresented: $confirmDelete,
                    titleVisibility: .visible
                ) {
                    Button(
                        String(localized: "lut.delete_luts", defaultValue: "Delete LUTs"),
                        role: .destructive
                    ) { remove() }
                    Button(
                        String(localized: "lut.force_delete", defaultValue: "Force Delete"),
                        role: .destructive
                    ) { remove(force: true) }
                } message: {
                    Text(
                        String(
                            localized: "lut.delete_message",
                            defaultValue: "Delete keeps LUTs used by edits. Force Delete removes all references."
                        )
                    )
                }
            }
        }
        .fileImporter(
            isPresented: $showImport, allowedContentTypes: [.data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .task {
            do { try await library.luts.load() } catch { failure = error.localizedDescription }
        }
        .alert(
            String(localized: "lut.rename_lut", defaultValue: "Rename LUT"),
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField(String(localized: "lut.name", defaultValue: "Name"), text: $name)
                .accessibilityIdentifier("lut.rename.name")
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {
                renaming = nil
            }
            Button(String(localized: "common.save", defaultValue: "Save")) { saveName() }.disabled(
                name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .failureAlert(String(localized: "lut.lut_library", defaultValue: "LUT Library"), message: $failure)
    }
    @ViewBuilder private func lutRow(_ item: InstalledLUT, builtIn: Bool) -> some View {
        if editing && !builtIn {
            row(item).tag(item.id)
        } else {
            let favorite = library.luts.favorites.contains(item.id)
            Group {
                if let choose {
                    Button {
                        choose(item.id)
                        dismiss()
                    } label: {
                        row(item)
                    }
                    .foregroundStyle(.primary)
                } else if !builtIn {
                    Button {
                        rename(item)
                    } label: {
                        row(item)
                    }
                    .foregroundStyle(.primary)
                } else {
                    row(item)
                }
            }
            .accessibilityIdentifier("lut.choose." + item.id)
            .contextMenu {
                if !builtIn {
                    Button(
                        String(localized: "lut.rename", defaultValue: "Rename"),
                        systemImage: "pencil"
                    ) { rename(item) }
                }
                favoriteButton(item, favorite)
                if builtIn {
                    Button(
                        String(localized: "formula.hide", defaultValue: "Hide"),
                        systemImage: "eye.slash",
                        role: .destructive
                    ) {
                        run { try await library.luts.setHiddenBuiltIn(item.id, true) }
                    }
                }
            }
            .swipeActions(edge: .trailing) {
                if builtIn {
                    Button(String(localized: "formula.hide", defaultValue: "Hide")) {
                        run { try await library.luts.setHiddenBuiltIn(item.id, true) }
                    }
                    .tint(.gray)
                } else {
                    Button(String(localized: "lut.rename", defaultValue: "Rename")) {
                        rename(item)
                    }
                    .tint(.gray)
                }
            }
            .swipeActions(edge: .leading) { favoriteButton(item, favorite).tint(.yellow) }
        }
    }
    private func favoriteButton(_ item: InstalledLUT, _ favorite: Bool) -> some View {
        Button(
            favorite
                ? String(localized: "formula.unfavorite", defaultValue: "Unfavorite")
                : String(localized: "formula.favorite", defaultValue: "Favorite"),
            systemImage: favorite ? "star.slash" : "star"
        ) { run { try await library.luts.setFavorite(item.id, !favorite) } }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            do { try await work() } catch { failure = error.localizedDescription }
            working = false
        }
    }
    private func row(_ item: InstalledLUT) -> some View {
        HStack(spacing: 6) {
            if library.luts.favorites.contains(item.id) {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                    .accessibilityLabel(String(localized: "formula.favorite", defaultValue: "Favorite"))
            }
            Text(item.name).lineLimit(2)
            Spacer()
            Text("\(item.size)³").font(.caption2).foregroundStyle(.secondary)
            if item.id == assigned && !editing {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
            }
        }.contentShape(.rect)
    }
    private func importFiles(_ urls: [URL]) {
        working = true
        Task {
            var errors: [String] = []
            for (index, url) in urls.enumerated() {
                progress = String(
                    localized: "common.import_progress",
                    defaultValue: "Importing \(index + 1) of \(urls.count)…")
                do { try await library.luts.importFile(url) } catch {
                    errors.append(url.lastPathComponent + ": " + error.localizedDescription)
                }
            }
            if !errors.isEmpty { failure = errors.joined(separator: "\n") }
            working = false
        }
    }
    private func rename(_ item: InstalledLUT) {
        name = item.name
        renaming = item
    }
    private func saveName() {
        guard let item = renaming else { return }
        let value = name
        progress = String(localized: "lut.renaming_lut", defaultValue: "Renaming LUT…")
        working = true
        Task {
            do { try await library.luts.rename(item.id, name: value) } catch {
                failure = error.localizedDescription
            }
            working = false
            renaming = nil
        }
    }
    private func remove(force: Bool = false) {
        progress = String(localized: "lut.deleting_luts", defaultValue: "Deleting LUTs…")
        working = true
        let ids = selection
        // Formulae keep their LUTs on a plain delete. A forced delete leaves the formula
        // asking for the file, and importing it again restores the link.
        let protected = library.usedLUTIdentifiers.union(library.formulae.lutIdentifiers)
        Task {
            do {
                if force {
                    try await library.forceDeleteLUTs(ids)
                } else {
                    try await library.luts.remove(ids, protected: protected)
                }
                selection.removeAll()
                editing = false
            } catch { failure = error.localizedDescription }
            working = false
        }
    }
}
