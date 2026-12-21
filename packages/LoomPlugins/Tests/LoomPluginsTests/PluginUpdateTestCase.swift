import CryptoKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import XCTest
@testable import LoomPlugins

@available(macOS 10.15, *)
class PluginUpdateTestCase: PluginArchiveTestCase {
    let id = "org.example.updates"
    let feed = "https://raw.githubusercontent.com/example/plugins/HEAD/index.json"
    let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    struct Setup {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let key: Curve25519.Signing.PrivateKey
        let trust: LoomPluginInstallTrust
    }

    final class FakeNetwork {
        var responses: [String: Data] = [:]
        var requested: [String] = []

        func fetch(_ url: URL, _ limit: Int, _ timeout: TimeInterval, _ complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
            requested.append(url.absoluteString)
            let result: Result<Data, Error> = responses[url.absoluteString].map { $0.count <= limit ? .success($0) : .failure(LoomPluginError.budget("limit")) }
                ?? .failure(LoomPluginError.unavailable("404"))
            DispatchQueue.main.async { complete(result) }
            return {}
        }
    }

    func updateFiles(version: String, grants: [String], engine: String, bot: [String: String]? = nil,
                     updates: [String: String]?) throws -> [String: Data] {
        var manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Updates", "author": "Example", "version": version, "minimumEngineVersion": engine,
            "documents": ["main": "documents/main.loom"],
            "extensions": [["id": "main", "point": "settings", "document": "main", "title": "Updates"]],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Fixture permission"] }
        ]
        if let updates { manifest["updates"] = updates }
        if let bot { manifest["bot"] = bot }
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]),
                "documents/main.loom": Data("Text(\"Updates \(version)\")".utf8)]
    }

    func archive(_ files: [String: Data], key: Curve25519.Signing.PrivateKey) throws -> Data {
        var contents = files
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        contents["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID,
                                                                                   signature: key.signature(for: digest)))
        return try LoomPluginArchive.make(contents)
    }

    func installedUpdate(_ files: () throws -> [String: Data], grants: [String],
                         key: Curve25519.Signing.PrivateKey = Curve25519.Signing.PrivateKey()) throws -> Setup {
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(), verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compile)
        let package = try LoomPluginPackage(archive: archive(files(), key: key), verifier: trust.verifier, compile: compile)
        try registry.install(registry.prepare(package, replaceGrants: true), consent: Set(grants))
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        return Setup(registry: registry, runtime: runtime, key: key, trust: trust)
    }

    func check(_ updater: LoomPluginUpdater, only: String? = nil, manual: Bool = false) -> [String: LoomPluginUpdater.Outcome] {
        let done = expectation(description: "check")
        var outcomes: [String: LoomPluginUpdater.Outcome] = [:]
        updater.check(only, manual: manual) {
            outcomes = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return outcomes
    }
}
