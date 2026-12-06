import CoreTransferable
import Foundation
import Observation
import UniformTypeIdentifiers

/// Saved user formulae on disk in the user's order, plus read-only built-in starter presets.
@MainActor @Observable final class FormulaLibrary {
    /// User-saved `.rnformula` files on disk. Built-ins live in `builtInItems` / `allItems`.
    private(set) var items: [Formula] = []
    private(set) var builtInItems: [Formula] = []
    private(set) var hiddenBuiltInIDs: Set<UUID> = []
    private(set) var favorites: Set<UUID> = []
    let directory: URL
    private let store: FormulaFiles

    init(root: URL) {
        directory = root.appendingPathComponent("Formulae", isDirectory: true)
        store = FormulaFiles(directory: directory)
        if BuiltInFormulae.includesBuiltIns() {
            builtInItems = BuiltInFormulae.all
        }
    }
    /// User favourites lead user formulae.
    var ordered: [Formula] {
        items.filter { favorites.contains($0.id) } + items.filter { !favorites.contains($0.id) }
    }
    /// User formulae plus visible built-in starter presets.
    var allItems: [Formula] { items + builtInItems }
    /// Favourites across all formulae (user + built-in) lead, followed by remaining items.
    var allOrdered: [Formula] {
        let combined = allItems
        return combined.filter { favorites.contains($0.id) }
            + combined.filter { !favorites.contains($0.id) }
    }
    /// LUTs a formula calls for. A plain LUT delete keeps them.
    var lutIdentifiers: Set<String> {
        items.reduce(into: Set<String>()) { result, formula in
            if formula.parts.contains(.look) { result.formUnion(formula.recipe.look.activeIdentifiers) }
        }
    }
    func formula(_ id: UUID) -> Formula? {
        items.first { $0.id == id } ?? BuiltInFormulae.all.first { $0.id == id }
    }
    /// The stored file, which is also the file that is shared.
    nonisolated func fileURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(Formula.fileExtension)
    }
    /// Raw `.rnformula` JSON bytes for link/code generation, supporting both user-saved files and built-in presets.
    nonisolated func linkSourceData(for formula: Formula) throws -> Data {
        if BuiltInFormulae.isBuiltIn(formula.id) {
            return try formula.data()
        }
        return try Data(contentsOf: fileURL(formula.id))
    }
    enum Conflict { case replace, keepBoth }
    /// Whether a formula file is new here, already here unchanged, or a different version of
    /// one that is here.
    enum Arrival: Equatable { case new, same, changed }
    func arrival(of data: Data) async -> Arrival {
        guard let formula = try? Formula(data: data, limit: Formula.sharedLimit), self.formula(formula.id) != nil,
            let kept = try? Formula.strippingAttachments(data)
        else { return .new }
        return await store.matches(formula.id, kept) ? .same : .changed
    }
    /// Add a formula file from outside. LUT files it carries are not stored with it; install
    /// them in the LUT library first.
    @discardableResult func add(_ data: Data, conflict: Conflict = .replace) async throws -> UUID {
        let id = try await store.add(data, keepBoth: conflict == .keepBoth)
        try await load()
        return id
    }
    func replaceLUT(in id: UUID, _ old: String, with new: Formula.LUT) async throws {
        try await store.replaceLUT(in: id, old, with: new)
        try await load()
    }

    func load() async throws {
        let saved = try await store.load()
        items = saved.items
        hiddenBuiltInIDs = saved.hiddenBuiltIns
        builtInItems = BuiltInFormulae.includesBuiltIns()
            ? BuiltInFormulae.all.filter { !hiddenBuiltInIDs.contains($0.id) }
            : []
        favorites = saved.favorites.intersection(Set(allItems.map(\.id)))
    }
    @discardableResult func save(_ formula: Formula) async throws -> Formula {
        let saved = try await store.save(formula)
        try await load()
        return saved
    }
    @discardableResult func update(_ formula: Formula) async throws -> Formula {
        guard !BuiltInFormulae.isBuiltIn(formula.id) else { return formula }
        let updated = try await store.update(formula)
        try await load()
        return updated
    }
    func rename(_ id: UUID, name: String, note: String) async throws {
        guard !BuiltInFormulae.isBuiltIn(id) else { return }
        try await store.rename(id, name: name, note: note)
        try await load()
    }
    @discardableResult func duplicate(_ id: UUID, name: String? = nil) async throws -> UUID {
        let copyID: UUID
        if let builtIn = BuiltInFormulae.all.first(where: { $0.id == id }) {
            let unique = try Formula.uniqueName(
                name ?? builtIn.name, existing: allItems.map(\.name))
            let duplicated = try Formula.duplicating(try builtIn.data(), name: unique)
            copyID = try await store.add(duplicated.data, keepBoth: false)
        } else {
            copyID = try await store.duplicate(id, name: name)
        }
        try await load()
        return copyID
    }
    func remove(_ ids: Set<UUID>) async throws {
        let userIDs = ids.filter { !BuiltInFormulae.isBuiltIn($0) }
        guard !userIDs.isEmpty else { return }
        try await store.remove(userIDs)
        try await load()
    }
    func setHiddenBuiltIn(_ id: UUID, _ hidden: Bool) async throws {
        guard BuiltInFormulae.isBuiltIn(id) else { return }
        try await store.setHiddenBuiltIn(id, hidden)
        try await load()
    }
    func restoreBuiltIns() async throws {
        try await store.restoreBuiltIns()
        try await load()
    }
    func setFavorite(_ id: UUID, _ favorite: Bool) async throws {
        try await store.setFavorite(id, favorite)
        try await load()
    }
    func move(from offsets: IndexSet, to destination: Int) async throws {
        var ordered = items
        let moved = offsets.sorted().map { ordered[$0] }
        let target = destination - offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { ordered.remove(at: index) }
        ordered.insert(contentsOf: moved, at: target)
        try await store.reorder(ordered.map(\.id))
        try await load()
    }
}

actor FormulaFiles {
    nonisolated let directory: URL
    private var index: URL { directory.appendingPathComponent("Library.json") }
    private struct Index: Codable {
        var version = 1
        var order: [UUID] = []
        var favorites: [UUID] = []
        var hiddenBuiltIns: [UUID] = []

        enum CodingKeys: String, CodingKey { case version, order, favorites, hiddenBuiltIns }
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            order = try c.decodeIfPresent([UUID].self, forKey: .order) ?? []
            favorites = try c.decodeIfPresent([UUID].self, forKey: .favorites) ?? []
            hiddenBuiltIns = try c.decodeIfPresent([UUID].self, forKey: .hiddenBuiltIns) ?? []
        }
    }
    init(directory: URL) { self.directory = directory }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(Formula.fileExtension)
    }
    private func readIndex() -> Index {
        (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) } ?? Index()
    }
    private func write(_ value: Index) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: index, options: .atomic)
    }
    /// The files are the truth. The index only orders them, so a lost index loses no formula,
    /// and a file this build cannot read stays on disk untouched.
    func load() throws -> (items: [Formula], favorites: Set<UUID>, hiddenBuiltIns: Set<UUID>) {
        let saved = readIndex()
        let hidden = Set(saved.hiddenBuiltIns)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return ([], Set(saved.favorites), hidden)
        }
        var found: [UUID: Formula] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where file.pathExtension == Formula.fileExtension {
            guard let data = try? Data(contentsOf: file), let formula = try? Formula(data: data),
                formula.id.uuidString == file.deletingPathExtension().lastPathComponent
            else { continue }
            found[formula.id] = formula
        }
        var items = saved.order.compactMap { found.removeValue(forKey: $0) }
        items += found.values.sorted { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) }
        return (items, Set(saved.favorites), hidden)
    }
    private func storedUserName(for id: UUID) -> String? {
        guard let data = try? Data(contentsOf: url(id)), let existing = try? Formula(data: data) else {
            return nil
        }
        return existing.name
    }
    private func existingNames(excluding excludedID: UUID? = nil, includeBuiltIns: Bool = true) -> [String] {
        let hidden = Set(readIndex().hiddenBuiltIns)
        var names =
            includeBuiltIns
            ? BuiltInFormulae.all.filter { $0.id != excludedID && !hidden.contains($0.id) }.map(\.name)
            : []
        guard FileManager.default.fileExists(atPath: directory.path),
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)
        else { return names }
        for file in files where file.pathExtension == Formula.fileExtension {
            guard let data = try? Data(contentsOf: file), let formula = try? Formula(data: data),
                formula.id.uuidString == file.deletingPathExtension().lastPathComponent,
                formula.id != excludedID
            else { continue }
            names.append(formula.name)
        }
        return names
    }
    private func preservesExistingUserName(_ id: UUID, proposed: String) -> Bool {
        guard let existing = storedUserName(for: id) else { return false }
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        return existing.caseInsensitiveCompare(trimmed) == .orderedSame
    }
    func save(_ formula: Formula) throws -> Formula {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var copy = formula
        copy.name = try Formula.uniqueName(formula.name, existing: existingNames(excluding: formula.id))
        try copy.data().write(to: url(copy.id), options: .atomic)
        var saved = readIndex()
        if !saved.order.contains(copy.id) { saved.order.append(copy.id) }
        try write(saved)
        return copy
    }
    func update(_ formula: Formula) throws -> Formula {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var copy = formula
        let keepExistingName = preservesExistingUserName(formula.id, proposed: formula.name)
        copy.name = try Formula.uniqueName(
            formula.name,
            existing: existingNames(excluding: formula.id, includeBuiltIns: !keepExistingName))
        try copy.data().write(to: url(copy.id), options: .atomic)
        var saved = readIndex()
        if !saved.order.contains(copy.id) { saved.order.append(copy.id) }
        try write(saved)
        return copy
    }
    func rename(_ id: UUID, name: String, note: String) throws {
        let keepExistingName = preservesExistingUserName(id, proposed: name)
        let unique = try Formula.uniqueName(
            name, existing: existingNames(excluding: id, includeBuiltIns: !keepExistingName))
        let data = try Formula.renaming(Data(contentsOf: url(id)), name: unique, note: note)
        try data.write(to: url(id), options: .atomic)
    }
    func duplicate(_ id: UUID, name: String? = nil) throws -> UUID {
        let raw = try Data(contentsOf: url(id))
        let source = try Formula(data: raw)
        let unique = try Formula.uniqueName(name ?? source.name, existing: existingNames())
        let copy = try Formula.duplicating(raw, name: unique)
        try copy.data.write(to: url(copy.id), options: .atomic)
        var saved = readIndex()
        let position = saved.order.firstIndex(of: id).map { $0 + 1 } ?? saved.order.count
        saved.order.insert(copy.id, at: position)
        try write(saved)
        return copy.id
    }
    func remove(_ ids: Set<UUID>) throws {
        var saved = readIndex()
        saved.order.removeAll(where: ids.contains)
        saved.favorites.removeAll(where: ids.contains)
        try write(saved)
        for id in ids { try? FileManager.default.removeItem(at: url(id)) }
    }
    func matches(_ id: UUID, _ data: Data) -> Bool {
        // A link leaves out non-portable framing; the file it came from is still the same.
        func settings(_ data: Data) -> NSDictionary? {
            guard var file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            FormulaLink.stripNonPortableFraming(&file)
            return file as NSDictionary
        }
        let stored: Data?
        if BuiltInFormulae.isBuiltIn(id) {
            stored = try? BuiltInFormulae.all.first(where: { $0.id == id })?.data()
        } else {
            stored = try? Data(contentsOf: url(id))
        }
        guard let stored, let a = settings(stored), let b = settings(data)
        else { return false }
        return a == b
    }
    func add(_ incoming: Data, keepBoth: Bool) throws -> UUID {
        var data = try Formula.strippingAttachments(incoming)
        var formula = try Formula(data: data)
        if BuiltInFormulae.isBuiltIn(formula.id) {
            let unique = try Formula.uniqueName(formula.name, existing: existingNames())
            let copy = try Formula.duplicating(data, name: unique)
            data = copy.data
            formula = try Formula(data: data)
        } else if FileManager.default.fileExists(atPath: url(formula.id).path) {
            if keepBoth {
                let unique = try Formula.uniqueName(formula.name, existing: existingNames())
                let copy = try Formula.duplicating(data, name: unique)
                data = copy.data
                formula = try Formula(data: data)
            } else {
                let keepExistingName = preservesExistingUserName(formula.id, proposed: formula.name)
                let unique = try Formula.uniqueName(
                    formula.name,
                    existing: existingNames(excluding: formula.id, includeBuiltIns: !keepExistingName))
                if unique != formula.name {
                    data = try Formula.renaming(data, name: unique, note: formula.note)
                    formula = try Formula(data: data)
                }
            }
        } else {
            let unique = try Formula.uniqueName(formula.name, existing: existingNames())
            if unique != formula.name {
                data = try Formula.renaming(data, name: unique, note: formula.note)
                formula = try Formula(data: data)
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(formula.id), options: .atomic)
        var saved = readIndex()
        if !saved.order.contains(formula.id) { saved.order.append(formula.id) }
        try write(saved)
        return formula.id
    }
    func replaceLUT(in id: UUID, _ old: String, with new: Formula.LUT) throws {
        let data = try Formula.replacingLUT(Data(contentsOf: url(id)), old, with: new)
        _ = try Formula(data: data)
        try data.write(to: url(id), options: .atomic)
    }
    func setFavorite(_ id: UUID, _ favorite: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved = readIndex()
        saved.favorites.removeAll { $0 == id }
        if favorite { saved.favorites.append(id) }
        try write(saved)
    }
    func setHiddenBuiltIn(_ id: UUID, _ hidden: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved = readIndex()
        saved.hiddenBuiltIns.removeAll { $0 == id }
        if hidden { saved.hiddenBuiltIns.append(id) }
        try write(saved)
    }
    func restoreBuiltIns() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        var saved = readIndex()
        saved.hiddenBuiltIns.removeAll()
        try write(saved)
    }
    func reorder(_ ids: [UUID]) throws {
        var saved = readIndex()
        saved.order = ids
        try write(saved)
    }
}

extension UTType {
    /// Declared in Configuration/SpektraCam-Info.plist, with the `.rnformula` extension.
    nonisolated static let spektraFormula = UTType(exportedAs: "io.github.runzeni.spektracam.formula")
}

/// A formula as a file for the share sheet. The stored file is sent as it is; LUT files are
/// added only when the sharer chose to carry them.
nonisolated struct FormulaFile: Transferable, Sendable {
    struct Carried: Sendable {
        let name: String
        let url: URL
    }
    let name: String
    let source: URL
    var inlineData: Data? = nil
    var luts: [Carried] = []

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .spektraFormula) { file in
            SentTransferredFile(try file.export())
        }
    }
    /// A copy named after the formula, in a folder of its own so the name is never altered.
    func export() throws -> URL {
        var data = try inlineData ?? Data(contentsOf: source)
        if !luts.isEmpty {
            data = try Formula.attaching(
                data, luts: luts.compactMap { lut in (try? Data(contentsOf: lut.url)).map { (lut.name, $0) } })
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Formula-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.map { "/:\\".contains($0) ? "-" : $0 }
        let url = folder.appendingPathComponent(String(safe)).appendingPathExtension(Formula.fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }
}

extension Formula {
    /// Why a formula cannot be applied here, or nil when it can.
    @MainActor func problem(luts: LUTLibrary) -> String? {
        if parts.isEmpty {
            return String(
                localized: "formula.error.newer",
                defaultValue: "This formula needs a newer version of SpektraCam.")
        }
        guard let missing = missingLUTs(installed: luts.availableIDs).first else { return nil }
        return missing.name.isEmpty
            ? String(localized: "formula.lut_missing_unnamed", defaultValue: "Needs a LUT that is not installed")
            : String(localized: "formula.lut_missing", defaultValue: "Needs LUT: \(missing.name)")
    }
}

extension FormulaLibrary {
    /// The file to share. With `carryingLUTs`, the installed LUT files the look uses go inside it.
    func file(_ formula: Formula, carryingLUTs luts: LUTLibrary? = nil) -> FormulaFile {
        var carried: [FormulaFile.Carried] = []
        if let luts, formula.parts.contains(.look) {
            carried = luts.allAvailableItems.compactMap { item -> FormulaFile.Carried? in
                guard formula.recipe.look.activeIdentifiers.contains(item.id),
                    let url = luts.fileURL(for: item.id)
                else { return nil }
                return .init(name: item.name, url: url)
            }
        }
        return FormulaFile(
            name: formula.name, source: fileURL(formula.id),
            inlineData: BuiltInFormulae.isBuiltIn(formula.id) ? try? formula.data() : nil,
            luts: carried)
    }
}
