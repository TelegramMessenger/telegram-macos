import CryptoKit
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import LocalAgent

final class DictatorAssetsTests: LocalAgentTestCase {
    private var root: URL!
    private let key = Curve25519.Signing.PrivateKey()

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dictator-assets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var publicKey: Data {
        key.publicKey.rawRepresentation
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func pack(name: String, files: [String: Data]) throws -> (archive: URL, manifest: DictatorAssetManifest) {
        let source = root.appendingPathComponent("source-\(UUID().uuidString)", isDirectory: true)
        var entries: [DictatorAssetFile] = []
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            let url = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            entries.append(DictatorAssetFile(path: path, bytes: Int64(data.count), sha256: digest(data)))
        }
        let fingerprint = try XCTUnwrap(DictatorAssets.fingerprint(entries))
        let archive = root.appendingPathComponent(DictatorAssets.archiveName(name: name, fingerprint: fingerprint))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-c", "-f", archive.path, "-C", source.path] + entries.map(\.path)
        try process.run()
        process.waitUntilExit()
        let bytes = try Data(contentsOf: archive)
        let manifest = DictatorAssetManifest(name: name, fingerprint: fingerprint, dictatorBuild: 283700, files: entries, archive: DictatorAssetFile(path: archive.lastPathComponent, bytes: Int64(bytes.count), sha256: digest(bytes)))
        return (archive, manifest)
    }

    private func json(_ manifest: DictatorAssetManifest, extra: [String: Any] = [:]) -> Data {
        var object: [String: Any] = [
            "name": manifest.name,
            "fingerprint": manifest.fingerprint,
            "dictatorBuild": manifest.dictatorBuild,
            "files": manifest.files.map { ["path": $0.path, "bytes": $0.bytes, "sha256": $0.sha256] },
            "archive": ["name": manifest.archive.path, "bytes": manifest.archive.bytes, "sha256": manifest.archive.sha256]
        ]
        extra.forEach { object[$0.key] = $0.value }
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) + Data("\n".utf8)
    }

    private func signed(_ content: Data, with signer: Curve25519.Signing.PrivateKey? = nil, length: Int? = nil) throws -> Data {
        let signature = try (signer ?? key).signature(for: content)
        return content + Data("<!-- telegram-dictator-asset-signature:\nedSignature: \(signature.base64EncodedString())\nlength: \(length ?? content.count)\n-->\n".utf8)
    }

    func testOnlyAManifestSignedWithTheUpdateKeyIsRead() throws {
        let (_, manifest) = try pack(name: "golden-base", files: ["dictator-arm64.raw.zst": Data("disk".utf8), "inputs.json": Data("[]".utf8)])
        let content = json(manifest, extra: ["rawBytes": 17179869184, "baseFingerprint": NSNull()])
        XCTAssertEqual(DictatorAssetManifest(signed: try signed(content), publicKey: publicKey), manifest)
        XCTAssertNil(DictatorAssetManifest(signed: content, publicKey: publicKey), "an unsigned manifest is never parsed")
        XCTAssertNil(DictatorAssetManifest(signed: try signed(content, with: Curve25519.Signing.PrivateKey()), publicKey: publicKey), "another key's signature is refused")
        XCTAssertNil(DictatorAssetManifest(signed: try signed(content, length: content.count - 1), publicKey: publicKey))
        var tampered = try signed(content)
        tampered[tampered.startIndex + 10] ^= 1
        XCTAssertNil(DictatorAssetManifest(signed: tampered, publicKey: publicKey), "a changed byte breaks the signature")
        XCTAssertNil(DictatorAssetManifest(signed: try signed(Data("not json".utf8)), publicKey: publicKey))
        let wrongPrint = DictatorAssetManifest(name: manifest.name, fingerprint: "0123456789abcdef", dictatorBuild: 1, files: manifest.files, archive: DictatorAssetFile(path: "dictator-golden-base-0123456789abcdef.tar", bytes: 1, sha256: manifest.archive.sha256))
        XCTAssertNil(DictatorAssetManifest(signed: try signed(json(wrongPrint)), publicKey: publicKey), "the fingerprint must be the one its file list gives")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: content) as? [String: Any])
        object["files"] = [["path": "../escape", "bytes": 1, "sha256": String(repeating: "a", count: 64)]]
        XCTAssertNil(DictatorAssetManifest(signed: try signed(try JSONSerialization.data(withJSONObject: object)), publicKey: publicKey), "a path that leaves the asset folder is refused")
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: content) as? [String: Any])
        object["archive"] = ["name": "../../x.tar", "bytes": manifest.archive.bytes, "sha256": manifest.archive.sha256]
        XCTAssertNil(DictatorAssetManifest(signed: try signed(try JSONSerialization.data(withJSONObject: object)), publicKey: publicKey), "the archive is always dictator-<name>-<fingerprint>.tar")
        XCTAssertEqual(DictatorAssetSignature.publicKey?.count, 32)
    }

    func testTheNewestPostWithTheAskedFingerprintIsChosen() {
        let documents = [
            DictatorAssetDocument(message: 10, name: "dictator-memory-models-0123456789abcdef.json", size: 900),
            DictatorAssetDocument(message: 11, name: "dictator-memory-models-0123456789abcdef.tar", size: 244_000_000),
            DictatorAssetDocument(message: 20, name: "dictator-memory-models-fedcba9876543210.json", size: 900),
            DictatorAssetDocument(message: 21, name: "dictator-toolbox-pack-1111111111111111.json", size: 900),
            DictatorAssetDocument(message: 22, name: "dictator-memory-models-notahexprint.json", size: 900)
        ]
        XCTAssertEqual(DictatorAssets.manifests(documents, name: "memory-models", fingerprint: nil).map(\.message), [20, 10], "without a fingerprint the newest post wins")
        XCTAssertEqual(DictatorAssets.manifests(documents, name: "memory-models", fingerprint: "0123456789abcdef").map(\.message), [10])
        XCTAssertEqual(DictatorAssets.manifests(documents, name: "golden-base", fingerprint: nil), [], "an asset that isn't published yet is simply absent")
    }

    func testTelegramStoresTheVerifiedPairWithoutUnpackingIt() throws {
        let (archive, manifest) = try pack(name: "memory-pack", files: ["payload.tar.xz": Data(repeating: 7, count: 4096), "install.sh": Data("true".utf8)])
        let manifestData = try signed(json(manifest))
        let folder = root.appendingPathComponent("assets", isDirectory: true)
        let old = folder.appendingPathComponent("memory-pack/fedcba9876543210", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let placed = try DictatorAssets.place(archive: archive, manifestData: manifestData, manifest: manifest, into: folder).get()
        XCTAssertEqual(placed, DictatorAssets.location(name: "memory-pack", fingerprint: manifest.fingerprint, in: folder))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: placed.path)), [DictatorAssets.archiveName(name: "memory-pack", fingerprint: manifest.fingerprint), DictatorAssets.manifestName(name: "memory-pack", fingerprint: manifest.fingerprint)], "only the archive and its signed manifest, nothing unpacked")
        XCTAssertEqual(try Data(contentsOf: placed.appendingPathComponent(manifest.archive.path)), try Data(contentsOf: archive))
        XCTAssertEqual(try Data(contentsOf: placed.appendingPathComponent(DictatorAssets.manifestName(name: "memory-pack", fingerprint: manifest.fingerprint))), manifestData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path), "the media box copy is left for the media box to remove")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "an older fingerprint is removed once the new one is in place")
        XCTAssertEqual(DictatorAssets.present(name: "memory-pack", fingerprint: manifest.fingerprint, in: folder), placed)
        XCTAssertEqual(DictatorAssets.verifiedPresent(name: "memory-pack", fingerprint: manifest.fingerprint, in: folder, publicKey: publicKey), placed, "a fingerprint that is already there needs no download")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("memory-pack").path)
        XCTAssertEqual(leftovers, [manifest.fingerprint], "no staging folder stays behind")
    }

    func testADamagedArchiveOrManifestNeverReachesDictator() throws {
        let (archive, manifest) = try pack(name: "toolbox-pack", files: ["payload.tar.xz": Data("tools".utf8)])
        let manifestData = try signed(json(manifest))
        let folder = root.appendingPathComponent("assets", isDirectory: true)
        let original = try Data(contentsOf: archive)
        var bytes = original
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: archive)
        XCTAssertEqual(DictatorAssets.place(archive: archive, manifestData: manifestData, manifest: manifest, into: folder), .failure(.damaged))
        XCTAssertNil(DictatorAssets.present(name: "toolbox-pack", fingerprint: manifest.fingerprint, in: folder))
        try original.write(to: archive)
        let placed = try DictatorAssets.place(archive: archive, manifestData: manifestData, manifest: manifest, into: folder).get()
        try bytes.write(to: placed.appendingPathComponent(manifest.archive.path))
        XCTAssertNil(DictatorAssets.verifiedPresent(name: "toolbox-pack", fingerprint: manifest.fingerprint, in: folder, publicKey: publicKey), "a copy changed on disk is thrown away and fetched again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: placed.path))
        let again = try DictatorAssets.place(archive: archive, manifestData: json(manifest), manifest: manifest, into: folder).get()
        XCTAssertNil(DictatorAssets.verifiedPresent(name: "toolbox-pack", fingerprint: manifest.fingerprint, in: folder, publicKey: publicKey), "a stored manifest without its signature isn't trusted either")
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.path))
        XCTAssertFalse(DictatorAssets.hasRoom(for: Int64.max / 4, in: folder), "a download that wouldn't fit is refused")
        XCTAssertTrue(DictatorAssets.hasRoom(for: 1, in: folder.appendingPathComponent("not/created/yet")))
    }

    func testFilesTheEncryptedMediaBoxHoldsAreReadAndPlacedDecrypted() throws {
        let (archive, manifest) = try pack(name: "golden-base", files: ["dictator-arm64.raw.zst": Data(repeating: 5, count: 300_000), "inputs.json": Data("[]".utf8)])
        let manifestData = try signed(json(manifest))
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let mediaBox = MediaBox(basePath: media.path, isMainProcess: true)
        var keyBytes = Data(count: 32)
        for index in 0 ..< 32 {
            keyBytes[index] = UInt8(index * 7 % 251)
        }
        mediaBox.configureEncryption(key: try XCTUnwrap(MediaBoxEncryptionKey(id: 7, key: keyBytes)))
        mediaBox.encryptWrites = true
        func stored(_ name: String, _ data: Data) throws -> MediaResourceData {
            let id = MediaResourceId("dictator-test-\(name)")
            mediaBox.storeResourceData(id, data: data, synchronous: true)
            var result: MediaResourceData?
            let done = expectation(description: name)
            let disposable = (mediaBox.resourceData(id: id, option: .complete(waitUntilFetchStatus: false), attemptSynchronously: true) |> take(1)).start(next: { data in
                result = data
                done.fulfill()
            })
            wait(for: [done], timeout: 5)
            disposable.dispose()
            return try XCTUnwrap(result)
        }
        let storedManifest = try stored("manifest", manifestData)
        let storedArchive = try stored("archive", try Data(contentsOf: archive))
        XCTAssertTrue(storedArchive.complete)
        XCTAssertNotEqual(try Data(contentsOf: URL(fileURLWithPath: storedManifest.storagePath)), manifestData, "the media box keeps it encrypted on disk")
        XCTAssertNil(DictatorAssetManifest(signed: try Data(contentsOf: URL(fileURLWithPath: storedManifest.storagePath)), publicKey: publicKey), "the raw cache file is never what was posted")
        XCTAssertEqual(DictatorAssetManifest(signed: try XCTUnwrap(storedManifest.read()), publicKey: publicKey), manifest)
        let folder = root.appendingPathComponent("assets", isDirectory: true)
        XCTAssertEqual(DictatorAssets.place(archive: URL(fileURLWithPath: storedArchive.storagePath), manifestData: manifestData, manifest: manifest, into: folder), .failure(.damaged), "copying the cache file would place ciphertext")
        let placed = try DictatorAssets.place(manifestData: manifestData, manifest: manifest, into: folder) { storedArchive.export(to: $0.path) }.get()
        XCTAssertEqual(try Data(contentsOf: placed.appendingPathComponent(manifest.archive.path)), try Data(contentsOf: archive))
        XCTAssertEqual(DictatorAssets.verifiedPresent(name: "golden-base", fingerprint: manifest.fingerprint, in: folder, publicKey: publicKey), placed)
    }

    func testHashingABigArchiveKeepsTelegramsMemoryFlat() throws {
        let big = root.appendingPathComponent("big.tar")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: 384 << 20)
        try handle.close()
        func peak() -> Int {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return usage.ru_maxrss
        }
        let before = peak()
        let done = expectation(description: "hashed on a background queue, as the fetcher does")
        DispatchQueue.global().async {
            XCTAssertNotNil(DictatorAssets.sha256(of: big))
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        XCTAssertLessThan(peak() - before, 64 << 20, "a 384 MB archive is hashed without holding it in memory")
    }

    func testTheFingerprintMatchesWhatDictatorAndThePackScriptsCompute() {
        let files = [
            DictatorAssetFile(path: "multilingual-e5-small/model_qint8_avx512_vnni.onnx", bytes: 118346824, sha256: "dd476dd0c2514e9b9be83aeb3853fac0763e0bdf4a71645407587d77c48a2d88"),
            DictatorAssetFile(path: "multilingual-e5-small/tokenizer.json", bytes: 17082730, sha256: "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39"),
            DictatorAssetFile(path: "multilingual-e5-small/sentencepiece.bpe.model", bytes: 5069051, sha256: "cfc8146abe2a0488e9e2a0c56de7952f7c11ab059eca145a0a727afce0db2865"),
            DictatorAssetFile(path: "multilingual-e5-small/tokenizer_config.json", bytes: 443, sha256: "a1d6bc8734a6f635dc158508bef000f8e2e5a759c7d92f984b2c86e5ff53425b"),
            DictatorAssetFile(path: "multilingual-e5-small/special_tokens_map.json", bytes: 167, sha256: "d05497f1da52c5e09554c0cd874037a083e1dc1b9cfd48034d1c717f1afc07a7"),
            DictatorAssetFile(path: "multilingual-e5-small/config.json", bytes: 653, sha256: "bbb7c1333fc4b3e27fbc9cd5d2070aabcc1d4dfb99917c3633e772f97545a6b6"),
            DictatorAssetFile(path: "ms-marco-MultiBERT-L-12/ms-marco-MultiBERT-L-12.zip", bytes: 103473926, sha256: "2c8ae5542f1538e355e9f295d349fc030b5cf7d398c8728c362f0e5129776971")
        ]
        XCTAssertEqual(DictatorAssets.fingerprint(files), "ec5b35dcd0c467c1")
    }

    func testTheAppcastIsFoundByNameEvenWhenAnAssetPostIsNewer() {
        let documents = [
            DictatorAssetDocument(message: 40, name: "Dictator_updates.xml", size: 2_400),
            DictatorAssetDocument(message: 41, name: "Dictator.app.zip", size: 34_000_000),
            DictatorAssetDocument(message: 50, name: "Dictator_updates.xml", size: 2_500),
            DictatorAssetDocument(message: 60, name: "dictator-memory-models-ec5b35dcd0c467c1.tar", size: 243_988_480),
            DictatorAssetDocument(message: 61, name: "dictator-memory-models-ec5b35dcd0c467c1.json", size: 1_584),
            DictatorAssetDocument(message: 62, name: "notes.txt", size: 10),
            DictatorAssetDocument(message: 63, name: "huge_updates.xml", size: 50_000_000)
        ]
        XCTAssertEqual(DictatorChannel.newestAppcast(documents)?.message, 50, "asset and other posts after the appcast don't hide it")
        XCTAssertEqual(DictatorAssets.manifests(documents, name: "memory-models", fingerprint: nil).map(\.message), [61], "the appcast is never taken for an asset manifest")
        XCTAssertNil(DictatorChannel.newestAppcast(documents.filter { !$0.name.hasSuffix(".xml") }))
    }

    func testDocumentNamesCarryTheFingerprintAndTheSetupOrderPutsTheBaseFirst() {
        XCTAssertEqual(DictatorAssets.fingerprint(of: "dictator-memory-models-0123456789abcdef.tar", name: "memory-models", suffix: ".tar"), "0123456789abcdef")
        XCTAssertNil(DictatorAssets.fingerprint(of: "dictator-memory-models-0123456789abcdef.tar", name: "memory", suffix: ".tar"))
        XCTAssertEqual(DictatorAssets.fetchEvent, "assets.fetch")
        XCTAssertEqual(DictatorAssetFetcher.setupAssets, ["golden-base", "memory-pack", "toolbox-pack", "opencode-pack"], "one silent download at a time, the base first; the memory models are fetched only when Dictator asks")
        XCTAssertFalse(DictatorAssets.isName("Golden"))
        XCTAssertFalse(DictatorAssets.isName("../x"))
    }
}
