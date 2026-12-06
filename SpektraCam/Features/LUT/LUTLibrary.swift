import Foundation
import Observation

@MainActor @Observable final class LUTLibrary {
    /// User-imported `.cube` files on disk. Built-ins live in `builtInItems` / `allItems`.
    private(set) var items: [InstalledLUT] = []
    private(set) var builtInItems: [InstalledLUT] = []
    private(set) var hiddenBuiltInIDs: Set<String> = []
    private(set) var favorites: Set<String> = []
    let directory: URL
    private let store: LUTFiles
    private var removalHandlers: [UUID: (Set<String>) -> Void] = [:]
    func registerRemoval(_ owner: UUID, handler: @escaping (Set<String>) -> Void) {
        removalHandlers[owner] = handler
    }
    func clearReferences(to ids: Set<String>) {
        for handler in Array(removalHandlers.values) { handler(ids) }
    }
    private var references: [UUID: Set<String>] = [:]
    func protect(_ owner: UUID, ids: Set<String>) { references[owner] = ids }
    func release(_ owner: UUID) {
        references.removeValue(forKey: owner)
        removalHandlers.removeValue(forKey: owner)
    }
    init(root: URL) {
        directory = root.appendingPathComponent("LUTs", isDirectory: true)
        store = LUTFiles(directory: directory)
        if BuiltInLUTs.includesBuiltIns() {
            builtInItems = BuiltInLUTs.all
        }
    }
    /// User favourites lead user LUTs.
    var ordered: [InstalledLUT] {
        items.filter { favorites.contains($0.id) } + items.filter { !favorites.contains($0.id) }
    }
    /// User LUTs plus visible built-in starter LUTs (deduplicated by content hash).
    var allItems: [InstalledLUT] {
        let userIDs = Set(items.map(\.id))
        return items + builtInItems.filter { !userIDs.contains($0.id) }
    }
    /// Favourites across all visible LUTs lead, followed by remaining items.
    var allOrdered: [InstalledLUT] {
        let combined = allItems
        return combined.filter { favorites.contains($0.id) }
            + combined.filter { !favorites.contains($0.id) }
    }
    /// All resolvable LUTs (user-imported plus bundled built-ins, even if hidden in the manager).
    var allAvailableItems: [InstalledLUT] {
        let userIDs = Set(items.map(\.id))
        let builtIns = BuiltInLUTs.includesBuiltIns()
            ? BuiltInLUTs.all.filter { !userIDs.contains($0.id) }
            : []
        return items + builtIns
    }
    var availableIDs: Set<String> {
        let userIDs = Set(items.map(\.id))
        return BuiltInLUTs.includesBuiltIns() ? userIDs.union(BuiltInLUTs.ids) : userIDs
    }
    func lookup(_ id: String?) -> InstalledLUT? {
        guard let id else { return nil }
        return allAvailableItems.first { $0.id == id }
    }
    func name(_ id: String?) -> String? { lookup(id)?.name }
    nonisolated func fileURL(for id: String) -> URL? {
        let userURL = directory.appendingPathComponent(id).appendingPathExtension("cube")
        if FileManager.default.fileExists(atPath: userURL.path) {
            return userURL
        }
        return BuiltInLUTs.fileURL(for: id)
    }
    func load() async throws {
        let saved = try await store.loadState()
        items = saved.items
        hiddenBuiltInIDs = saved.hiddenBuiltIns
        builtInItems = BuiltInLUTs.includesBuiltIns()
            ? BuiltInLUTs.all.filter { !hiddenBuiltInIDs.contains($0.id) }
            : []
        favorites = saved.favorites.intersection(Set(allItems.map(\.id)))
    }
    @discardableResult func importFile(_ url: URL) async throws -> InstalledLUT {
        let result = try await store.importFile(url)
        try await load()
        return result
    }
    func remove(_ ids: Set<String>, protected: Set<String>) async throws {
        let userIDs = ids.filter { !BuiltInLUTs.isBuiltIn($0) }
        guard !userIDs.isEmpty else { return }
        let used = references.values.reduce(into: protected) { $0.formUnion($1) }
        guard userIDs.isDisjoint(with: used) else { throw LUTFiles.Failure.used }
        try await store.remove(userIDs)
        try await load()
    }
    func rename(_ id: String, name: String) async throws {
        guard !BuiltInLUTs.isBuiltIn(id) else { return }
        try await store.rename(id, name: name)
        try await load()
    }
    func setFavorite(_ id: String, _ favorite: Bool) async throws {
        try await store.setFavorite(id, favorite)
        try await load()
    }
    func setHiddenBuiltIn(_ id: String, _ hidden: Bool) async throws {
        guard BuiltInLUTs.isBuiltIn(id) else { return }
        try await store.setHiddenBuiltIn(id, hidden)
        try await load()
    }
    func restoreBuiltIns() async throws {
        try await store.restoreBuiltIns()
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

actor LUTFiles {
    enum Failure: LocalizedError {
        case used
        var errorDescription: String? {
            String(
                localized: "lut.error.in_use",
                defaultValue:
                    "Keep LUTs that are used by saved edits or Undo. Remove those edits before you delete the LUTs."
            )
        }
    }
    nonisolated let directory: URL
    private var index: URL { directory.appendingPathComponent("Library.json") }
    private struct Index: Codable {
        var version = 1
        var items: [InstalledLUT] = []
        var favorites: [String] = []
        var hiddenBuiltIns: [String] = []

        enum CodingKeys: String, CodingKey { case version, items, favorites, hiddenBuiltIns }
        init(
            version: Int = 1, items: [InstalledLUT] = [],
            favorites: [String] = [], hiddenBuiltIns: [String] = []
        ) {
            self.version = version
            self.items = items
            self.favorites = favorites
            self.hiddenBuiltIns = hiddenBuiltIns
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            items = try c.decodeIfPresent([InstalledLUT].self, forKey: .items) ?? []
            favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
            hiddenBuiltIns = try c.decodeIfPresent([String].self, forKey: .hiddenBuiltIns) ?? []
        }
    }
    init(directory: URL) { self.directory = directory }
    private func readIndex() throws -> Index {
        guard FileManager.default.fileExists(atPath: index.path) else { return Index() }
        let saved = try JSONDecoder().decode(Index.self, from: Data(contentsOf: index))
        guard saved.version == 1, saved.items.allSatisfy({ CubeLUT.validID($0.id) }),
            Set(saved.items.map(\.id)).count == saved.items.count
        else {
            throw CubeLUT.Failure.format(
                String(
                    localized: "lut.error.index_unsupported",
                    defaultValue: "The LUT library index is not supported."))
        }
        return saved
    }
    func loadState() throws -> (items: [InstalledLUT], favorites: Set<String>, hiddenBuiltIns: Set<String>) {
        let saved = try readIndex()
        return (saved.items, Set(saved.favorites), Set(saved.hiddenBuiltIns))
    }
    func load() throws -> [InstalledLUT] {
        try readIndex().items
    }
    func importFile(_ url: URL) throws -> InstalledLUT {
        guard url.pathExtension.lowercased() == "cube" else { throw CubeLUT.Failure.size }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard count <= 16 * 1024 * 1024 else { throw CubeLUT.Failure.size }
        let data = try Data(contentsOf: url)
        let cube = try CubeLUT(data: data, filename: url.lastPathComponent)
        var saved = try readIndex()
        if BuiltInLUTs.includesBuiltIns(),
            let builtIn = BuiltInLUTs.all.first(where: { $0.id == cube.id })
        {
            if saved.hiddenBuiltIns.contains(cube.id) {
                saved.hiddenBuiltIns.removeAll { $0 == cube.id }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try writeIndex(saved)
            }
            return builtIn
        }
        if let index = saved.items.firstIndex(where: { $0.id == cube.id }) {
            if saved.items[index].name == cube.title
                && cube.title.localizedCaseInsensitiveContains("generated")
            {
                saved.items[index].name = url.deletingPathExtension().lastPathComponent
                try writeIndex(saved)
            }
            return saved.items[index]
        }
        let item = InstalledLUT(
            id: cube.id, name: url.deletingPathExtension().lastPathComponent, size: cube.size,
            importedAt: Date())
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(cube.id).appendingPathExtension("cube")
        let existed = FileManager.default.fileExists(atPath: target.path)
        if !existed { try data.write(to: target, options: .atomic) }
        saved.items.append(item)
        do { try writeIndex(saved) } catch {
            if !existed { try? FileManager.default.removeItem(at: target) }
            throw error
        }
        return item
    }
    func remove(_ ids: Set<String>) throws {
        guard ids.allSatisfy(CubeLUT.validID) else { throw CubeLUT.Failure.missing }
        var saved = try readIndex()
        saved.items.removeAll { ids.contains($0.id) }
        saved.favorites.removeAll { ids.contains($0) }
        try writeIndex(saved)
        for id in ids {
            try? FileManager.default.removeItem(
                at: directory.appendingPathComponent(id).appendingPathExtension("cube"))
        }
    }
    func rename(_ id: String, name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else {
            throw CubeLUT.Failure.format(
                String(
                    localized: "lut.error.name_length",
                    defaultValue: "Use a name with 1 to 200 characters."))
        }
        var saved = try readIndex()
        guard let index = saved.items.firstIndex(where: { $0.id == id }) else {
            throw CubeLUT.Failure.missing
        }
        saved.items[index].name = name
        try writeIndex(saved)
    }
    func reorder(_ ids: [String]) throws {
        var saved = try readIndex()
        guard ids.count == saved.items.count, Set(ids) == Set(saved.items.map(\.id)) else {
            throw CubeLUT.Failure.format(
                String(
                    localized: "lut.error.list_changed",
                    defaultValue: "The LUT list changed. Try again."))
        }
        let byID = Dictionary(uniqueKeysWithValues: saved.items.map { ($0.id, $0) })
        saved.items = ids.compactMap { byID[$0] }
        try writeIndex(saved)
    }
    func setFavorite(_ id: String, _ favorite: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved = try readIndex()
        saved.favorites.removeAll { $0 == id }
        if favorite { saved.favorites.append(id) }
        try writeIndex(saved)
    }
    func setHiddenBuiltIn(_ id: String, _ hidden: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved = try readIndex()
        saved.hiddenBuiltIns.removeAll { $0 == id }
        if hidden { saved.hiddenBuiltIns.append(id) }
        try writeIndex(saved)
    }
    func restoreBuiltIns() throws {
        guard FileManager.default.fileExists(atPath: index.path) else { return }
        var saved = try readIndex()
        saved.hiddenBuiltIns.removeAll()
        try writeIndex(saved)
    }
    private func writeIndex(_ value: Index) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: index, options: .atomic)
    }
}
