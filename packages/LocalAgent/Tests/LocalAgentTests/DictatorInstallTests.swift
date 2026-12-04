import Foundation
import XCTest
@testable import LocalAgent

final class DictatorInstallTests: LocalAgentTestCase {
    func testADictatorInTheTrashOrGoneDoesNotCountAsInstalled() {
        let here: (String) -> Bool = { _ in true }
        XCTAssertTrue(DictatorInstall.counts(URL(fileURLWithPath: "/Applications/Dictator.app"), exists: here))
        XCTAssertTrue(DictatorInstall.counts(URL(fileURLWithPath: "/Users/me/projects/tools/agent-harness/bin/Dictator.app"), exists: here))
        XCTAssertFalse(DictatorInstall.counts(URL(fileURLWithPath: "/Users/me/.Trash/Dictator.app"), exists: here))
        XCTAssertFalse(DictatorInstall.counts(URL(fileURLWithPath: "/Volumes/Disk/.Trashes/501/.Trash/Dictator 2.app"), exists: here))
        XCTAssertFalse(DictatorInstall.counts(URL(fileURLWithPath: "/Applications/Dictator.app"), exists: { _ in false }))
    }

    private func appcast(_ items: [(build: Int, forbidden: Bool, minimum: String, link: Bool)]) -> Data {
        var lines = ["<?xml version=\"1.0\" encoding=\"utf-8\"?>", "<rss version=\"2.0\" xmlns:sparkle=\"http://www.andymatuschak.org/xml-namespaces/sparkle\">", "<channel>", "<title>Dictator</title>"]
        for item in items {
            lines.append("<item>")
            lines.append("<title>1.0 (\(item.build))</title>")
            lines.append("<description>Faster VM boot&lt;br&gt;Fixed the menu bar</description>")
            let link = item.link ? " internalUrl=\"https://t.me/teleharness_files/\(item.build)\"" : ""
            lines.append("<enclosure sparkle:version=\"\(item.build)\" sparkle:shortVersionString=\"1.0\" sparkle:dsaSignature=\"MC0C\" url=\"https://t.me/teleharness_files/\(item.build)\" length=\"1234\" forbidden=\"\(item.forbidden)\" fileName=\"Teleharness-\(item.build).app.zip\"\(link) type=\"application/octet-stream\"/>")
            lines.append("<sparkle:minimumSystemVersion>\(item.minimum)</sparkle:minimumSystemVersion>")
            lines.append("</item>")
        }
        lines.append(contentsOf: ["</channel>", "</rss>"])
        return Data(lines.joined(separator: "\n").utf8)
    }

    func testTheNewestBuildThisMacCanRunIsChosen() {
        let releases = DictatorInstall.parse(appcast([(4100, false, "14.0", true), (4108, false, "14.0", true), (4110, true, "14.0", true), (4111, false, "99.0", true), (4112, false, "14.0", false)]))
        XCTAssertEqual(releases.map(\.build), [4100, 4108, 4111, 4112])
        XCTAssertEqual(releases[1], DictatorRelease(build: 4108, version: "1.0", internalUrl: "https://t.me/teleharness_files/4108", minimumSystemVersion: "14.0", length: 1234))
        let system = OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)
        XCTAssertEqual(DictatorInstall.newest(releases, system: system)?.build, 4108, "a forbidden build, one for a newer macOS and one without a file link are skipped")
        XCTAssertNil(DictatorInstall.newest(releases, system: OperatingSystemVersion(majorVersion: 13, minorVersion: 6, patchVersion: 0)))
        XCTAssertEqual(DictatorInstall.parse(Data("not xml".utf8)), [])
    }

    func testTheAppGoesToApplicationsOrToTheUsersOwnFolder() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        XCTAssertEqual(DictatorInstall.destination(home: home, writable: { _ in true }).path, "/Applications")
        XCTAssertEqual(DictatorInstall.destination(home: home, writable: { _ in false }).path, "/Users/someone/Applications")
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictator-install-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func unpack(name: String = "Dictator.app", bundle: String = DictatorInstall.bundleIdentifier, build: String = "4108", marker: String = "new") -> (URL, URL) -> Bool {
        return { _, folder in
            let contents = folder.appendingPathComponent(name).appendingPathComponent("Contents")
            try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: NSDictionary = ["CFBundleIdentifier": bundle, "CFBundleVersion": build]
            info.write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
            try? Data(marker.utf8).write(to: contents.appendingPathComponent("marker"))
            return true
        }
    }

    private let release = DictatorRelease(build: 4108, version: "1.0", internalUrl: "https://t.me/x/1", minimumSystemVersion: nil)

    func testAVerifiedDownloadIsMovedIntoPlace() throws {
        let root = try folder()
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        let archive = root.appendingPathComponent("Teleharness-4108.app.zip")
        var checked: URL?
        let result = DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(), verify: { checked = $0; return .success(()) })
        let app = try result.get()
        XCTAssertEqual(app.path, applications.appendingPathComponent("Dictator.app").path)
        XCTAssertEqual(checked?.lastPathComponent, "Dictator.app")
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("Contents/marker"), encoding: .utf8), "new")
        let again = DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(marker: "newer"), verify: { _ in .success(()) })
        XCTAssertEqual(try again.get(), app)
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("Contents/marker"), encoding: .utf8), "newer", "a stray copy at the same place is replaced")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("dictator-install-") && !$0.hasPrefix("dictator-install-tests-") }
        XCTAssertEqual(leftovers, [])
    }

    func testAnythingButTheAnnouncedSignedAppIsRefused() throws {
        let root = try folder()
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        let archive = root.appendingPathComponent("a.zip")
        XCTAssertEqual(DictatorInstall.install(archive: archive, release: release, into: applications, unzip: { _, _ in false }, verify: { _ in .success(()) }), .failure(.unpacked))
        XCTAssertEqual(DictatorInstall.install(archive: archive, release: release, into: applications, unzip: { _, _ in true }, verify: { _ in .success(()) }), .failure(.noApp))
        XCTAssertEqual(DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(bundle: "com.example.other"), verify: { _ in .success(()) }), .failure(.wrongApp))
        XCTAssertEqual(DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(build: "4107"), verify: { _ in .success(()) }), .failure(.wrongApp))
        XCTAssertEqual(DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(), verify: { _ in .failure(.unsigned("-67050")) }), .failure(.unsigned("-67050")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: applications.appendingPathComponent("Dictator.app").path))
        XCTAssertEqual(DictatorInstallError.unsigned("-67050").text, "The download isn't signed by Telegram (-67050).")
        let linked = DictatorInstall.install(archive: archive, release: release, into: applications, unzip: { _, folder in
            (try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Dictator.app"), withDestinationURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"))) != nil
        }, verify: { _ in .success(()) })
        XCTAssertEqual(linked, .failure(.noApp), "a link dressed as the app is not installed")
        _ = unpack(bundle: "com.example.other", marker: "theirs")(applications, applications)
        let blocked = DictatorInstall.install(archive: archive, release: release, into: applications, unzip: unpack(), verify: { _ in .success(()) })
        guard case .failure(.moved) = blocked else {
            return XCTFail("another app with the same name was replaced")
        }
        XCTAssertEqual(try String(contentsOf: applications.appendingPathComponent("Dictator.app/Contents/marker"), encoding: .utf8), "theirs")
    }

    func testAnUnsignedBundleFailsTheRealSignatureCheck() throws {
        let root = try folder()
        _ = unpack()(root, root)
        guard case .failure(.unsigned) = DictatorInstall.verifyCode(root.appendingPathComponent("Dictator.app")) else {
            return XCTFail("an unsigned folder passed the signature check")
        }
    }

    func testARealArchiveIsUnpacked() throws {
        let root = try folder()
        let source = root.appendingPathComponent("source", isDirectory: true)
        _ = unpack()(source, source)
        let archive = root.appendingPathComponent("Teleharness-4108.app.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", source.appendingPathComponent("Dictator.app").path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        let result = DictatorInstall.install(archive: archive, release: release, into: applications, verify: { _ in .success(()) })
        XCTAssertEqual(try result.get().lastPathComponent, "Dictator.app")
    }

    func testAnUpdateIsOfferedOnlyForANewerBuildOfAPublishedCopy() {
        let url = URL(fileURLWithPath: "/Applications/Dictator.app")
        let published = DictatorApp(url: url, version: "1.0", build: 4108, running: true)
        let newer = DictatorRelease(build: 4120, version: "1.0", internalUrl: "https://t.me/x/4120", minimumSystemVersion: nil)
        let same = DictatorRelease(build: 4108, version: "1.0", internalUrl: "https://t.me/x/4108", minimumSystemVersion: nil)
        XCTAssertEqual(DictatorInstaller.decide(app: published, newest: newer), .available(newer))
        XCTAssertEqual(DictatorInstaller.decide(app: published, newest: same), .upToDate)
        XCTAssertEqual(DictatorInstaller.decide(app: published, newest: nil), .upToDate)
        let local = DictatorApp(url: url, version: "1.0", build: 1, running: false)
        XCTAssertEqual(DictatorInstaller.decide(app: local, newest: newer), .local, "a build made on this Mac is never replaced from the channel")
        XCTAssertEqual(DictatorInstaller.decide(app: nil, newest: newer), .failed("Dictator isn't installed."))
        XCTAssertEqual(published.versionText, "1.0 (4108)")
        XCTAssertEqual(local.versionText, "1.0 · Local build")
        XCTAssertEqual(newer.title, "1.0 (4120)")
    }

    func testAnInstalledCopyIsReadFromItsBundle() throws {
        let root = try folder()
        _ = unpack(name: "Teleharness.app", build: "4096")(root, root)
        let app = try XCTUnwrap(DictatorApp(url: root.appendingPathComponent("Teleharness.app"), running: false))
        XCTAssertEqual(app.build, 4096)
        XCTAssertFalse(app.isLocal)
        _ = unpack(name: "Other.app", bundle: "com.example.other")(root, root)
        XCTAssertNil(DictatorApp(url: root.appendingPathComponent("Other.app"), running: false))
        XCTAssertNil(DictatorApp(url: root.appendingPathComponent("Missing.app"), running: false))
    }

    private func quarantined(_ path: String) -> Bool {
        return DictatorInstall.isQuarantined(path)
    }

    func testTheInstalledAppIsNotQuarantinedSoMacOSRunsItInPlace() throws {
        let root = try folder()
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        let value = "0083;65000000;Telegram;"
        let make = unpack()
        let download: (URL, URL) -> Bool = { archive, folder in
            _ = make(archive, folder)
            let app = folder.appendingPathComponent("Dictator.app")
            let link = app.appendingPathComponent("Contents/Current")
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: app.appendingPathComponent("Contents/marker"))
            for path in [app.path, app.appendingPathComponent("Contents").path, app.appendingPathComponent("Contents/marker").path] {
                setxattr(path, DictatorInstall.quarantine, value, value.utf8.count, 0, 0)
            }
            setxattr(link.path, DictatorInstall.quarantine, value, value.utf8.count, 0, XATTR_NOFOLLOW)
            return true
        }
        let app = try DictatorInstall.install(archive: root.appendingPathComponent("a.zip"), release: release, into: applications, unzip: download, verify: { app in
            XCTAssertTrue(self.quarantined(app.path), "the signature is checked on the download as it came")
            return .success(())
        }).get()
        for path in [app.path, app.appendingPathComponent("Contents").path, app.appendingPathComponent("Contents/marker").path, app.appendingPathComponent("Contents/Current").path] {
            XCTAssertFalse(quarantined(path), path)
        }
        setxattr(app.path, DictatorInstall.quarantine, value, value.utf8.count, 0, 0)
        XCTAssertTrue(quarantined(app.path))
        let updated = try DictatorInstall.install(archive: root.appendingPathComponent("a.zip"), release: release, into: applications, unzip: download, verify: { _ in .success(()) }).get()
        XCTAssertEqual(updated, app)
        XCTAssertFalse(quarantined(updated.path), "an update over a quarantined copy doesn't keep its mark")
        XCTAssertFalse(quarantined(updated.appendingPathComponent("Contents/marker").path))
    }

    func testAnUpdateQuitsTheCopyMacOSRunsFromATemporaryPlace() {
        let installed = URL(fileURLWithPath: "/Applications/Dictator.app")
        XCTAssertTrue(DictatorInstall.runs(URL(fileURLWithPath: "/Applications/Dictator.app/"), from: installed))
        XCTAssertTrue(DictatorInstall.runs(URL(fileURLWithPath: "/private/var/folders/xy/T/AppTranslocation/0C3A/d/Dictator.app"), from: installed))
        XCTAssertFalse(DictatorInstall.runs(URL(fileURLWithPath: "/Users/me/projects/tools/agent-harness/bin/Dictator.app"), from: installed), "a build made on this Mac keeps running")
        XCTAssertFalse(DictatorInstall.runs(nil, from: installed))
        XCTAssertFalse(DictatorInstall.counts(URL(fileURLWithPath: "/private/var/folders/xy/T/AppTranslocation/0C3A/d/Dictator.app"), exists: { _ in true }), "the temporary copy is never taken for the installed app")
    }

    func testAnUpdateReplacesTheCopyUnderItsOwnName() throws {
        let root = try folder()
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        _ = unpack(name: "Teleharness.app", build: "4096", marker: "old")(applications, applications)
        let result = DictatorInstall.install(archive: root.appendingPathComponent("a.zip"), release: release, into: applications, name: "Teleharness.app", unzip: unpack(marker: "new"), verify: { _ in .success(()) })
        XCTAssertEqual(try result.get().lastPathComponent, "Teleharness.app")
        XCTAssertEqual(try String(contentsOf: applications.appendingPathComponent("Teleharness.app/Contents/marker"), encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: applications.appendingPathComponent("Dictator.app").path), "no second copy next to the one being updated")
    }

    func testTheDownloadLinkIsAChannelPost() {
        XCTAssertEqual(DictatorInstaller.location("https://t.me/teleharness_files/4108")?.username, "teleharness_files")
        XCTAssertEqual(DictatorInstaller.location("https://t.me/teleharness_files/4108")?.messageId, 4108)
        XCTAssertNil(DictatorInstaller.location("https://example.com/teleharness_files/4108"))
        XCTAssertNil(DictatorInstaller.location("https://t.me/teleharness_files"))
        XCTAssertNil(DictatorInstaller.location("https://t.me/teleharness_files/abc"))
    }

    func testTheSizeOfABuildIsRead() {
        let releases = DictatorInstall.parse(appcast([(4108, false, "14.0", true)]))
        XCTAssertEqual(releases.first?.length, 1234)
    }
}
