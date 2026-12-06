import Foundation

nonisolated struct InstalledLUT: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    let size: Int
    let importedAt: Date
}

/// Curated read-only starter 3D LUTs distributed with SpektraCam.
nonisolated enum BuiltInLUTs {
    private struct Descriptor: Sendable {
        let id: String
        let name: String
        let resource: String
        let size: Int
    }

    static func includesBuiltIns(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        !(arguments.contains("--ui-test-library") && !arguments.contains("--ui-test-builtins"))
    }

    private static let descriptors: [Descriptor] = [
        Descriptor(
            id: "3c5be1bff3539bd826652c6c5c6cf14ced5dc40094c627eaacdd3a4b5d123471",
            name: "rxnExpired",
            resource: "rxnExpired",
            size: 33),
        Descriptor(
            id: "6ee4ade181dfbe872cd2059f327be1870d28580a57515b4416c9f5a0ba2b88e5",
            name: "rxnInsta",
            resource: "rxnInsta",
            size: 33),
        Descriptor(
            id: "988994c2f8dea5917183dcb26c93bd9aec606490bec2f0245e93c068aad55a16",
            name: "rxnX-Pro",
            resource: "rxnX-Pro",
            size: 33),
        Descriptor(
            id: "16962cd214282bf909cf9eafc586fceda45b1c3bee4f8dd195b2a9074a11eb70",
            name: "rxnYellow",
            resource: "rxnYellow",
            size: 33),
    ]

    static let all: [InstalledLUT] = descriptors.map {
        InstalledLUT(
            id: $0.id, name: $0.name, size: $0.size,
            importedAt: Date(timeIntervalSince1970: 0))
    }

    static let ids: Set<String> = Set(all.map(\.id))

    private static let resourceByID: [String: String] = Dictionary(
        uniqueKeysWithValues: descriptors.map { ($0.id, $0.resource) })

    static func isBuiltIn(_ id: String) -> Bool {
        ids.contains(id)
    }

    static func fileURL(for id: String) -> URL? {
        guard let stem = resourceByID[id] else { return nil }
        if let bundled = Bundle.main.url(forResource: stem, withExtension: "cube") {
            return bundled
        }
        if let nested = Bundle.main.url(forResource: stem, withExtension: "cube", subdirectory: "LUTs") {
            return nested
        }
        // Fallback for standalone Swift check binaries outside an .app bundle.
        let repoFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // LUT
            .deletingLastPathComponent()  // Features
            .deletingLastPathComponent()  // SpektraCam
            .appendingPathComponent("Resources/LUTs/\(stem).cube")
        if FileManager.default.fileExists(atPath: repoFallback.path) {
            return repoFallback
        }
        return nil
    }
}
