import Foundation

/// Device-scaled Undo history depth and in-RAM settled preview frame cache policy.
nonisolated enum UndoHistorySettings {
    static let storageKey = "performance.maxUndoSteps"

    enum Preset: String, CaseIterable, Identifiable, Sendable {
        case automatic = "auto"
        case steps25 = "25"
        case steps50 = "50"
        case steps100 = "100"
        case steps200 = "200"

        var id: Self { self }

        var explicitSteps: Int? {
            switch self {
            case .automatic: nil
            case .steps25: 25
            case .steps50: 50
            case .steps100: 100
            case .steps200: 200
            }
        }

        func title(automaticSteps: Int = UndoHistorySettings.automaticMaxSteps()) -> String {
            switch self {
            case .automatic:
                String(
                    localized: "about.max_undo_steps.auto",
                    defaultValue: "Automatic (\(automaticSteps))")
            case .steps25: "25"
            case .steps50: "50"
            case .steps100: "100"
            case .steps200: "200"
            }
        }
    }

    static func automaticMaxSteps(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        if physicalMemory < 4_500_000_000 { return 50 }
        if physicalMemory < 6_500_000_000 { return 100 }
        if physicalMemory < 10_000_000_000 { return 150 }
        return 200
    }

    static func automaticFrameCacheLimit(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        if physicalMemory < 4_500_000_000 { return 0 }
        if physicalMemory < 6_500_000_000 { return 2 }
        if physicalMemory < 10_000_000_000 { return 5 }
        return 8
    }

    static var selectedPreset: Preset {
        guard let raw = UserDefaults.standard.string(forKey: storageKey),
            let preset = Preset(rawValue: raw)
        else { return .automatic }
        return preset
    }

    static var maxSteps: Int {
        selectedPreset.explicitSteps ?? automaticMaxSteps()
    }

    static func previewFrameCacheLimit(
        preset: Preset = selectedPreset,
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> Int {
        let deviceCap = automaticFrameCacheLimit(physicalMemory: physicalMemory)
        guard let explicit = preset.explicitSteps else { return deviceCap }
        return min(deviceCap, max(0, explicit / 12))
    }
}

/// Persistent per-photo recipe history. `nil` entries represent the untouched original state.
nonisolated struct PhotoHistorySnapshot: Codable, Equatable, Sendable {
    var renderKey: String
    var undo: [EditRecipe?]
    var redo: [EditRecipe?]

    init(renderKey: String = "original", undo: [EditRecipe?] = [], redo: [EditRecipe?] = []) {
        self.renderKey = renderKey
        self.undo = undo
        self.redo = redo
    }

    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }
    var isEmpty: Bool { undo.isEmpty && redo.isEmpty }

    mutating func trim(maxSteps: Int) {
        let cap = max(1, maxSteps)
        if undo.count > cap {
            undo.removeFirst(undo.count - cap)
        }
        if redo.count > cap {
            redo.removeFirst(redo.count - cap)
        }
    }

    mutating func removeLUTs(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        undo = undo.map { $0?.removingLUTs(ids) }
        redo = redo.map { $0?.removingLUTs(ids) }
    }
}

/// Lazy per-photo LZFSE-compressed sidecar store in `Application Support/SpektraCam/History/`.
/// Never loaded at cold launch and never stores pixel bitmaps on disk.
actor PhotoHistoryStore {
    private static let magic = Data("SCLZ".utf8)
    nonisolated let directory: URL

    init(root: URL, validIDs: Set<UUID>) {
        directory = root.appendingPathComponent("History", isDirectory: true)
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excludedURL = directory
        try? excludedURL.setResourceValues(values)
        if let entries = try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        {
            for file in entries {
                let stem = file.deletingPathExtension().lastPathComponent
                if let id = UUID(uuidString: stem), !validIDs.contains(id) {
                    try? manager.removeItem(at: file)
                }
            }
        }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".lzfse")
    }

    func load(_ id: UUID, expectedRenderKey: String) -> PhotoHistorySnapshot {
        let url = fileURL(for: id)
        guard let raw = try? Data(contentsOf: url, options: .mappedIfSafe), !raw.isEmpty else {
            return PhotoHistorySnapshot(renderKey: expectedRenderKey)
        }
        let jsonData: Data
        if raw.starts(with: Self.magic) {
            let payload = raw.dropFirst(Self.magic.count)
            guard let decompressed = try? (Data(payload) as NSData).decompressed(using: .lzfse) as Data
            else {
                return PhotoHistorySnapshot(renderKey: expectedRenderKey)
            }
            jsonData = decompressed
        } else {
            jsonData = raw
        }
        guard var snapshot = try? JSONDecoder().decode(PhotoHistorySnapshot.self, from: jsonData),
            snapshot.renderKey == expectedRenderKey
        else {
            return PhotoHistorySnapshot(renderKey: expectedRenderKey)
        }
        snapshot.trim(maxSteps: UndoHistorySettings.maxSteps)
        return snapshot
    }

    func save(_ snapshot: PhotoHistorySnapshot, for id: UUID) {
        let url = fileURL(for: id)
        var trimmed = snapshot
        trimmed.trim(maxSteps: UndoHistorySettings.maxSteps)
        if trimmed.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let json = try? encoder.encode(trimmed) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let compressed = try? (json as NSData).compressed(using: .lzfse) as Data {
            var framed = Self.magic
            framed.append(compressed)
            try? framed.write(to: url, options: .atomic)
        } else {
            try? json.write(to: url, options: .atomic)
        }
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    func removeLUTs(_ ids: Set<String>, updatedRenderKeys: [UUID: String] = [:]) {
        guard !ids.isEmpty else { return }
        let manager = FileManager.default
        guard
            let entries = try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return }
        for url in entries where url.pathExtension == "lzfse" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                let raw = try? Data(contentsOf: url, options: .mappedIfSafe), !raw.isEmpty
            else { continue }
            let jsonData: Data
            if raw.starts(with: Self.magic) {
                let payload = raw.dropFirst(Self.magic.count)
                guard let decompressed = try? (Data(payload) as NSData).decompressed(using: .lzfse) as Data
                else { continue }
                jsonData = decompressed
            } else {
                jsonData = raw
            }
            guard var snapshot = try? JSONDecoder().decode(PhotoHistorySnapshot.self, from: jsonData)
            else { continue }
            let before = snapshot
            snapshot.removeLUTs(ids)
            if let nextKey = updatedRenderKeys[id] {
                snapshot.renderKey = nextKey
            }
            if snapshot != before {
                save(snapshot, for: id)
            }
        }
    }
}
