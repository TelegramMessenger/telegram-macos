import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
@testable import DataUsageUI

final class StorageUsageScreenRecordTests: XCTestCase {
    private func makeRuntime(_ record: Value) throws -> LoomRuntime {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DataUsageUI/Loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("storageUsageScreen.state") { _, _, update in
            update(record)
            return {}
        }
        let source = try String(contentsOf: folder.appendingPathComponent("storage.usage.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomScreenBuild.moduleFiles(root: folder)).encoded())
        let environment = DefaultEnvironment(strings: [
            "StorageUsage.KeepMedia.Exceptions_other": "%d exceptions",
            "StorageUsage.Controller.UsageText": "Telegram uses **%1$@** of the total storage available on this device."
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["viewport": .int(800), "width": .int(600), "otherRevealed": .bool(true)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func render(_ record: Value) throws -> [String: String] {
        let runtime = try makeRuntime(record)
        var rows: [String: String] = [:]
        func texts(_ element: Element) -> [String] {
            let own = element.kind == .text ? [element.style.spans == .null ? element.style.text : LoomSpans.plainText(element.style.spans)] : []
            return own + element.children.flatMap(texts)
        }
        func visit(_ element: Element, order: inout Int) {
            if !element.style.id.isEmpty {
                rows[element.style.id] = texts(element).joined(separator: "|")
                rows["#" + element.style.id] = String(order)
                order += 1
            }
            element.children.forEach { visit($0, order: &order) }
        }
        var order = 0
        visit(runtime.root, order: &order)
        return rows
    }

    private func stateRecord(categories: [(String, Int64)], exceptions: [Value] = []) -> Value {
        let total = categories.reduce(Int64(0)) { $0 + $1.1 }
        return [
            "ready": true, "headerAppearance": 1, "peer": "", "avatar": "", "title": "",
            "cleared": false, "hasStats": true, "total": .int(Int(total)), "allTotal": .int(Int(total)),
            "device": .int(2_000_000_000_000_000),
            "categories": .list(categories.map { ["id": .string($0.0), "bytes": .int(Int($0.1))] }),
            "limit": .int(Int(Int32.max)),
            "keep": ["privateChats": .int(Int(Int32.max)), "groups": .int(Int(Int32.max)), "channels": .int(Int(Int32.max)), "stories": .int(Int(Int32.max))],
            "exceptions": .list(exceptions), "segments": false, "tabs": [], "editing": false,
            "selecting": false, "selectedBytes": -1, "hasMessages": false, "hasPeers": false,
        ]
    }

    func testCategoryRowsKeepTheOrderAndTheBaseSizeLabels() throws {
        let rows = try render(stateRecord(categories: [("photos", 1_099_511_627_776), ("videos", 1_234_567_890_123_456), ("files", 1_073_741_824), ("music", 999_950), ("stickers", 9_950), ("avatars", 1023), ("misc", 999), ("stories", 1)]))
        let ids = ["videos", "photos", "files", "music", "stickers", "other", "avatars", "misc"]
        XCTAssertEqual(ids.compactMap { rows["#category." + $0].flatMap(Int.init) }, ids.compactMap { rows["#category." + $0].flatMap(Int.init) }.sorted())
        XCTAssertNil(rows["category.stories"])
        let labels = ["videos": "1234.6 TB", "photos": "1.1 TB", "files": "1.1 GB", "music": "1000.0 KB", "stickers": "9.9 KB", "other": "2.0 KB", "avatars": "1.0 KB", "misc": "999 B"]
        for (id, label) in labels {
            XCTAssertEqual(rows["category." + id]?.components(separatedBy: "|").last, label, id)
        }
        XCTAssertEqual(rows["clear"]?.components(separatedBy: "|").last, "1235.7 TB")
    }

    func testCategoryRowsAtUnitBoundaries() throws {
        let rows = try render(stateRecord(categories: [("photos", 1_048_575), ("videos", 1_048_576), ("files", 1024), ("music", 1)]))
        XCTAssertEqual(rows["category.photos"]?.components(separatedBy: "|").last, "1.0 MB")
        XCTAssertEqual(rows["category.videos"]?.components(separatedBy: "|").last, "1.0 MB")
        XCTAssertEqual(rows["category.files"]?.components(separatedBy: "|").last, "1.0 KB")
        XCTAssertEqual(rows["category.music"]?.components(separatedBy: "|").last, "1 B")
    }

    func testUsageProgressIsAPassiveRoundedTrackWithTheExistingTiming() throws {
        let runtime = try makeRuntime(stateRecord(categories: [("photos", 1_000_000_000_000_000)]))
        var progress: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == "usageProgress" { progress = element }
        }
        let track = try XCTUnwrap(progress)
        XCTAssertEqual(track.kind, .slider)
        XCTAssertEqual(track.style.value, 0.5)
        XCTAssertEqual(track.style.width, 260)
        XCTAssertEqual(track.style.height, 4)
        XCTAssertEqual(track.style.lineWidth, 4)
        XCTAssertEqual(track.style.linear, .record(["round": .bool(true)]))
        XCTAssertEqual(track.style.tint, .alpha(.token("accent"), 0.8))
        XCTAssertEqual(track.style.background, .alpha(.token("accent"), 0.2))
        XCTAssertEqual(track.style.animation, 0.2)
        XCTAssertEqual(track.style.animationCurve, .timed(.named("linear"), duration: 0.2, delay: 0))
        XCTAssertTrue(track.style.hitThrough)
        XCTAssertEqual(track.style.accessibilityRole, "none")
    }

    func testClearedIndicatorKeepsTheRingAndCheckCentered() throws {
        let runtime = try makeRuntime(stateRecord(categories: []))
        var indicator: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == "cleared" { indicator = element }
        }
        let children = try XCTUnwrap(indicator).children
        let ring = try XCTUnwrap(children.first)
        XCTAssertEqual(ring.style.width, 95)
        XCTAssertEqual(ring.style.height, 95)
        XCTAssertEqual(ring.style.borderWidth, 5)
        XCTAssertEqual(children.last?.style.image, "icon.networkUsage.clearedCheck")
        XCTAssertEqual(children.last?.style.width, 100)
    }

    func testKeepMediaExceptionCounts() throws {
        let none = try render(stateRecord(categories: [("photos", 1_500_000)]))
        for id in ["privateChats", "groups", "channels", "stories"] {
            XCTAssertEqual(none["keep." + id]?.contains("exceptions"), false, id)
        }
        let peers: [Value] = [
            ["user": true, "group": false, "channel": false], ["user": true, "group": false, "channel": false], ["user": true, "group": false, "channel": false],
            ["user": false, "group": true, "channel": false], ["user": false, "group": true, "channel": false],
            ["user": false, "group": false, "channel": true], ["user": false, "group": true, "channel": true],
        ]
        let rows = try render(stateRecord(categories: [("photos", 1_500_000)], exceptions: peers))
        XCTAssertEqual(rows["keep.privateChats"]?.contains("3 exceptions"), true)
        XCTAssertEqual(rows["keep.groups"]?.contains("3 exceptions"), true)
        XCTAssertEqual(rows["keep.channels"]?.contains("2 exceptions"), true)
        XCTAssertEqual(rows["keep.stories"]?.contains("3 exceptions"), true)
        let one = try render(stateRecord(categories: [("photos", 1_500_000)], exceptions: [["user": false, "group": false, "channel": true]]))
        XCTAssertEqual(one["keep.channels"]?.contains("1 exceptions"), true)
        XCTAssertEqual(one["keep.groups"]?.contains("exceptions"), false)
    }
}
