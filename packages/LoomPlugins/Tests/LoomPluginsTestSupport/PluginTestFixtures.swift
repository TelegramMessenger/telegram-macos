import Foundation
import LoomAssetCore
import XCTest
@_spi(LoomPluginTools) import LoomPluginsCore

open class PluginArchiveTestCase: XCTestCase {
    override open func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }
}

extension XCTestCase {
    public func pluginTestDirectory(prefix: String = "") throws -> URL {
        let temporary = FileManager.default.temporaryDirectory
        let directory = prefix.isEmpty
            ? temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
            : temporary.appendingPathComponent(prefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

public typealias PluginFixtureJSON = [String: Any]

public func pluginFixtureFiles(id: String, name: String, source: String, version: String = "1.0.0",
                        engine: String = "1.0.0", author: String = "Tests", permissions: [PluginFixtureJSON] = [],
                        entries: [PluginFixtureJSON]? = nil, bot: PluginFixtureJSON? = nil,
                        change: (inout PluginFixtureJSON) -> Void = { _ in }) throws -> [String: Data] {
    var manifest: PluginFixtureJSON = [
        "format": 1, "id": id, "name": name, "version": version, "author": author,
        "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
        "permissions": permissions,
        "extensions": entries ?? [["id": "settings", "point": "settings", "document": "main", "title": name]]
    ]
    manifest["bot"] = bot
    change(&manifest)
    return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
            "documents/main.loom": Data(source.utf8)]
}

public func pluginFixturePermissions(_ ids: [String], required: Bool = false, reason: String = "Needed for the test") -> [PluginFixtureJSON] {
    ids.map { ["id": $0, "required": required, "reason": reason] }
}

public func pluginFixturePermissions(_ grants: [String: Bool]) -> [PluginFixtureJSON] {
    grants.sorted { $0.key < $1.key }.map { ["id": $0.key, "required": $0.value, "reason": "Needed for the test"] }
}
