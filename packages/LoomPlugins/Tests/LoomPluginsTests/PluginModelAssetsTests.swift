import ContentDigest
import Foundation
import Loom3D
import LoomCompiler
import LoomCompilerXPC
import LoomModelPayload
import LoomStore
import LoomTelegramAPI
@testable import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins
@_spi(LoomPluginTools) @testable import LoomPluginsCore

final class PluginModelAssetsTests: PluginArchiveTestCase {
    private typealias JSON = [String: Any]

    private func makeManifest(
        id: String = "org.example.models3d", version: String = "1.0.0", assetHashes: [String: String]? = nil,
        background: Bool = false, engine: String = "1.0.0",
        permissions: [JSON] = [["id": "assets.3d", "required": false, "reason": "Show the bundled animated character."]]
    ) throws -> Data {
        let entry: JSON = background
            ? ["id": "bg", "point": "timer", "document": "main", "title": "Timer", "interval": 60]
            : ["id": "panel", "point": "settings", "document": "main", "title": "3D Stage"]
        var manifest: JSON = [
            "format": 1, "id": id, "name": "3D Models Test", "version": version, "author": "Tests",
            "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
            "permissions": permissions, "extensions": [entry]
        ]
        if let assetHashes { manifest["assetHashes"] = assetHashes }
        return try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
    }

    private func modelFiles(_ assets: [String: Data] = [:], hashes: [String: String]? = nil, autoHash: Bool = false,
                            background: Bool = false, engine: String = "1.0.0", source: String? = nil,
                            permissions: [JSON]? = nil) throws -> [String: Data] {
        let assetHashes = hashes ?? (autoHash ? assets.mapValues { LoomPluginPackage.sha256Hex($0) } : nil)
        let manifest = try permissions.map {
            try makeManifest(assetHashes: assetHashes, background: background, engine: engine, permissions: $0)
        } ?? makeManifest(assetHashes: assetHashes, background: background, engine: engine)
        return assets.merging(["plugin.json": manifest, "documents/main.loom": Data((source ?? sceneSource).utf8)]) { asset, _ in asset }
    }

    private func validSkinnedPayloadData() -> Data { DemoCharacter3D.payload() }
    private func fakeUsdzBytes() -> Data { Data([0x50, 0x4b, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00]) + Data("hero-usdz-bytes".utf8) }
    private func fakeObjBytes() -> Data { Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8) }

    private let sceneSource = """
    state clip = "walk"
    state events = []
    on invoke(input) {}
    on tick(dt) {}
    on animationEvent(name, id, clip) { events = events + ["\\(name) \\(id) \\(clip)"] }
    Scene3D(camera: .perspective(fov: 45, position: [0, 2, 5], target: [0, 1, 0])) {
        Light(.ambient, intensity: 0.6)
        Model("hero.usdz") {
            Mesh(.box).size([0.1, 0.5, 0.1]).attach("rightHand")
        }.play(clip, loop: true, blend: 0.2).events(["walk": [[0, "started"]]]).id("hero")
    }.frame(height: 240)
    """

    func testUsdzAndObjAssetsRequireIntegrityHashAndIsolatedImporter() throws {
        let usdz = fakeUsdzBytes(), obj = fakeObjBytes(), payloadData = validSkinnedPayloadData()
        var noHashFiles = try modelFiles(["assets/hero.usdz": usdz])
        XCTAssertThrowsError(try LoomPluginPackage(files: noHashFiles, importModel: { _, _, _ in payloadData }))
        XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": usdz], hashes: ["assets/hero.usdz": String(repeating: "0", count: 64)]),
                                                   importModel: { _, _, _ in payloadData }))

        let goodFiles = try modelFiles(["assets/hero.usdz": usdz, "assets/prop.obj": obj], autoHash: true)
        let savedImporter = LoomPluginPackage.isolatedModelImporter
        LoomPluginPackage.isolatedModelImporter = nil
        defer { LoomPluginPackage.isolatedModelImporter = savedImporter }
        XCTAssertThrowsError(try LoomPluginPackage(files: goodFiles)) { error in
            guard case LoomPluginError.unavailable = error else { return XCTFail("\(error)") }
        }

        var importedCalls: [(String, String)] = []
        let pkg = try LoomPluginPackage(files: goodFiles, importModel: { _, ext, sha in importedCalls.append((ext, sha)); return payloadData })
        XCTAssertEqual(Set(importedCalls.map(\.0)), Set(["usdz", "obj"]))
        XCTAssertEqual(pkg.importedModels["hero.usdz"], payloadData)
        XCTAssertEqual(pkg.importedModels["prop.obj"], payloadData)

        noHashFiles["integrity.sha256"] = Data(LoomPluginPackage.hash(noHashFiles).utf8)
        XCTAssertEqual(try LoomPluginPackage(files: noHashFiles, importModel: { _, _, _ in payloadData }).importedModels["hero.usdz"], payloadData)
    }

    func testGLTFAndGLBAssetsGoThroughTheIsolatedImporter() throws {
        let glb = DemoGLTF3D.glb(), gltf = DemoGLTF3D.gltf(), payloadData = validSkinnedPayloadData()
        XCTAssertTrue(LoomPluginPackage.isSafeModelBytes(glb, extension: "glb"))
        XCTAssertTrue(LoomPluginPackage.isSafeModelBytes(gltf, extension: "gltf"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(gltf, extension: "glb"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(glb, extension: "gltf"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(Data("glTF".utf8) + Data([1, 0, 0, 0, 0, 0, 0, 0]), extension: "glb"))
        XCTAssertFalse(LoomPluginPackage.isSafeModelBytes(Data([0x7f, 0x45, 0x4c, 0x46]) + glb, extension: "glb"))
        XCTAssertTrue(LoomPluginPackage.allowedPath("assets/robot.glb") && LoomPluginPackage.allowedPath("assets/robot.gltf"))
        var calls: [String] = []
        let pkg = try LoomPluginPackage(files: modelFiles(["assets/robot.glb": glb, "assets/robot.gltf": gltf], autoHash: true),
                                        importModel: { data, ext, _ in calls.append(ext); XCTAssertEqual(data, ext == "glb" ? glb : gltf); return payloadData })
        XCTAssertEqual(calls.sorted(), ["glb", "gltf"])
        XCTAssertEqual(pkg.importedModels["robot.glb"], payloadData)
    }

    func testRequiresModelPermissionAndPublisherReason() throws {
        let usdz = fakeUsdzBytes()
        let importer: LoomPluginPackage.ImportModel = { _, _, _ in XCTFail(); return self.validSkinnedPayloadData() }
        XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": usdz], autoHash: true, permissions: []), importModel: importer)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("Declare assets.3d to bundle 3D models"))
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": usdz], autoHash: true, permissions: [["id": "assets.3d", "required": true, "reason": " "]]), importModel: importer))
        for source in [sceneSource, "state asset = \"hero.usdz\"\nScene3D(camera: .perspective(fov: 45, position: [0, 2, 5], target: [0, 1, 0])) { Model(asset) }"] {
            XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(source: source, permissions: []), importModel: importer)) {
                XCTAssertEqual($0 as? LoomPluginError, .denied("Declare assets.3d to use Model"))
            }
        }
    }

    func testRiskReviewShowsSelectedModelPermissionAndReason() throws {
        let payload = validSkinnedPayloadData()
        let package = try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": fakeUsdzBytes()], autoHash: true), importModel: { _, _, _ in payload })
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
            XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles([badMember: Data("payload".utf8)]), importModel: { _, _, _ in payloadData }), badMember)
        }
        let badAssets: [(String, String, Data)] = [
            ("macho64", "assets/bad.usdz", Data([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0])),
            ("elf", "assets/bad.usdz", Data([0x7f, 0x45, 0x4c, 0x46, 0, 0, 0, 0])),
            ("loomBytecode", "assets/bad.usdz", Data([0x4c, 0x4f, 0x4f, 0x4d, 0, 0, 0, 0])),
            ("metallib", "assets/bad.usdz", Data([0x4d, 0x54, 0x4c, 0x42, 0, 0, 0, 0])),
            ("shebang", "assets/bad.usdz", Data("#!/bin/sh\necho hi\n".utf8)),
            ("notZipUsdz", "assets/bad.usdz", Data("not-a-zip-file".utf8)),
            ("nulObj", "assets/bad.obj", Data("v 0 0 0\0".utf8)),
            ("hugeUsdz", "assets/huge.usdz", Data([0x50, 0x4b, 0x03, 0x04]) + Data(repeating: 0x41, count: LoomPluginPackage.maxModelAssetBytes))
        ]
        for (label, path, bytes) in badAssets {
            XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles([path: bytes], autoHash: true), importModel: { _, _, _ in payloadData }), label)
        }
        let usdz = fakeUsdzBytes()
        XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": usdz], autoHash: true), importModel: { _, _, _ in Data("corrupt-payload".utf8) }))
        XCTAssertThrowsError(try LoomPluginPackage(files: modelFiles(["assets/hero.usdz": usdz], autoHash: true, background: true), importModel: { _, _, _ in payloadData }))
    }

    func testEngineOneEightDoublesModelsAndClips() throws {
        func payload(clips: Int) -> Data {
            let one = Float(1).bitPattern
            var bytes = [UInt8]()
            func add(_ words: UInt32...) { for word in words { for shift in [0, 8, 16, 24] { bytes.append(UInt8(truncatingIfNeeded: word >> UInt32(shift))) } } }
            func add(_ name: String) { add(UInt32(name.utf8.count)); bytes += Array(name.utf8) }
            add(0x334D_4754, 2, 0, 0, 1, 1, UInt32(clips), 0)
            add(3, 1, 0, .max, 0, 0, 0, one, 0, 0, 0, one, 0, 0, 1, 2)
            add("root")
            add(.max, 0, 0, 0, 0, 0, 0, one, one, one, one, one, 0, 0, 0, 0, one, 0, 0, 0, 0, one, 0, 0, 0, 0, one)
            for index in 0..<clips {
                add("clip\(index)")
                add(one, 1, 0, 0, 1, 1, 0, 0, 0, 0)
            }
            return Data(bytes)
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
        XCTAssertEqual(LoomPluginEngine.needs(large).map(\.version).max(), LoomPluginEngine.characters)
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
        #if canImport(AppKit)
        Loom3D.install()
        #endif

        let dir = try pluginTestDirectory(prefix: "loom-plugin-3d-")
        let usdz = fakeUsdzBytes(), payloadData = validSkinnedPayloadData()
        let files = try modelFiles(["assets/hero.usdz": usdz], autoHash: true)
        var importCount = 0
        let importer: LoomPluginPackage.ImportModel = { _, _, _ in importCount += 1; return payloadData }
        let documentFixture = try LoomCompiler.compile(sceneSource, libraries: LoomPluginLibraries.declarations(), trust: .user, sourceID: "documents/main.loom")
        let compiler: LoomPluginPackage.Compile = { _, _, _ in documentFixture }

        let key = Ed25519.SigningKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey)
        let repository = try XCTUnwrap(LoomPluginRepository(baseURL: URL(string: "https://plugins.example.com")!, trust: trust))
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: XCTUnwrap(files["plugin.json"]))
        let digest = LoomPluginPackage.hash(files)
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author, version: manifest.version, digest: digest)
        XCTAssertThrowsError(try repository.package(LoomPluginArchive.make(files), entry: entry, compile: compiler, importModel: importer))
        XCTAssertEqual(importCount, 0)
        let signedFiles = files.merging(["signature.json": try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: key.signature(for: XCTUnwrap(LoomPluginArchive.digestBytes(digest)))))]) { $1 }
        let pkg = try repository.package(LoomPluginArchive.make(signedFiles), entry: entry, compile: compiler, importModel: importer)
        XCTAssertEqual(importCount, 1)

        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: dir, store: { store }, verifier: trust.verifier, requireTrustedInstall: true, compile: compiler, importModel: importer)
        try registry.install(registry.prepare(pkg), consent: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.setAvailable(true)
        let session = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 260)))
        XCTAssertNil(view.models?.modelPayloadData(named: "hero.usdz"))
        #if canImport(AppKit)
        let clock = view.frameClock ?? LoomFrameClock(view: view)
        view.frameClock = clock
        clock.drive(period: 0.02, from: Date().timeIntervalSince1970)
        let step = { (seconds: Double) in clock.advanceManual(to: clock.frameTarget + seconds); view.updateNow() }
        for _ in 0 ..< 4 { step(0.08) }
        XCTAssertEqual(view.runtime.value(of: "events"), .list([]))
        #endif
        try runtime.grantFromSettings("assets.3d", record: XCTUnwrap(registry.record(pkg.manifest.id)))
        XCTAssertNotNil(view.models?.modelPayloadData(named: "hero.usdz"))
        #if canImport(AppKit)
        XCTAssertTrue(waitFor { step(0.02); return view.runtime.value(of: "events") == .list([.string("started hero walk")]) })
        for _ in 0 ..< 4 { step(0.08) }
        XCTAssertEqual(view.runtime.value(of: "events"), .list([.string("started hero walk"), .string("footstep_left hero walk")]))
        #endif
        try registry.revoke("assets.3d", plugin: pkg.manifest.id)
        XCTAssertFalse(session.active)
        XCTAssertNil(view.models?.modelPayloadData(named: "hero.usdz"))

        let reloadedRegistry = try LoomPluginRegistry(root: dir, store: { store }, verifier: trust.verifier, requireTrustedInstall: true, compile: compiler, importModel: importer)
        let deadline = Date(timeIntervalSinceNow: 5)
        while reloadedRegistry.activeRecords.isEmpty && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(reloadedRegistry.activeRecords.count, 1)
        XCTAssertEqual(importCount, 2)
        XCTAssertEqual(reloadedRegistry.record(pkg.manifest.id)?.manifest.assetHashes, manifest.assetHashes)
        XCTAssertEqual(reloadedRegistry.record(pkg.manifest.id)?.grants, [])
    }
}
