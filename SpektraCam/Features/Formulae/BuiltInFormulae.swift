import Foundation

/// Curated read-only starter presets distributed with SpektraCam.
nonisolated enum BuiltInFormulae {
    static func includesBuiltIns(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        !(arguments.contains("--ui-test-library") && !arguments.contains("--ui-test-builtins"))
    }

    static let all: [Formula] = []

    static let ids: Set<UUID> = Set(all.map(\.id))

    static func isBuiltIn(_ id: UUID) -> Bool {
        ids.contains(id)
    }
}
