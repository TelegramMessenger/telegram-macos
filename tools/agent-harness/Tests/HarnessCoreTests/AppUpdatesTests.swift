import CryptoKit
import XCTest
@testable import HarnessCore

final class AppUpdatesTests: XCTestCase {
    private static let identifier = "org.telegram.agent-harness"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("app-updates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func shell(_ script: String) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = folder
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    private func makeKey(_ name: String) -> URL {
        shell("openssl dsaparam -out \(name)-params.pem 1024 && openssl gendsa -out \(name)-private.pem \(name)-params.pem && openssl dsa -in \(name)-private.pem -pubout -out \(name)-public.pem")
        return folder.appendingPathComponent("\(name)-public.pem")
    }

    private func sign(_ archive: URL, key: String) -> String {
        return shell("openssl dgst -sha1 -binary < '\(archive.path)' | openssl dgst -sha1 -sign \(key)-private.pem | openssl enc -base64 -A").output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeArchive(build: Int, identifier: String = AppUpdatesTests.identifier, name: String = "Dictator") -> URL {
        let app = folder.appendingPathComponent("build-\(build)-\(UUID().uuidString)/\(name).app/Contents", isDirectory: true)
        try? FileManager.default.createDirectory(at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": identifier, "CFBundleVersion": String(build), "CFBundleShortVersionString": "1.0"]
        info.write(to: app.appendingPathComponent("Info.plist"), atomically: true)
        try? Data("binary".utf8).write(to: app.appendingPathComponent("MacOS/\(name)"))
        let archive = folder.appendingPathComponent("Teleharness-\(build)-\(UUID().uuidString).app.zip")
        shell("ditto -c -k --keepParent '\(app.deletingLastPathComponent().path)' '\(archive.path)'")
        return archive
    }

    private func appcast(_ items: [(build: Int, signature: String, forbidden: Bool, minimum: String)], ed: String? = nil) -> Data {
        var lines = ["<?xml version=\"1.0\" encoding=\"utf-8\"?>", "<rss version=\"2.0\" xmlns:sparkle=\"http://www.andymatuschak.org/xml-namespaces/sparkle\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\">", "<channel>", "<title>Dictator</title>"]
        for item in items {
            lines.append("<item>")
            lines.append("<title>1.0 (\(item.build))</title>")
            lines.append("<description>Faster VM boot&lt;br&gt;Fixed the menu bar</description>")
            lines.append("<pubDate>Wed, 04 Nov 2026 10:00:00 +0400</pubDate>")
            lines.append("<enclosure sparkle:version=\"\(item.build)\" sparkle:shortVersionString=\"1.0\" sparkle:dsaSignature=\"\(item.signature)\"\(ed.map { " sparkle:edSignature=\"\($0)\"" } ?? "") url=\"https://t.me/teleharness_files/\(item.build)\" length=\"1234\" forbidden=\"\(item.forbidden)\" critical=\"false\" environment=\"beta\" fileName=\"Teleharness-\(item.build).app.zip\" internalUrl=\"https://t.me/teleharness_files/\(item.build)\" type=\"application/octet-stream\"/>")
            lines.append("<sparkle:minimumSystemVersion>\(item.minimum)</sparkle:minimumSystemVersion>")
            lines.append("</item>")
        }
        lines.append(contentsOf: ["</channel>", "</rss>"])
        return Data(lines.joined(separator: "\n").utf8)
    }

    private func updates(build: Int = 3977, publicKey: URL?, edPublicKey: Data? = nil, verifyCode: @escaping (URL, String) -> Result<Void, HarnessFailure> = { _, _ in .success(()) }) -> AppUpdates {
        return AppUpdates(currentBuild: build, currentVersion: "1.0", bundleIdentifier: AppUpdatesTests.identifier, directory: folder.appendingPathComponent("state", isDirectory: true), publicKey: publicKey, edPublicKey: edPublicKey, journal: Journal(url: nil), verifyCode: verifyCode)
    }

    func testParsesTheTelegramAppcastFormat() {
        let items = HarnessAppcastItem.parse(appcast([(3978, "c2ln", false, "13.0"), (3990, "c2ln", true, "13.0"), (3980, "", false, "13.0")]))
        XCTAssertEqual(items.map(\.build), [3978], "forbidden and unsigned items are dropped")
        let item = items[0]
        XCTAssertEqual(item.version, "1.0")
        XCTAssertEqual(item.signature, "c2ln")
        XCTAssertEqual(item.length, 1234)
        XCTAssertEqual(item.internalUrl, "https://t.me/teleharness_files/3978")
        XCTAssertEqual(item.minimumSystemVersion, "13.0")
        XCTAssertEqual(item.notes, "Faster VM boot\nFixed the menu bar")
        XCTAssertEqual(item.title, "1.0 (3978)")
        XCTAssertTrue(HarnessAppcastItem.parse(Data("not xml".utf8)).isEmpty)
    }

    func testNewestPicksTheHighestNewerBuildTheSystemCanRun() {
        let items = HarnessAppcastItem.parse(appcast([(3970, "c2ln", false, "13.0"), (3979, "c2ln", false, "13.0"), (3985, "c2ln", false, "27.0"), (3981, "c2ln", false, "14.2")]))
        let sonoma = OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0)
        XCTAssertEqual(HarnessAppcastItem.newest(items, after: 3977, system: sonoma)?.build, 3981)
        XCTAssertEqual(HarnessAppcastItem.newest(items, after: 3977, system: OperatingSystemVersion(majorVersion: 14, minorVersion: 1, patchVersion: 9))?.build, 3979)
        XCTAssertNil(HarnessAppcastItem.newest(items, after: 3985, system: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)))
        XCTAssertTrue(HarnessAppcastItem.supports(sonoma, minimum: nil))
        XCTAssertTrue(HarnessAppcastItem.supports(sonoma, minimum: "10.13"))
        XCTAssertFalse(HarnessAppcastItem.supports(sonoma, minimum: "15"))
    }

    func testVerifiesASparkleDSASignatureAndRejectsTamperingAndOtherKeys() throws {
        let key = makeKey("good")
        let other = makeKey("other")
        let archive = makeArchive(build: 3978)
        let signature = sign(archive, key: "good")
        XCTAssertFalse(signature.isEmpty)
        XCTAssertTrue(HarnessUpdateVerifier.verifyDSA(archive: archive, signature: signature, publicKey: key))
        XCTAssertFalse(HarnessUpdateVerifier.verifyDSA(archive: archive, signature: signature, publicKey: other), "a signature from another key is refused")
        XCTAssertFalse(HarnessUpdateVerifier.verifyDSA(archive: archive, signature: "", publicKey: key))
        XCTAssertFalse(HarnessUpdateVerifier.verifyDSA(archive: archive, signature: "bm90IGEgc2lnbmF0dXJl", publicKey: key))
        let handle = try FileHandle(forWritingTo: archive)
        handle.seekToEndOfFile()
        handle.write(Data([0x00]))
        handle.closeFile()
        XCTAssertFalse(HarnessUpdateVerifier.verifyDSA(archive: archive, signature: signature, publicKey: key), "one extra byte breaks the signature")
    }

    func testVerifiesAnEd25519SignatureAndRejectsTamperingAndOtherKeys() throws {
        let key = Curve25519.Signing.PrivateKey()
        let archive = makeArchive(build: 3978)
        let signature = try key.signature(for: Data(contentsOf: archive)).base64EncodedString()
        let publicKey = key.publicKey.rawRepresentation
        XCTAssertTrue(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature, publicKey: publicKey))
        XCTAssertTrue(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature + "\n", publicKey: publicKey))
        XCTAssertFalse(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature, publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation), "a signature from another key is refused")
        XCTAssertFalse(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: "", publicKey: publicKey))
        XCTAssertFalse(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: "bm90IGEgc2lnbmF0dXJl", publicKey: publicKey))
        XCTAssertFalse(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature, publicKey: Data()))
        let handle = try FileHandle(forWritingTo: archive)
        handle.seekToEndOfFile()
        handle.write(Data("x".utf8))
        handle.closeFile()
        XCTAssertFalse(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature, publicKey: publicKey), "one extra byte breaks the signature")
    }

    func testABundledEd25519KeyIsReadOrRefusesEverything() throws {
        XCTAssertNil(HarnessUpdateVerifier.edKey(at: nil), "no key file: only the DSA signature is checked")
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let file = folder.appendingPathComponent("ed25519_pub.txt")
        try Data((key.base64EncodedString() + "\n").utf8).write(to: file)
        XCTAssertEqual(HarnessUpdateVerifier.edKey(at: file), key)
        try Data("not a key".utf8).write(to: file)
        XCTAssertEqual(HarnessUpdateVerifier.edKey(at: file), Data(), "a damaged key file matches no signature instead of switching the check off")
        XCTAssertEqual(HarnessUpdateVerifier.edKey(at: folder.appendingPathComponent("missing.txt")), Data())
    }

    func testWithAnEd25519KeyAnUpdateNeedsBothSignatures() throws {
        let dsa = makeKey("good")
        let ed = Curve25519.Signing.PrivateKey()
        let archive = makeArchive(build: 3978)
        let dsaSignature = sign(archive, key: "good")
        let edSignature = try ed.signature(for: Data(contentsOf: archive)).base64EncodedString()
        let publicKey = ed.publicKey.rawRepresentation

        let unsigned = updates(publicKey: dsa, edPublicKey: publicKey)
        XCTAssertNil(unsigned.appcast(appcast([(3978, dsaSignature, false, "10.13")])), "an item without the Ed25519 signature is never offered")
        XCTAssertThrowsError(try unsigned.archive(at: archive, build: 3978).get())

        let forged = updates(publicKey: dsa, edPublicKey: publicKey)
        let other = try Curve25519.Signing.PrivateKey().signature(for: Data(contentsOf: archive)).base64EncodedString()
        XCTAssertEqual(forged.appcast(appcast([(3978, dsaSignature, false, "10.13")], ed: other))?.build, 3978)
        XCTAssertThrowsError(try forged.archive(at: archive, build: 3978).get())
        XCTAssertEqual(forged.state.name, "failed")
        XCTAssertTrue((forged.status["error"] as? String ?? "").contains("signature"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state/3978").path), "a refused archive is deleted")

        let damagedKey = updates(publicKey: dsa, edPublicKey: Data())
        _ = damagedKey.appcast(appcast([(3978, dsaSignature, false, "10.13")], ed: edSignature))
        XCTAssertThrowsError(try damagedKey.archive(at: archive, build: 3978).get())

        let signed = updates(publicKey: dsa, edPublicKey: publicKey)
        XCTAssertEqual(signed.appcast(appcast([(3978, dsaSignature, false, "10.13")], ed: edSignature))?.edSignature, edSignature)
        XCTAssertEqual(try signed.archive(at: archive, build: 3978).get().build, 3978)
        XCTAssertEqual(signed.state.name, "ready")

        let older = updates(publicKey: dsa)
        XCTAssertEqual(older.appcast(appcast([(3978, dsaSignature, false, "10.13")], ed: edSignature))?.build, 3978, "a build without the key ignores the extra signature")
        XCTAssertEqual(try older.archive(at: archive, build: 3978).get().build, 3978)
    }

    func testTheCISignerAndTheAppcastCarryASignatureTheUpdaterAccepts() throws {
        let buildbox = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../buildbox").standardizedFileURL
        let signer = buildbox.appendingPathComponent("ed25519-sign.swift")
        let script = buildbox.appendingPathComponent("teleharness-appcast.py")
        guard FileManager.default.fileExists(atPath: signer.path), FileManager.default.fileExists(atPath: script.path) else {
            return
        }
        let archive = makeArchive(build: 3978)
        let privateKey = folder.appendingPathComponent("ed25519_priv.txt")
        let generated = shell("swift '\(signer.path)' generate '\(privateKey.path)'")
        guard generated.status == 0 else {
            throw XCTSkip("the swift interpreter can't run the signer here")
        }
        let publicKey = try XCTUnwrap(Data(base64Encoded: generated.output.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: privateKey.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertNotEqual(shell("swift '\(signer.path)' generate '\(privateKey.path)'").status, 0, "an existing key is never replaced")
        let signature = shell("swift '\(signer.path)' sign '\(archive.path)' '\(privateKey.path)'").output.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(HarnessUpdateVerifier.verifyEd25519(archive: archive, signature: signature, publicKey: publicKey))
        let xml = shell("python3 -I '\(script.path)' --build 3978 --version 1.1 --signature 'c2ln' --ed-signature '\(signature)' --archive '\(archive.path)' --internal-url https://t.me/teleharness_files/77 --minimum-system 14.0")
        XCTAssertEqual(xml.status, 0)
        XCTAssertEqual(HarnessAppcastItem.parse(Data(xml.output.utf8)).first?.edSignature, signature, xml.output)
        let plain = shell("python3 -I '\(script.path)' --build 3978 --version 1.1 --signature 'c2ln' --archive '\(archive.path)' --internal-url https://t.me/teleharness_files/77 --minimum-system 14.0")
        XCTAssertNil(HarnessAppcastItem.parse(Data(plain.output.utf8)).first?.edSignature)
        XCTAssertFalse(plain.output.contains("edSignature"))
    }

    func testAnAppcastOffersOnlyANewerBuildAndKeepsAReadyOne() {
        let updates = updates(publicKey: nil)
        XCTAssertNil(updates.appcast(appcast([(3977, "c2ln", false, "10.13")])))
        XCTAssertEqual(updates.state, .idle)
        XCTAssertNotNil(updates.lastCheck)
        XCTAssertEqual(updates.appcast(appcast([(3978, "c2ln", false, "10.13")]))?.build, 3978)
        XCTAssertEqual(updates.state.name, "available")
        XCTAssertEqual(updates.status["state"] as? String, "available")
        XCTAssertEqual((updates.status["update"] as? [String: Any])?["build"] as? Int, 3978)
    }

    func testASignedArchiveBecomesReadyToInstall() throws {
        let key = makeKey("good")
        let archive = makeArchive(build: 3978)
        let updates = updates(publicKey: key)
        var ready: (HarnessAppcastItem, URL)?
        updates.onReady = { ready = ($0, $1) }
        XCTAssertNotNil(updates.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])))
        let result = updates.archive(at: archive, build: 3978)
        XCTAssertEqual(try result.get().build, 3978)
        guard case let .ready(item, app) = updates.state else {
            return XCTFail("expected ready, got \(updates.state)")
        }
        XCTAssertEqual(item.build, 3978)
        XCTAssertEqual(app.lastPathComponent, "Dictator.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Info.plist").path))
        XCTAssertEqual(ready?.1, app)
        XCTAssertEqual(updates.markInstalling()?.0.build, 3978)
        XCTAssertEqual(updates.state.name, "installing")
        XCTAssertNil(updates.markInstalling())
    }

    func testTelegramReportsProgressAndFailuresForTheOfferedBuildOnly() {
        let updates = updates(publicKey: nil)
        XCTAssertFalse(updates.downloadProgress(build: 3978, current: 10, total: 100), "nothing was offered yet")
        XCTAssertNotNil(updates.appcast(appcast([(3978, "c2ln", false, "10.13")])))
        XCTAssertFalse(updates.downloadProgress(build: 3990, current: 10, total: 100))
        XCTAssertTrue(updates.downloadProgress(build: 3978, current: 25, total: 100))
        XCTAssertEqual(updates.download?.fraction, 0.25)
        XCTAssertEqual((updates.status["download"] as? [String: Any])?["current"] as? Int64, 25)
        XCTAssertNotNil(updates.appcast(appcast([(3978, "c2ln", false, "10.13")])))
        XCTAssertEqual(updates.download?.current, 25, "offering the same build again keeps its progress")
        XCTAssertFalse(updates.downloadFailed(build: 3990, message: "stalled"))
        XCTAssertTrue(updates.downloadFailed(build: 3978, message: "stalled"))
        guard case let .failed(item, message) = updates.state else {
            return XCTFail("expected failed, got \(updates.state)")
        }
        XCTAssertEqual(item?.build, 3978)
        XCTAssertTrue(message.contains("stalled"))
        XCTAssertNil(updates.download)
        XCTAssertEqual(updates.appcast(appcast([(3978, "c2ln", false, "10.13")]))?.build, 3978, "the next check offers it again")
        XCTAssertEqual(updates.state.name, "available")
    }

    func testAStuckUpdateAsksTelegramAgainButAFailedInstallDoesNot() {
        let updates = updates(publicKey: nil)
        let start = Date()
        XCTAssertFalse(updates.recheckIfStalled(now: start.addingTimeInterval(3600)), "idle never asks")
        XCTAssertNotNil(updates.appcast(appcast([(3978, "c2ln", false, "10.13")])))
        XCTAssertFalse(updates.recheckIfStalled(now: Date().addingTimeInterval(60)))
        XCTAssertTrue(updates.downloadProgress(build: 3978, current: 1, total: 2, now: Date().addingTimeInterval(200)))
        XCTAssertFalse(updates.recheckIfStalled(now: Date().addingTimeInterval(400)), "progress counts as activity")
        let later = Date().addingTimeInterval(200 + AppUpdates.recheckWhileWaiting + 1)
        XCTAssertTrue(updates.recheckIfStalled(now: later))
        XCTAssertFalse(updates.recheckIfStalled(now: later.addingTimeInterval(10)), "one request per interval")
        XCTAssertTrue(updates.downloadFailed(build: 3978, message: "stalled"))
        XCTAssertFalse(updates.recheckIfStalled(now: later.addingTimeInterval(AppUpdates.recheckWhileWaiting + 1)), "a failed download waits longer")
        XCTAssertTrue(updates.recheckIfStalled(now: later.addingTimeInterval(AppUpdates.recheckAfterFailure + 1)))
        updates.installFailed("Move it to Applications")
        XCTAssertFalse(updates.recheckIfStalled(now: later.addingTimeInterval(24 * 3600)))
    }

    func testAnOlderBuildCheckedLateDoesNotReplaceANewerOffer() throws {
        let key = makeKey("good")
        let old = makeArchive(build: 3978)
        let newer = makeArchive(build: 3979)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let updates = updates(publicKey: key, verifyCode: { _, _ in
            entered.signal()
            release.wait()
            return .success(())
        })
        XCTAssertNotNil(updates.appcast(appcast([(3978, sign(old, key: "good"), false, "10.13")])))
        let checked = expectation(description: "3978 checked")
        var result: Result<HarnessAppcastItem, HarnessFailure>?
        DispatchQueue.global().async {
            result = updates.archive(at: old, build: 3978)
            checked.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(updates.appcast(appcast([(3979, sign(newer, key: "good"), false, "10.13")]))?.build, 3979)
        release.signal()
        wait(for: [checked], timeout: 10)
        guard case .failure = result else {
            return XCTFail("the older build isn't made ready over the newer offer")
        }
        guard case let .available(item) = updates.state, item.build == 3979 else {
            return XCTFail("the newer build stays offered, got \(updates.state)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state/ready.json").path))
    }

    func testABuildThatFailedToInstallTwiceIsNotOfferedOrInstalledAgainEvenBeforeTheRestartCheck() throws {
        let key = makeKey("good")
        let archive = makeArchive(build: 3978)
        let first = updates(publicKey: key)
        XCTAssertNotNil(first.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])))
        _ = try first.archive(at: archive, build: 3978).get()
        XCTAssertNotNil(first.markInstalling())
        _ = try first.archive(at: archive, build: 3978).get()
        XCTAssertNotNil(first.markInstalling())
        XCTAssertNil(first.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])))
        XCTAssertEqual(first.state.name, "installing", "a check while the second install is quitting the app leaves it installing, not failed")
        let relaunched = updates(publicKey: key)
        XCTAssertNil(relaunched.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])), "an appcast that arrives before the staged app is checked doesn't offer a third install")
        guard case .failed = relaunched.state else {
            return XCTFail("it says why, got \(relaunched.state)")
        }
        _ = try first.archive(at: archive, build: 3978).get()
        XCTAssertNil(first.markInstalling(), "and a ready copy isn't installed a third time")
    }

    func testAReadyUpdateSurvivesARestartAndIsDroppedOnceInstalled() throws {
        let key = makeKey("good")
        let archive = makeArchive(build: 3978)
        let first = updates(publicKey: key)
        XCTAssertNotNil(first.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])))
        _ = try first.archive(at: archive, build: 3978).get()
        guard case let .ready(_, app) = first.state else {
            return XCTFail("expected ready, got \(first.state)")
        }

        let refused = updates(publicKey: key, verifyCode: { _, _ in .failure(HarnessFailure("not signed")) })
        refused.restoreReady()
        XCTAssertEqual(refused.state, .idle, "a staged app that fails the code check is not offered")

        _ = try first.archive(at: archive, build: 3978).get()
        let restarted = updates(publicKey: key)
        var restored: HarnessAppcastItem?
        restarted.onReady = { item, _ in restored = item }
        restarted.restoreReady()
        guard case let .ready(item, restoredApp) = restarted.state else {
            return XCTFail("expected ready after a restart, got \(restarted.state)")
        }
        XCTAssertEqual(item.build, 3978)
        XCTAssertEqual(item.version, "1.0")
        XCTAssertEqual(restoredApp.path, app.path)
        XCTAssertEqual(restored?.build, 3978)

        XCTAssertNotNil(restarted.markInstalling())
        let afterOneTry = updates(publicKey: key)
        afterOneTry.restoreReady()
        guard case .ready = afterOneTry.state else {
            return XCTFail("one install that didn't take is tried again, got \(afterOneTry.state)")
        }
        XCTAssertNotNil(afterOneTry.markInstalling())
        let afterTwoTries = updates(publicKey: key)
        afterTwoTries.restoreReady()
        guard case .failed = afterTwoTries.state else {
            return XCTFail("a swap that keeps failing must not relaunch-loop, got \(afterTwoTries.state)")
        }
        XCTAssertFalse(afterTwoTries.recheckIfStalled(now: Date().addingTimeInterval(24 * 3600)))
        XCTAssertNil(afterTwoTries.appcast(appcast([(3978, sign(archive, key: "good"), false, "10.13")])), "an update check doesn't offer the same build again, which would download and install it once more")
        if case .failed = afterTwoTries.state {} else {
            XCTFail("it stays failed, got \(afterTwoTries.state)")
        }

        let installed = updates(build: 3978, publicKey: key)
        installed.restoreReady()
        XCTAssertEqual(installed.state, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state/3978").path), "the installed build's staging folder is removed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state/ready.json").path))
    }

    func testRefusesTamperedUnsignedOrMismatchedArchives() throws {
        let key = makeKey("good")
        let archive = makeArchive(build: 3978)
        let signature = sign(archive, key: "good")

        let tampered = updates(publicKey: key)
        let copy = folder.appendingPathComponent("tampered.zip")
        try FileManager.default.copyItem(at: archive, to: copy)
        let handle = try FileHandle(forWritingTo: copy)
        handle.seekToEndOfFile()
        handle.write(Data("x".utf8))
        handle.closeFile()
        _ = tampered.appcast(appcast([(3978, signature, false, "10.13")]))
        XCTAssertThrowsError(try tampered.archive(at: copy, build: 3978).get())
        XCTAssertEqual(tampered.state.name, "failed")
        XCTAssertTrue((tampered.status["error"] as? String ?? "").contains("signature"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("state/3978").path), "a refused archive is deleted")

        let unsigned = updates(publicKey: key)
        XCTAssertNil(unsigned.appcast(appcast([(3978, "", false, "10.13")])), "an item without a signature is never offered")
        XCTAssertThrowsError(try unsigned.archive(at: archive, build: 3978).get())

        let noKey = updates(publicKey: nil)
        _ = noKey.appcast(appcast([(3978, signature, false, "10.13")]))
        XCTAssertThrowsError(try noKey.archive(at: archive, build: 3978).get())

        let wrongBuild = makeArchive(build: 3979)
        let mismatched = updates(publicKey: key)
        _ = mismatched.appcast(appcast([(3978, sign(wrongBuild, key: "good"), false, "10.13")]))
        XCTAssertThrowsError(try mismatched.archive(at: wrongBuild, build: 3978).get(), "the app inside must be the announced build")

        let otherApp = makeArchive(build: 3978, identifier: "com.example.other")
        let foreign = updates(publicKey: key)
        _ = foreign.appcast(appcast([(3978, sign(otherApp, key: "good"), false, "10.13")]))
        XCTAssertThrowsError(try foreign.archive(at: otherApp, build: 3978).get(), "a signed archive of a different app is refused")

        let codeRefused = updates(publicKey: key, verifyCode: { _, _ in .failure(HarnessFailure("The update isn't signed by Telegram.")) })
        _ = codeRefused.appcast(appcast([(3978, signature, false, "10.13")]))
        XCTAssertThrowsError(try codeRefused.archive(at: archive, build: 3978).get())
        XCTAssertEqual(codeRefused.status["error"] as? String, "The update isn't signed by Telegram.")

        XCTAssertThrowsError(try updates(publicKey: key).archive(at: archive, build: 3978).get(), "an archive nobody offered is refused")
    }

    func testTheRealCodeCheckRefusesAnUnsignedApp() {
        let archive = makeArchive(build: 3978)
        shell("ditto -x -k '\(archive.path)' unpacked")
        let app = folder.appendingPathComponent("unpacked/Dictator.app")
        guard case .failure = HarnessUpdateVerifier.verifyCode(app: app, bundleIdentifier: AppUpdatesTests.identifier) else {
            return XCTFail("an unsigned app must not pass")
        }
    }

    func testAutoInstallIsOnByDefaultAndPersists() {
        let first = updates(publicKey: nil)
        XCTAssertTrue(first.autoInstall)
        first.autoInstall = false
        XCTAssertFalse(updates(publicKey: nil).autoInstall)
    }

    func testTheSocketEndpointsDriveTheUpdate() throws {
        let key = makeKey("good")
        let archive = makeArchive(build: 3978)
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertEqual(groupsRequest(server, "GET", "/v1/update/status").status, 404)

        let updates = updates(publicKey: key)
        server.updates = updates
        let ready = expectation(description: "ready")
        updates.onReady = { _, _ in ready.fulfill() }
        XCTAssertEqual(groupsRequest(server, "GET", "/v1/update/status").json["build"] as? Int, 3977)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/appcast", ["nope": 1]).status, 400)

        let xml = String(decoding: appcast([(3978, sign(archive, key: "good"), false, "10.13")]), as: UTF8.self)
        let offered = groupsRequest(server, "POST", "/v1/update/appcast", ["xml": xml])
        XCTAssertEqual(offered.status, 200)
        XCTAssertEqual((offered.json["wanted"] as? [String: Any])?["internalUrl"] as? String, "https://t.me/teleharness_files/3978")

        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/progress", ["build": 3978]).status, 400)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/progress", ["build": 3978, "current": 512, "total": 1024]).json["ok"] as? Bool, true)
        XCTAssertEqual(((groupsRequest(server, "GET", "/v1/update/status").json["download"]) as? [String: Any])?["total"] as? Int, 1024)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/failed", ["build": 3999, "error": "stalled"]).json["ok"] as? Bool, false)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/archive", ["path": archive.path, "build": 3999]).status, 409)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/archive", ["path": "/nonexistent.zip", "build": 3978]).status, 400)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/update/archive", ["path": archive.path, "build": 3978]).status, 202)
        wait(for: [ready], timeout: 20)
        XCTAssertEqual(groupsRequest(server, "GET", "/v1/update/status").json["state"] as? String, "ready")

        let settings = groupsRequest(server, "POST", "/v1/update/settings", ["autoInstall": false])
        XCTAssertEqual(settings.json["autoInstall"] as? Bool, false)
        XCTAssertEqual((groupsRequest(server, "GET", "/v1/status").json["appUpdate"] as? [String: Any])?["state"] as? String, "ready")
    }

    func testTheCIAppcastParsesBackIntoTheUpdate() {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../buildbox/teleharness-appcast.py").standardizedFileURL
        guard FileManager.default.fileExists(atPath: script.path) else {
            return
        }
        let archive = makeArchive(build: 3978)
        let notes = folder.appendingPathComponent("notes.txt")
        try? Data("Faster boot\nFixed <menu> & tabs".utf8).write(to: notes)
        let xml = shell("python3 -I '\(script.path)' --build 3978 --version 1.1 --signature 'c2ln+/=' --archive '\(archive.path)' --internal-url https://t.me/teleharness_files/77 --minimum-system 14.0 --notes '\(notes.path)'")
        XCTAssertEqual(xml.status, 0)
        let items = HarnessAppcastItem.parse(Data(xml.output.utf8))
        XCTAssertEqual(items.count, 1, xml.output)
        XCTAssertEqual(items.first?.build, 3978)
        XCTAssertEqual(items.first?.version, "1.1")
        XCTAssertEqual(items.first?.signature, "c2ln+/=")
        XCTAssertEqual(items.first?.internalUrl, "https://t.me/teleharness_files/77")
        XCTAssertEqual(items.first?.minimumSystemVersion, "14.0")
        XCTAssertEqual(items.first?.notes, "Faster boot\nFixed <menu> & tabs")
        XCTAssertEqual(items.first?.length, (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? -1)
    }

    func testTheSwapScriptWaitsMovesAndRelaunches() {
        let script = AppUpdates.swapScript(pid: 4242, current: URL(fileURLWithPath: "/Applications/Dictator.app"), staged: URL(fileURLWithPath: "/Users/me/it's/Dictator.app"))
        XCTAssertTrue(script.contains("kill -0 4242"))
        XCTAssertTrue(script.contains("mv '/Applications/Dictator.app' '/Applications/Dictator.app.previous'"))
        XCTAssertTrue(script.contains("'/Users/me/it'\\''s/Dictator.app'"))
        XCTAssertTrue(script.contains("open '/Applications/Dictator.app'"))
        XCTAssertTrue(script.contains("xattr -dr com.apple.quarantine '/Users/me/it'\\''s/Dictator.app'"))
        XCTAssertTrue(script.contains("rm -rf '/Applications/Dictator.app'\n    mv '/Applications/Dictator.app.previous' '/Applications/Dictator.app'"), "a half-finished move is cleared and the old app put back: \(script)")
    }

    func testATranslocatedAppIsUpdatedWhereItReallyIs() throws {
        let updates = updates(publicKey: nil)
        let installed = folder.appendingPathComponent("Applications/Dictator.app", isDirectory: true)
        let contents = installed.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": AppUpdatesTests.identifier, "CFBundleVersion": "3977"]
        info.write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
        let translocated = URL(fileURLWithPath: "/private/var/folders/xy/T/AppTranslocation/0C3A/d/Dictator.app", isDirectory: true)
        XCTAssertEqual(updates.installLocation(of: installed, original: { _ in XCTFail("an app in place isn't looked up"); return nil }), installed)
        XCTAssertEqual(updates.installLocation(of: translocated, original: { $0 == translocated ? installed : nil }), installed)
        XCTAssertNil(updates.installLocation(of: translocated, original: { _ in nil }))
        let other: NSDictionary = ["CFBundleIdentifier": AppUpdatesTests.identifier, "CFBundleVersion": "3990"]
        other.write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
        XCTAssertNil(updates.installLocation(of: translocated, original: { _ in installed }), "a copy that was replaced meanwhile isn't overwritten")
        XCTAssertNil(AppTranslocation.original(installed))
        XCTAssertTrue(AppTranslocation.isTranslocated(translocated))
        XCTAssertFalse(AppTranslocation.isTranslocated(installed))
    }

    func testAnUpdateLandsOnTheAppThatIsInstalledWhateverItIsCalled() {
        let script = AppUpdates.swapScript(pid: 7, current: URL(fileURLWithPath: "/Applications/Teleharness.app"), staged: URL(fileURLWithPath: "/tmp/unpacked/Dictator.app"))
        XCTAssertTrue(script.contains("mv '/Applications/Teleharness.app' '/Applications/Teleharness.app.previous'"))
        XCTAssertTrue(script.contains("mv '/tmp/unpacked/Dictator.app' '/Applications/Teleharness.app'"), "the renamed build replaces the installed copy in place: \(script)")
        XCTAssertTrue(script.contains("open '/Applications/Teleharness.app'"))
        XCTAssertFalse(script.contains("/Applications/Dictator.app"))
        XCTAssertEqual(AppName.listed(URL(fileURLWithPath: "/Applications/Teleharness.app")), "Teleharness", "the name macOS lists is the one on disk, so permission hints use it")
        XCTAssertEqual(AppName.listed(URL(fileURLWithPath: "/Applications/Dictator.app")), "Dictator")
        XCTAssertEqual(AppName.listed(URL(fileURLWithPath: "/usr/local/bin/agent-harness")), "Dictator")
    }
}
