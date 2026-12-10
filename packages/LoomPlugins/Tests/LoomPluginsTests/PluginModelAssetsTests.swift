import AppKit
import CryptoKit
import Foundation
import Loom3D
import LoomAssetServer
import LoomCompiler
import LoomCompilerXPC
import LoomModelPayload
import LoomStore
import LoomTelegramAPI
import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginModelAssetsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private typealias JSON = [String: Any]

    private func makeManifest(
        id: String = "org.example.models3d",
        version: String = "1.0.0",
        assetHashes: [String: String]? = nil,
        background: Bool = false,
        engine: String = "1.0.0",
        permissions: [JSON] = [["id": "assets.3d", "required": false, "reason": "Show the bundled animated character."]]
    ) throws -> Data {
        let entry: JSON = background
            ? ["id": "bg", "point": "timer", "document": "main", "title": "Timer", "interval": 60]
            : ["id": "panel", "point": "settings", "document": "main", "title": "3D Stage"]
        var manifest: JSON = [
            "format": 1,
            "id": id,
            "name": "3D Models Test",
            "version": version,
            "author": "Tests",
            "minimumEngineVersion": engine,
            "documents": ["main": "documents/main.loom"],
            "permissions": permissions,
            "extensions": [entry]
        ]
        if let assetHashes {
            manifest["assetHashes"] = assetHashes
        }
        return try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
    }

    private func validSkinnedPayloadData() -> Data {
        DemoCharacter3D.payload().encoded()
    }

    private func fakeUsdzBytes() -> Data {
        Data([0x50, 0x4b, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00]) + Data("hero-usdz-bytes".utf8)
    }

    private func fakeObjBytes() -> Data {
        Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8)
    }

    private let sceneSource = """
    state clip = "walk"
    state events = 0
    on invoke(input) {}
    on animationEvent(name) { events = events + 1 }
    Scene3D(camera: .perspective(fov: 45, position: [0, 2, 5], target: [0, 1, 0])) {
        Light(.ambient, intensity: 0.6)
        Model("hero.usdz") {
            Mesh(.box).size([0.1, 0.5, 0.1]).attach("rightHand")
        }.play(clip, loop: true, blend: 0.2).id("hero")
    }.frame(height: 240)
    """

    func testUsdzAndObjAssetsRequireIntegrityHashAndIsolatedImporter() throws {
        let usdz = fakeUsdzBytes()
        let obj = fakeObjBytes()
        let usdzHash = LoomPluginPackage.sha256Hex(usdz)
        let objHash = LoomPluginPackage.sha256Hex(obj)
        let payloadData = validSkinnedPayloadData()

        var noHashFiles: [String: Data] = [
            "plugin.json": try makeManifest(),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: noHashFiles, importModel: { _, _, _ in payloadData }))

        var badHashFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/hero.usdz": String(repeating: "0", count: 64)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: badHashFiles, importModel: { _, _, _ in payloadData }))

        let goodFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: [
                "assets/hero.usdz": usdzHash,
                "assets/prop.obj": objHash
            ]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz,
            "assets/prop.obj": obj
        ]

        let savedImporter = LoomPluginPackage.isolatedModelImporter
        LoomPluginPackage.isolatedModelImporter = nil
        defer { LoomPluginPackage.isolatedModelImporter = savedImporter }
        XCTAssertThrowsError(try LoomPluginPackage(files: goodFiles)) { error in
            guard case LoomPluginError.unavailable = error else {
                return XCTFail("expected unavailable when XPC importer missing, got \(error)")
            }
        }

        var importedCalls: [(String, String)] = []
        let pkg = try LoomPluginPackage(files: goodFiles, importModel: { _, ext, sha in
            importedCalls.append((ext, sha))
            return payloadData
        })
        XCTAssertEqual(importedCalls.count, 2)
        XCTAssertEqual(Set(importedCalls.map(\.0)), Set(["usdz", "obj"]))
        XCTAssertEqual(pkg.importedModels["hero.usdz"], payloadData)
        XCTAssertEqual(pkg.importedModels["prop.obj"], payloadData)

        noHashFiles["integrity.sha256"] = Data(LoomPluginPackage.hash(noHashFiles).utf8)
        let pkgByWholeDigest = try LoomPluginPackage(files: noHashFiles, importModel: { _, _, _ in payloadData })
        XCTAssertEqual(pkgByWholeDigest.importedModels["hero.usdz"], payloadData)
        badHashFiles.removeAll()
    }

    func testGLTFAndGLBAssetsGoThroughTheIsolatedImporter() throws {
        let glb = DemoGLTF3D.glb()
        let gltf = DemoGLTF3D.gltf()
        XCTAssertTrue(LoomPluginPackage.isSafeModelBytes(glb, extension: "glb"))
        XCTAssertTrue(LoomPluginPackage.isSafeModelBytes(gltf, extension: "gltf"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(gltf, extension: "glb"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(glb, extension: "gltf"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(Data("glTF".utf8) + Data([1, 0, 0, 0, 0, 0, 0, 0]), extension: "glb"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(Data([0x7f, 0x45, 0x4c, 0x46]) + glb, extension: "glb"))
        XCTAssertTrue(LoomPluginPackage.allowedPath("assets/robot.glb"))
        XCTAssertTrue(LoomPluginPackage.allowedPath("assets/robot.gltf"))
        let payloadData = validSkinnedPayloadData()
        let files: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: [
                "assets/robot.glb": LoomPluginPackage.sha256Hex(glb),
                "assets/robot.gltf": LoomPluginPackage.sha256Hex(gltf)
            ]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/robot.glb": glb,
            "assets/robot.gltf": gltf
        ]
        var calls: [String] = []
        let pkg = try LoomPluginPackage(files: files, importModel: { data, ext, _ in
            calls.append(ext)
            XCTAssertEqual(data, ext == "glb" ? glb : gltf)
            return payloadData
        })
        XCTAssertEqual(calls.sorted(), ["glb", "gltf"])
        XCTAssertEqual(pkg.importedModels["robot.glb"], payloadData)
        XCTAssertEqual(pkg.importedModels["robot.gltf"], payloadData)
    }

    func testRequiresModelPermissionAndPublisherReason() throws {
        let usdz = fakeUsdzBytes()
        let hashes = ["assets/hero.usdz": LoomPluginPackage.sha256Hex(usdz)]
        var files: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: hashes, permissions: []),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]
        let importer: LoomPluginPackage.ImportModel = { _, _, _ in
            XCTFail("An undeclared or unexplained model must not reach the importer")
            return self.validSkinnedPayloadData()
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files, importModel: importer)) { error in
            XCTAssertEqual(error as? LoomPluginError, .denied("Declare assets.3d to bundle 3D models"))
        }
        files["plugin.json"] = try makeManifest(assetHashes: hashes, permissions: [
            ["id": "assets.3d", "required": true, "reason": " "]
        ])
        XCTAssertThrowsError(try LoomPluginPackage(files: files, importModel: importer))
        files["plugin.json"] = try makeManifest(permissions: [])
        files["assets/hero.usdz"] = nil
        for source in [sceneSource, """
        state asset = "hero.usdz"
        Scene3D(camera: .perspective(fov: 45, position: [0, 2, 5], target: [0, 1, 0])) {
            Model(asset)
        }
        """] {
            files["documents/main.loom"] = Data(source.utf8)
            XCTAssertThrowsError(try LoomPluginPackage(files: files, importModel: importer)) { error in
                XCTAssertEqual(error as? LoomPluginError, .denied("Declare assets.3d to use Model"))
            }
        }
    }

    func testRiskReviewShowsSelectedModelPermissionAndReason() throws {
        let usdz = fakeUsdzBytes()
        let payload = validSkinnedPayloadData()
        let package = try LoomPluginPackage(files: [
            "plugin.json": makeManifest(assetHashes: ["assets/hero.usdz": LoomPluginPackage.sha256Hex(usdz)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ], importModel: { _, _, _ in payload })
        let finished = expectation(description: "3D model risk review")
        LoomPluginReview.analyze(package) { review in
            XCTAssertFalse(review.unused.contains("assets.3d"))
            XCTAssertTrue(review.referenced.contains("Model"))
            XCTAssertEqual(review.assessment(for: ["assets.3d"]).findings.first { $0.key == "ModelAssets" }?.severity, .moderate)
            XCTAssertFalse(review.assessment(for: []).findings.contains { $0.key == "ModelAssets" })
            XCTAssertEqual(package.permissionReasons(locale: Locale(identifier: "en"))["assets.3d"], "Show the bundled animated character.")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 8)
    }

    func testRejectsExecutableBytecodeOversizedAndCorruptXPCReply() throws {
        let payloadData = validSkinnedPayloadData()

        for badMember in ["assets/code.dylib", "assets/shader.metallib", "assets/doc.loomb", "assets/scene.scn", "assets/script.sh"] {
            let files: [String: Data] = [
                "plugin.json": try makeManifest(),
                "documents/main.loom": Data(sceneSource.utf8),
                badMember: Data("payload".utf8)
            ]
            XCTAssertThrowsError(try LoomPluginPackage(files: files, importModel: { _, _, _ in payloadData }), badMember)
        }

        let badMagics: [(String, Data)] = [
            ("macho64", Data([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0])),
            ("elf", Data([0x7f, 0x45, 0x4c, 0x46, 0, 0, 0, 0])),
            ("loomBytecode", Data([0x4c, 0x4f, 0x4f, 0x4d, 0, 0, 0, 0])),
            ("metallib", Data([0x4d, 0x54, 0x4c, 0x42, 0, 0, 0, 0])),
            ("shebang", Data("#!/bin/sh\necho hi\n".utf8)),
            ("notZipUsdz", Data("not-a-zip-file".utf8)),
        ]
        for (label, bytes) in badMagics {
            let hash = LoomPluginPackage.sha256Hex(bytes)
            let files: [String: Data] = [
                "plugin.json": try makeManifest(assetHashes: ["assets/bad.usdz": hash]),
                "documents/main.loom": Data(sceneSource.utf8),
                "assets/bad.usdz": bytes
            ]
            XCTAssertThrowsError(try LoomPluginPackage(files: files, importModel: { _, _, _ in payloadData }), label)
        }

        let nulObj = Data("v 0 0 0\0".utf8)
        let nulFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/bad.obj": LoomPluginPackage.sha256Hex(nulObj)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/bad.obj": nulObj
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: nulFiles, importModel: { _, _, _ in payloadData }))

        let hugeUsdz = Data([0x50, 0x4b, 0x03, 0x04]) + Data(repeating: 0x41, count: LoomPluginPackage.maxModelAssetBytes)
        let hugeFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/huge.usdz": LoomPluginPackage.sha256Hex(hugeUsdz)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/huge.usdz": hugeUsdz
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: hugeFiles, importModel: { _, _, _ in payloadData }))

        let usdz = fakeUsdzBytes()
        let goodFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/hero.usdz": LoomPluginPackage.sha256Hex(usdz)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: goodFiles, importModel: { _, _, _ in Data("corrupt-payload".utf8) }))

        let bgFiles: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/hero.usdz": LoomPluginPackage.sha256Hex(usdz)], background: true),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]
        XCTAssertThrowsError(try LoomPluginPackage(files: bgFiles, importModel: { _, _, _ in payloadData }))
    }

    func testEngineOneEightDoublesModelsAndClips() throws {
        let base = DemoCharacter3D.payload()
        let clip = base.animations[0]
        func payload(clips: Int) -> Data {
            var model = base
            model.animations = (0..<clips).map { ModelPreviewPayload.AnimationClip(name: "clip\($0)", duration: clip.duration, tracks: [clip.tracks[0]]) }
            return model.encoded()
        }
        func package(engine: String, models: Int, clips: Int) throws -> LoomPluginPackage {
            var hashes: [String: String] = [:]
            var files: [String: Data] = ["documents/main.loom": Data(sceneSource.utf8)]
            for index in 0..<models {
                let bytes = fakeObjBytes() + Data("o m\(index)\n".utf8)
                hashes["assets/m\(index).obj"] = LoomPluginPackage.sha256Hex(bytes)
                files["assets/m\(index).obj"] = bytes
            }
            files["plugin.json"] = try makeManifest(assetHashes: hashes, engine: engine)
            let reply = payload(clips: clips)
            return try LoomPluginPackage(files: files, importModel: { _, _, _ in reply })
        }
        func suggestsEngineOneEight(_ error: Error) -> Bool { error.localizedDescription.contains("\"minimumEngineVersion\": \"1.8.0\"") }

        XCTAssertNoThrow(try package(engine: "1.0.0", models: 16, clips: 32))
        XCTAssertThrowsError(try package(engine: "1.0.0", models: 17, clips: 1)) { XCTAssertTrue(suggestsEngineOneEight($0), "\($0)") }
        XCTAssertThrowsError(try package(engine: "1.0.0", models: 1, clips: 33)) { XCTAssertTrue(suggestsEngineOneEight($0), "\($0)") }
        let large = try package(engine: "1.8.0", models: 32, clips: 64)
        XCTAssertEqual(large.importedModels.count, 32)
        XCTAssertEqual(LoomPluginEngine.required(large), LoomPluginEngine.characters)
        XCTAssertThrowsError(try package(engine: "1.8.0", models: 33, clips: 1)) { XCTAssertFalse(suggestsEngineOneEight($0), "\($0)") }
        XCTAssertThrowsError(try package(engine: "1.8.0", models: 1, clips: 65)) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
        }
    }

    func testModelAssetsCannotReachTheImageDecoder() {
        let model = fakeUsdzBytes()
        let images = LoomPluginImages(files: ["assets/hero.usdz": model, "assets/spoofed.png": model])
        for name in ["hero.usdz", "spoofed.png"] {
            XCTAssertFalse(images.handles(name))
            var called = false
            _ = images.loadImage(name, size: CGSize(width: 32, height: 32), scale: 1) { image, _ in
                XCTAssertNil(image)
                called = true
            }
            XCTAssertTrue(called)
        }
    }

    func testSignedRepositoryModelResolvesOnlyWhileGrantedAndReimportsOnReload() throws {
        Loom3D.install()
        Loom3D.headless = true
        defer { Loom3D.headless = false }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-3d-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let usdz = fakeUsdzBytes()
        let payloadData = validSkinnedPayloadData()
        let files: [String: Data] = [
            "plugin.json": try makeManifest(assetHashes: ["assets/hero.usdz": LoomPluginPackage.sha256Hex(usdz)]),
            "documents/main.loom": Data(sceneSource.utf8),
            "assets/hero.usdz": usdz
        ]

        var importCount = 0
        let importer: LoomPluginPackage.ImportModel = { _, _, _ in
            importCount += 1
            return payloadData
        }
        let sourceFixture = sceneSource
        let documentFixture = try LoomCompiler.compile(sourceFixture, libraries: LoomPluginLibraries.declarations(),
                                                       trust: .user, sourceID: "documents/main.loom")
        let compiler: LoomPluginPackage.Compile = { source, _, _ in
            guard source == sourceFixture else { throw LoomPluginError.invalid("Unexpected model fixture source") }
            return documentFixture
        }

        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let repository = try XCTUnwrap(LoomPluginRepository(baseURL: URL(string: "https://plugins.example.com")!, trust: trust))
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: XCTUnwrap(files["plugin.json"]))
        let digest = LoomPluginPackage.hash(files)
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                               version: manifest.version, digest: digest)
        let archive = try LoomPluginArchive.make(files)
        XCTAssertThrowsError(try repository.package(archive, entry: entry, compile: compiler, importModel: importer))
        XCTAssertEqual(importCount, 0)
        let signature = try key.signature(for: XCTUnwrap(LoomPluginArchive.digestBytes(digest)))
        var signedFiles = files
        signedFiles["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: signature))
        let pkg = try repository.package(LoomPluginArchive.make(signedFiles), entry: entry, compile: compiler, importModel: importer)
        XCTAssertEqual(importCount, 1)

        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: dir, store: { store }, verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compiler, importModel: importer)
        let plan = try registry.prepare(pkg)
        try registry.install(plan, consent: [])

        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.setAvailable(true)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 260)))
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        let hero = try XCTUnwrap(plugin.scene.node("hero"))
        XCTAssertNil(hero.modelAsset)
        XCTAssertNil(view.models?.modelPayloadData(named: "hero.usdz"))
        try runtime.grantFromSettings("assets.3d", record: XCTUnwrap(registry.record(pkg.manifest.id)))
        XCTAssertNotNil(hero.modelAsset)
        XCTAssertEqual(hero.animPlayer?.clipName, "walk")
        for _ in 0 ..< 4 {
            plugin.tick(0.08)
        }
        XCTAssertEqual(view.runtime.value(of: "events")?.asInt, 1)
        try registry.revoke("assets.3d", plugin: pkg.manifest.id)
        XCTAssertFalse(session.active)
        XCTAssertNil(view.models?.modelPayloadData(named: "hero.usdz"))

        let reloadedRegistry = try LoomPluginRegistry(root: dir, store: { store }, verifier: trust.verifier,
                                                      requireTrustedInstall: true, compile: compiler, importModel: importer)
        let deadline = Date(timeIntervalSinceNow: 5)
        while reloadedRegistry.activeRecords.isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertEqual(reloadedRegistry.activeRecords.count, 1)
        XCTAssertEqual(importCount, 2)
        XCTAssertEqual(reloadedRegistry.record(pkg.manifest.id)?.manifest.assetHashes, manifest.assetHashes)
        XCTAssertEqual(reloadedRegistry.record(pkg.manifest.id)?.grants, [])
    }
}
