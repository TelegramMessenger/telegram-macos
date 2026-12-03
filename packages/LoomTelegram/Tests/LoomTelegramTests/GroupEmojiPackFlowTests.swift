import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GroupEmojiPackFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "installed emoji packs (diceCache.emojies) are listed in order with the applied one checked: testInstalledListAndSearchButton",
        "the caller's selected pack is loaded and shown in the link card with its short name: testDirectRemovalOfInitiallySelectedPack",
        "typing a name looks the pack up (fetching = loading row, none = not-found row, result = the pack row); clearing the text cancels the lookup: testPasteLookupFailureCancellationAndPreview",
        "pasting a t.me/addstickers/ link keeps only the name: testPasteLookupFailureCancellationAndPreview",
        "the link field has the fixed t.me/addstickers/ prefix and 30 editable characters: testPackLinkIsAPrefixedInputWithTheEditableLimit",
        "a pack row opens the pack preview, Remove for the applied pack and Set otherwise: testSetAndRemoveThroughPreview",
        "accepting the preview toggles the applied pack, updates the link text, closes search and reports the pack to the caller (updated): testSetAndRemoveThroughPreview, testSearchEmptyResultsAndSelectionClosesSearch",
        "the remove button clears the pack and the link text: testDirectRemovalOfInitiallySelectedPack",
        "the navigation search button and Cmd+F toggle the search band; other keys pass through: testInstalledListAndSearchButton, testSearchEmptyResultsAndSelectionClosesSearch",
        "a search query loads remote emoji sets (loading, empty, results); an empty query shows the local list: testSearchEmptyResultsAndSelectionClosesSearch",
        "the footer link opens the stickers bot chat: testFooterOpensStickersBot",
    ]

    private static func pack(_ id: String, _ name: String) -> Value {
        .record(["id": .string(id), "title": .string(name), "shortName": .string(name), "count": .int(12), "media": .string("groupEmojiPack:\(id)")])
    }

    private final class Fixture {
        let first = GroupEmojiPackFlowTests.pack("1", "office")
        let second = GroupEmojiPackFlowTests.pack("2", "weekend")
        let remote = GroupEmojiPackFlowTests.pack("3", "party")
        var resolve: ((Value) -> Void)?
        var search: ((Value) -> Void)?
        var preview: LoomCall?
        var previews: [[Value]] = []
        var lookups: [String] = []
        var searches: [String] = []
        var cancelled: [String] = []
        var botOpens = 0
        var passedKeys = 0

        func runtime(selected: Value = .null) throws -> LoomRuntime {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("groupEmojiPack.installed") { [weak self] _, _, update in
                guard let self else { return {} }
                update(.list([self.first, self.second]))
                return {}
            }
            libraries.implementSource("groupEmojiPack.initial") { _, _, update in
                update(selected)
                return {}
            }
            libraries.implementSource("groupEmojiPack.resolve") { [weak self] args, _, update in
                let name = args[0].text
                guard !name.isEmpty else { update(.null); return {} }
                self?.lookups.append(name)
                self?.resolve = update
                update(.record(["shortName": .string(name), "loading": .bool(true)]))
                return { self?.cancelled.append(name) }
            }
            libraries.implementSource("groupEmojiPack.search") { [weak self] args, _, update in
                let query = args[0].text
                guard !query.isEmpty else { update(.null); return {} }
                self?.searches.append(query)
                self?.search = update
                update(.record(["query": .string(query), "loading": .bool(true), "items": .list([])]))
                return { self?.cancelled.append(query) }
            }
            libraries.implement("groupEmojiPack.shortName") { args in
                .string(args[0].text.replacingOccurrences(of: "https://" + args[1].text, with: ""))
            }
            libraries.implementAction("groupEmojiPack.preview") { [weak self] args, call in
                self?.previews.append(args)
                self?.preview = call
            }
            libraries.implementAction("stickerPreview.openBot") { [weak self] _, _ in self?.botOpens += 1 }
            libraries.implementAction("ui.pass") { [weak self] _, _ in self?.passedKeys += 1 }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.groupemojipack.loom"), encoding: .utf8)
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: try Document(data: document.encoded()), lazy: false, libraries: libraries, trust: .app)
            runtime.set("pastePrefix", .string("t.me/addstickers/"))
            runtime.set("applied", selected)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }

        func finishSearch(_ query: String, packs: [Value]) {
            search?(.record(["query": .string(query), "loading": .bool(false), "items": .list(packs)]))
        }

        func finishLookup(_ name: String, pack: Value) {
            resolve?(.record(["shortName": .string(name), "loading": .bool(false), "pack": pack]))
        }
    }

    private func find(_ element: Element, id: String) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.find($0, id: id) }.first
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(find(runtime.root, id: id))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func settle(_ runtime: LoomRuntime) {
        let delivered = expectation(description: "preview result delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    func testSetAndRemoveThroughPreview() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        try tap("2", in: runtime)
        XCTAssertEqual(fixture.previews, [[.string("2"), .bool(false)]])
        XCTAssertEqual(runtime.value(of: "published"), .null)
        try XCTUnwrap(fixture.preview).send("previewApplied", [fixture.second, .bool(false)])
        settle(runtime)
        XCTAssertEqual(runtime.value(of: "input"), .string("weekend"))
        XCTAssertEqual(runtime.value(of: "published"), .record(["id": .string("2")]))

        try tap("currentPack", in: runtime)
        XCTAssertEqual(fixture.previews.last, [.string("2"), .bool(true)])
        try XCTUnwrap(fixture.preview).send("previewApplied", [fixture.second, .bool(true)])
        settle(runtime)
        XCTAssertEqual(runtime.value(of: "published"), .record(["id": .string("")]))
        XCTAssertEqual(runtime.value(of: "input"), .string(""))
        XCTAssertNil(find(runtime.root, id: "currentPack"))
    }

    func testDirectRemovalOfInitiallySelectedPack() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(selected: fixture.remote)
        XCTAssertNotNil(find(runtime.root, id: "3"))
        try tap("removePack", in: runtime)
        XCTAssertEqual(runtime.value(of: "published"), .record(["id": .string("")]))
        XCTAssertNil(find(runtime.root, id: "3"))
        XCTAssertTrue(fixture.previews.isEmpty)
    }

    func testPasteLookupFailureCancellationAndPreview() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        _ = runtime.handle("input", [.string("packLink"), .string("missing")])
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "linkLoading"))
        fixture.finishLookup("missing", pack: .null)
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "linkNotFound"))

        _ = runtime.handle("input", [.string("packLink"), .string("https://t.me/addstickers/party")])
        _ = runtime.flush()
        XCTAssertEqual(fixture.lookups, ["missing", "party"])
        XCTAssertEqual(runtime.value(of: "input"), .string("party"))
        fixture.finishLookup("party", pack: fixture.remote)
        _ = runtime.flush()
        try tap("currentPack", in: runtime)
        XCTAssertEqual(fixture.previews, [[.string("3"), .bool(false)]])
        XCTAssertEqual(runtime.value(of: "published"), .null)

        _ = runtime.handle("input", [.string("packLink"), .string("")])
        _ = runtime.flush()
        XCTAssertEqual(fixture.cancelled, ["missing", "party"])
        XCTAssertNil(find(runtime.root, id: "linkLoading"))
        XCTAssertNil(find(runtime.root, id: "currentPack"))
    }

    func testSearchEmptyResultsAndSelectionClosesSearch() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        _ = runtime.handle("key", [.string("delete")])
        XCTAssertEqual(fixture.passedKeys, 1)
        _ = runtime.handle("key", [.string("search")])
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "packLink"))
        _ = runtime.handle("search", [.string("ducks")])
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root, id: "packLink"))
        XCTAssertNotNil(find(runtime.root, id: "searchLoading"))
        fixture.finishSearch("ducks", packs: [])
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime.root, id: "searchEmpty"))

        _ = runtime.handle("search", [.string("party")])
        _ = runtime.flush()
        fixture.finishSearch("party", packs: [fixture.remote])
        _ = runtime.flush()
        try tap("3", in: runtime)
        XCTAssertEqual(fixture.searches, ["ducks", "party"])
        XCTAssertEqual(fixture.previews, [[.string("3"), .bool(false)]])
        try XCTUnwrap(fixture.preview).send("previewApplied", [fixture.remote, .bool(false)])
        settle(runtime)
        XCTAssertEqual(fixture.cancelled, ["ducks", "party"])
        XCTAssertEqual(runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(runtime.value(of: "published"), .record(["id": .string("3")]))
        XCTAssertNotNil(find(runtime.root, id: "currentPack"))
    }

    func testPackLinkIsAPrefixedInputWithTheEditableLimit() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        runtime.set("prefix", .string("https://t.me/addstickers/"))
        _ = runtime.flush()
        let field = try XCTUnwrap(find(runtime.root, id: "packLink"))
        XCTAssertEqual(field.kind, .textField)
        XCTAssertEqual(field.style.prefix, "https://t.me/addstickers/")
        XCTAssertEqual(field.style.limit, 30)
        _ = runtime.handle("input", [.string("packLink"), .string("party")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "input"), .string("party"))
        XCTAssertEqual(fixture.lookups, ["party"])
    }

    func testInstalledListAndSearchButton() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(selected: fixture.first)
        XCTAssertNotNil(find(runtime.root, id: "1"))
        XCTAssertNotNil(find(runtime.root, id: "2"))
        XCTAssertNotNil(find(runtime.root, id: "currentPack"))
        _ = runtime.handle("rightButton", [])
        _ = runtime.handle("search", [.string("cats")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "searching"), .bool(true))
        XCTAssertEqual(fixture.searches, ["cats"])
        _ = runtime.handle("rightButton", [])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(fixture.cancelled, ["cats"])
        XCTAssertNotNil(find(runtime.root, id: "2"))
    }

    func testFooterOpensStickersBot() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        _ = runtime.handle("link", [.string("stickers")])
        XCTAssertEqual(fixture.botOpens, 1)
    }
}
