import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (AppUpdateViewController, appUpdateEntries):
// - initializing / not inited: gray "Retrieving Information..." row, no action, no changelog
// - failed: accent "Check for Updates" (resets the updater) and the error text in red under it
// - up to date: accent "Check for Updates" (resets the updater) and "You have the latest version" under it
// - update available: accent "Download Update" (driver.downloadUpdate) plus the newest-available note and the changelog
// - downloading: gray "Downloading...  <current> / <total>" plus the note and the changelog
// - unarchiving: gray "Unarchiving..." plus the note and the changelog
// - ready to install: accent "Update Telegram" (install and relaunch) plus the note and the changelog
// - installing: no rows
// - changelog: "**<version title>**\n<update text>", selectable
// - title AppUpdate.Title, analytics settings.app_update, pushed from settings or shown in a modal
final class AppUpdateFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.appupdate.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private func state(_ status: String, error: String = "", downloadedBytes: Int = 0, totalBytes: Int = 0, version: String = "", text: String = "") -> Value {
        .record(["status": .string(status), "error": .string(error), "downloadedBytes": .int(downloadedBytes), "totalBytes": .int(totalBytes), "version": .string(version), "text": .string(text)])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("appupdate.state") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("appupdate.check") { _, _ in calls("check") }
        libraries.implementAction("appupdate.download") { _, _ in calls("download") }
        libraries.implementAction("appupdate.install") { _, _ in calls("install") }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "appupdate needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "AppUpdate.Title")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.app_update")
        XCTAssertNil(doc.meta["presentation"])
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "ignoreReturn")
        let environment = DefaultEnvironment(strings: [
            "AppUpdate.CheckForUpdates": "Check for Updates",
            "AppUpdate.DownloadUpdate": "Download Update",
            "AppUpdate.RetrievingInfo": "Retrieving Information...",
            "AppUpdate.Downloading": "Downloading...",
            "AppUpdate.Unarchiving": "Unarchiving...",
            "AppUpdate.Uptodate": "You have the latest version of Telegram.",
            "AppUpdate.NewestAvailable": "Please update the app.",
            "Update.UpdateTelegram": "Update Telegram",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) {
        _ = runtime.handle("open", [.string(id)])
        _ = runtime.flush()
    }

    private func ids(_ runtime: LoomRuntime) -> Set<String> {
        Set(find(runtime) { ["check", "checking", "download", "downloading", "unarchiving", "install", "changelog"].contains($0.style.id) }.map { $0.style.id })
    }

    func testCheckingShowsOnlyTheGrayRow() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        XCTAssertEqual(ids(runtime), ["checking"])
        XCTAssertEqual(texts(runtime), ["Retrieving Information..."])
        push(state("checking"))
        tap(runtime, "checking")
        XCTAssertEqual(calls, [])
    }

    func testFailedShowsTheErrorAndChecksAgain() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("failed", error: "The network is down."))
        XCTAssertEqual(ids(runtime), ["check"])
        XCTAssertEqual(texts(runtime), ["Check for Updates", "The network is down."])
        tap(runtime, "check")
        XCTAssertEqual(calls, ["check"])
    }

    func testUpToDateChecksAgain() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("uptodate", version: "ignored"))
        XCTAssertEqual(ids(runtime), ["check"])
        XCTAssertEqual(texts(runtime), ["Check for Updates", "You have the latest version of Telegram."])
        tap(runtime, "check")
        XCTAssertEqual(calls, ["check"])
    }

    func testAvailableDownloadsAndShowsTheChangelog() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("available", version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(ids(runtime), ["download", "changelog"])
        XCTAssertEqual(texts(runtime), ["Download Update", "Please update the app.", "**Version 12.1**\nFixes"])
        tap(runtime, "download")
        XCTAssertEqual(calls, ["download"])
    }

    func testChangelogEndsWithOneLegacySectionGap() throws {
        let (runtime, push) = try make { _ in }
        push(state("available", version: "Version 12.1", text: "Fixes"))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 100))
        let changelog = try XCTUnwrap(find(runtime) { $0.style.id == "changelog" }.first)
        let scroll = try XCTUnwrap(find(runtime) { $0.kind == .scroll }.first)
        XCTAssertEqual(changelog.style.padding.bottom, 5)
        XCTAssertEqual(scroll.contentSize.height - changelog.frame.maxY, 20)
    }

    func testDownloadingShowsTheProgress() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("downloading", downloadedBytes: 1_258_291, totalBytes: 3_565_158, version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(ids(runtime), ["downloading", "changelog"])
        XCTAssertEqual(texts(runtime).first, "Downloading...  1.2 MB / 3.4 MB")
        push(state("downloading", downloadedBytes: 2_097_152, totalBytes: 3_565_158, version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(texts(runtime).first, "Downloading...  2.0 MB / 3.4 MB")
        tap(runtime, "downloading")
        XCTAssertEqual(calls, [])
    }

    func testUnarchivingThenReadyInstalls() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("unarchiving", version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(ids(runtime), ["unarchiving", "changelog"])
        XCTAssertEqual(texts(runtime).first, "Unarchiving...")
        tap(runtime, "unarchiving")
        XCTAssertEqual(calls, [])
        push(state("ready", version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(ids(runtime), ["install", "changelog"])
        XCTAssertEqual(texts(runtime).first, "Update Telegram")
        tap(runtime, "install")
        XCTAssertEqual(calls, ["install"])
    }

    func testReturnIsConsumedWithoutInstallingReadyUpdate() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("ready", version: "Version 12.1", text: "Fixes"))
        XCTAssertTrue(runtime.handle("ignoreReturn", []))
        _ = runtime.flush()
        XCTAssertEqual(ids(runtime), ["install", "changelog"])
        XCTAssertEqual(calls, [])
    }

    func testInstallingShowsNothing() throws {
        let (runtime, push) = try make { _ in }
        push(state("installing", version: "Version 12.1", text: "Fixes"))
        XCTAssertEqual(ids(runtime), [])
        XCTAssertEqual(texts(runtime), [])
    }
}
