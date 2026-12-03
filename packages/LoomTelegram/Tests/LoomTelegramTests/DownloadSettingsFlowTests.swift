import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class DownloadSettingsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "opened from Data and Storage with the media type's title, analytics settings.data_storage.auto_download",
        "Private Chats, Group Chats and Channels switches flip that type and save it through updateCategory: autoDownload.toggle(field)",
        "a type with a size limit shows the File Size Limit header and an 8-step slider from 1 MB to 2 GB with the current size label: autoDownload.setSize(index)",
        "a type without a limit shows only the three switches",
        "Videos add Preload Larger Videos, enabled only from 5 MB up, with its description naming the limit in MB: autoDownload.setPreload(!preload)",
        "every change re-renders from the saved category and the autoplay preferences (autoDownload.state)",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/settings.auto_download.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static let steps: [Value] = ["1 MB", "5 MB", "10 MB", "50 MB", "100 MB", "300 MB", "500 MB", "2 GB"].map { .string($0) }

    private static func state(private p: Bool = true, groups: Bool = false, channels: Bool = true, limit: Int? = 3, isVideo: Bool = false, preload: Bool = true) -> Value {
        let labels = steps.map { $0.text }
        return .record([
            "ready": .bool(true),
            "privateChats": .bool(p),
            "groupChats": .bool(groups),
            "channels": .bool(channels),
            "hasLimit": .bool(limit != nil),
            "steps": .list(steps),
            "sizeIndex": .int(limit ?? 0),
            "sizeLabel": .string(limit.map { labels[$0] } ?? ""),
            "isVideo": .bool(isVideo),
            "preloadEnabled": .bool((limit ?? 0) >= 1),
            "preload": .bool(preload),
            "limitMB": .string(limit.map { labels[$0].replacingOccurrences(of: " MB", with: "") } ?? ""),
        ])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var value: Value = .null
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("autoDownload.state") { [unowned self] _, _, update in
                self.push = update
                if self.value != .null { update(self.value) }
                return { self.push = nil }
            }
            libraries.implementAction("autoDownload.toggle") { [unowned self] args, _ in
                self.calls.append("toggle " + args[0].text)
            }
            libraries.implementAction("autoDownload.setSize") { [unowned self] args, _ in
                self.calls.append("size \(args[0].asInt ?? -1)")
            }
            libraries.implementAction("autoDownload.setPreload") { [unowned self] args, _ in
                self.calls.append("preload \(args[0].isTruthy)")
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testNothingUntilTheStateLoads() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), [])
        h.push?(Self.state())
        XCTAssertEqual(ids(runtime), ["privateChats", "groupChats", "channels", "size"])
    }

    func testPhotosShowTheChatTypesAndTheSizeLimit() throws {
        let h = Harness()
        h.value = Self.state(limit: 5)
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["privateChats", "groupChats", "channels", "size"])
        let switches = elements(runtime, { $0.kind == .toggle }).map { $0.style.value != 0 }
        XCTAssertEqual(switches, [true, false, true])
        let slider = try XCTUnwrap(elements(runtime, { $0.kind == .stepSlider }).first)
        XCTAssertEqual(slider.style.value, 5)
        XCTAssertEqual(slider.style.stepCount, 8)
        XCTAssertTrue(slider.style.stepsTitled, "the slider keeps legacy's 70 pt titled height")
        let all = texts(runtime)
        XCTAssertTrue(all.contains("DataAndStorage.CateroryFileSizeLimit.Header"))
        let sizeLabel = try XCTUnwrap(elements(runtime, { $0.kind == .text && $0.style.text == "300 MB" }).first)
        XCTAssertEqual(sizeLabel.style.foreground, .token("secondary"))
        XCTAssertFalse(all.contains("DataAndStorage.Category.PreloadLargeVideos"))
    }

    func testNoLimitHidesTheSizeSection() throws {
        let h = Harness()
        h.value = Self.state(limit: nil)
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["privateChats", "groupChats", "channels"])
        XCTAssertFalse(texts(runtime).contains("DataAndStorage.CateroryFileSizeLimit.Header"))
    }

    func testVideoAddsPreloadWithItsDescription() throws {
        let h = Harness()
        h.value = Self.state(limit: 2, isVideo: true, preload: false)
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["privateChats", "groupChats", "channels", "size", "preload"])
        let all = texts(runtime)
        XCTAssertTrue(all.contains("DataAndStorage.Category.PreloadLargeVideos"))
        XCTAssertTrue(all.contains("DataAndStorage.Category.PreloadLargeVideosDesc"))
        try tap(runtime, "preload")
        XCTAssertEqual(h.calls, ["preload true"])
    }

    func testFileSizeHeaderAndPreloadFooterUseTheLegacyRowInsets() throws {
        let h = Harness()
        h.value = Self.state(limit: 2, isVideo: true)
        let runtime = try runtime(h)
        let header = try XCTUnwrap(elements(runtime, { $0.style.text == "DataAndStorage.CateroryFileSizeLimit.Header" }).first)
        let footer = try XCTUnwrap(elements(runtime, { $0.style.text == "DataAndStorage.Category.PreloadLargeVideosDesc" }).first)
        XCTAssertEqual(header.style.padding, Insets(top: 4, leading: 34, bottom: 5, trailing: 20))
        XCTAssertEqual(footer.style.padding, Insets(top: 5, leading: 34, trailing: 20))
    }

    func testPreloadIsDisabledBelowFiveMegabytes() throws {
        let h = Harness()
        h.value = Self.state(limit: 0, isVideo: true)
        let runtime = try runtime(h)
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == "preload" }).first)
        XCTAssertTrue(row.style.disabled)
        try tap(runtime, "preload")
        XCTAssertEqual(h.calls, [])
    }

    func testTogglesAndSizeChangesCallTheLibrary() throws {
        let h = Harness()
        h.value = Self.state()
        let runtime = try runtime(h)
        try tap(runtime, "privateChats")
        try tap(runtime, "groupChats")
        try tap(runtime, "channels")
        let slider = try XCTUnwrap(elements(runtime, { $0.kind == .stepSlider }).first)
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.int(6)])
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["toggle privateChats", "toggle groupChats", "toggle channels", "size 6"])
        h.push?(Self.state(groups: true, limit: 6))
        XCTAssertEqual(elements(runtime, { $0.kind == .toggle }).map { $0.style.value != 0 }, [true, true, true])
        XCTAssertTrue(texts(runtime).contains("500 MB"))
    }
}
