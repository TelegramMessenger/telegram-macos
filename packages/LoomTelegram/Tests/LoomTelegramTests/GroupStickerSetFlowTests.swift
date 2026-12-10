import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GroupStickerSetFlowTests: XCTestCase {
    private static func pack(_ id: String, _ name: String, hasFirstItem: Bool? = nil) -> Value {
        .record(["id": .string(id), "title": .string(name), "shortName": .string(name),
                 "count": .int(12), "itemCount": .int(1), "media": .string("groupEmojiPack:\(id)"),
                 "hasFirstItem": hasFirstItem.map(Value.bool) ?? .null])
    }

    private final class Fixture {
        let first = GroupStickerSetFlowTests.pack("1", "cats", hasFirstItem: true)
        let second = GroupStickerSetFlowTests.pack("2", "dogs", hasFirstItem: true)
        let broken = GroupStickerSetFlowTests.pack("4", "empty", hasFirstItem: false)
        let remote = GroupStickerSetFlowTests.pack("3", "party")
        var initial: ((Value) -> Void)?
        var resolve: ((Value) -> Void)?
        var lookups: [String] = []
        var cancelled: [String] = []
        var saves: [[Value]] = []
        var save: LoomCall?
        var done = 0
        var botOpens = 0

        func runtime(installed: [Value]? = nil) throws -> LoomRuntime {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("groupStickerSet.installed") { [weak self] _, _, update in
                guard let self else { return {} }
                update(.list(installed ?? [self.first, self.second, self.broken]))
                return {}
            }
            libraries.implementSource("groupStickerSet.initial") { [weak self] _, _, update in
                self?.initial = update
                return {}
            }
            libraries.implementSource("groupStickerSet.resolve") { [weak self] args, _, update in
                let name = args[0].text
                guard !name.isEmpty else { update(.null); return {} }
                self?.lookups.append(name)
                self?.resolve = update
                update(.record(["shortName": .string(name), "loading": .bool(true), "pack": .null]))
                return { self?.cancelled.append(name) }
            }
            libraries.implement("groupStickerSet.mentionParts") { _ in
                .list([.record(["text": .string("linked ")]), .record(["mention": .string("stickers")])])
            }
            libraries.implement("groupEmojiPack.shortName") { args in
                .string(args[0].text.replacingOccurrences(of: "https://" + args[1].text, with: ""))
            }
            libraries.implementAction("groupStickerSet.save") { [weak self] args, call in
                self?.saves.append(args)
                self?.save = call
            }
            libraries.implementAction("ui.done") { [weak self] _, _ in self?.done += 1 }
            libraries.implementAction("stickerPreview.openBot") { [weak self] _, _ in self?.botOpens += 1 }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.groupstickerset.loom"), encoding: .utf8)
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: try Document(data: document.encoded()), lazy: false, libraries: libraries, trust: .app)
            runtime.set("urlDisplayPrefix", .string("t.me/"))
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }

        func finishLookup(_ name: String, pack: Value) {
            resolve?(.record(["shortName": .string(name), "loading": .bool(false), "pack": pack]))
        }
    }

    private func find(_ element: Element, id: String) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.find($0, id: id) }.first
    }

    private func texts(_ element: Element) -> [String] {
        var result: [String] = []
        if let text = element.style.text as String? { result.append(text) }
        for child in element.children { result += texts(child) }
        return result
    }

    private func settle(_ runtime: LoomRuntime) {
        let delivered = expectation(description: "reply delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    func testMeta() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        XCTAssertEqual(runtime.document.title, "Telegram.GroupStickerSetController")
        XCTAssertEqual(runtime.document.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(runtime.document.meta["doneEnabled"], .string("canSave"))
        XCTAssertEqual(runtime.document.meta["analytics"], .string("peer_info.sticker_set"))
        XCTAssertEqual(runtime.document.meta["ready"], .string("ready"))
        withExtendedLifetime(fixture) {}
    }

    func testInitialPackFillsTheLinkAndIsCheckedAndSaveStaysDisabled() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        XCTAssertEqual(runtime.value(of: "ready"), .bool(false))
        fixture.initial?(.record(["ready": .bool(true), "pack": fixture.second]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "ready"), .bool(true))
        XCTAssertEqual(runtime.value(of: "input"), .string("dogs"))
        XCTAssertNotNil(find(runtime.root, id: "currentPack"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        XCTAssertTrue(texts(runtime.root).contains("linked [@stickers](stickers)"))
        XCTAssertTrue(fixture.lookups.isEmpty)
    }

    func testTypingLooksUpTheSetShowsLoadingNotFoundAndFoundAndEnablesSave() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.initial?(.record(["ready": .bool(true), "pack": .null]))
        _ = runtime.handle("input", [.string("packLink"), .string("missing")])
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "linkLoading"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        fixture.finishLookup("missing", pack: .null)
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "linkNotFound"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))

        _ = runtime.handle("input", [.string("packLink"), .string("https://t.me/addstickers/party")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "input"), .string("party"))
        fixture.finishLookup("party", pack: fixture.remote)
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "currentPack"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))

        _ = runtime.handle("input", [.string("packLink"), .string("")])
        _ = runtime.flush()
        XCTAssertEqual(fixture.cancelled, ["missing", "party"])
        XCTAssertNil(find(runtime.root, id: "currentPack"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
    }

    func testPickingAnInstalledSetSavesItAndCloses() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.initial?(.record(["ready": .bool(true), "pack": fixture.second]))
        _ = runtime.flush()
        _ = runtime.handle("open", [.string("4")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        _ = runtime.handle("open", [.string("1")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "input"), .string("cats"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
        XCTAssertTrue(fixture.lookups.isEmpty)

        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(fixture.saves, [[.string("saved"), .string("1")]])
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        try XCTUnwrap(fixture.save).send("saved", [])
        settle(runtime)
        XCTAssertEqual(fixture.done, 1)
    }

    func testEmptyInstalledListKeepsItsHeaderAndClearLeavesDoneDisabled() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(installed: [])
        fixture.initial?(.record(["ready": .bool(true), "pack": .null]))
        _ = runtime.flush()

        XCTAssertEqual(runtime.document.meta["acceptsFocus"], .bool(false))
        XCTAssertNotNil(find(runtime.root, id: "installedHeader"))
        let clear = try XCTUnwrap(find(runtime.root, id: "clearLink"))
        runtime.perform(action: try XCTUnwrap(clear.style.onTap), on: clear)
        _ = runtime.flush()

        XCTAssertEqual(runtime.value(of: "input"), .string(""))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        XCTAssertTrue(fixture.lookups.isEmpty)
    }

    func testClearButtonRemovesTheInitialSetAndTheFooterOpensTheBot() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.initial?(.record(["ready": .bool(true), "pack": fixture.second]))
        _ = runtime.handle("input", [.string("packLink"), .string("pending")])
        _ = runtime.flush()
        let clear = try XCTUnwrap(find(runtime.root, id: "clearLink"))
        runtime.perform(action: try XCTUnwrap(clear.style.onTap), on: clear)
        _ = runtime.flush()
        fixture.finishLookup("pending", pack: fixture.remote)
        _ = runtime.flush()

        XCTAssertEqual(runtime.value(of: "input"), .string(""))
        XCTAssertNil(find(runtime.root, id: "currentPack"))
        XCTAssertEqual(fixture.cancelled, ["pending"])
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(fixture.saves, [[.string("saved"), .string("")]])
        _ = runtime.handle("link", [.string("stickers")])
        _ = runtime.flush()
        XCTAssertEqual(fixture.botOpens, 1)
    }
}
