import Foundation
import XCTest
@testable import LoomCompiler
import LoomCore
import LoomTelegram

final class TelegramCompletionHintsTests: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }

    private static let order = ["telegram", "store", "ui", "navigate", "account", "format", "text", "time", "motion", "p2d", "g3d", "audio"]

    private func data(_ trust: LoomTrust = .app) -> LoomCompletionData {
        var libraries = LoomTelegramLibraries.registry().libraries.values.sorted { $0.name < $1.name }
        libraries.append(LoomLibrary(name: "telegram", summary: "Telegram reads.", functions: [
            LoomFunction("chats.list", ["folder", "limit"], parameterTypes: ["string", "Int"], optional: 2, kind: .source, access: .user, returnType: "EngineChatList", permission: "chats.read", summary: "Chats."),
            LoomFunction("chats.peers", ["folder"], parameterTypes: ["string"], optional: 1, kind: .source, access: .user, returnType: "[EnginePeer]", summary: "Peers."),
            LoomFunction("stickers.packs", ["namespace"], parameterTypes: ["string"], kind: .source, access: .user, returnType: "[StickerPackCollectionInfo]", summary: "Packs."),
            LoomFunction("stickers.search", ["query", "scope"], parameterTypes: ["string", "string"], kind: .async, access: .user, returnType: "FoundStickerItem", summary: "Search."),
            LoomFunction("themes.list", ["kind"], parameterTypes: ["\"cloud\" | \"local\""], kind: .async, access: .user, returnType: "[TelegramTheme]", summary: "Themes."),
            LoomFunction("messages.page", [], kind: .async, access: .user, returnType: "MediaMessagePage", summary: "Page.")
        ]))
        return LoomCompletionData(prelude: LoomPrelude.telegram, localizationKeys: ["Common.Cancel"], libraries: libraries, trust: trust)
    }

    private func complete(_ marked: String, _ data: LoomCompletionData) -> [LoomCompletionItem] {
        let marker = marked.range(of: "|")!
        let cursor = marked.utf16.distance(from: marked.startIndex, to: marker.lowerBound)
        return LoomCompletion.complete(marked.replacingOccurrences(of: "|", with: ""), cursor: cursor, data: data).items
    }

    private func assertHostOrder(_ names: [String], file: StaticString = #filePath, line: UInt = #line) {
        let ranked = names.filter(Self.order.contains)
        XCTAssertEqual(ranked, Self.order.filter(names.contains), file: file, line: line)
        XCTAssertEqual(Array(names.prefix(ranked.count)), ranked, file: file, line: line)
        let rest = Array(names.dropFirst(ranked.count))
        XCTAssertEqual(rest, rest.sorted(), file: file, line: line)
    }

    func testTheTelegramProfileSuppliesTheCompletionHints() {
        XCTAssertEqual(LoomCompletionData().hints, .telegram)
        XCTAssertEqual(LoomHostTooling.telegram.completion.libraryOrder, Self.order)
        XCTAssertEqual(LoomHostTooling.engine.completion, .engine)
        XCTAssertEqual(LoomCompletionHints.engine.libraryOrder, Self.order.filter { LoomLibraries.standard.libraries[$0] != nil })
    }

    func testImportsAndLibrarySectionsRankTelegramLibrariesFirst() {
        for trust in [LoomTrust.app, .user] {
            let data = data(trust)
            let imports = complete("import |", data).map(\.label)
            XCTAssertEqual(Array(imports.prefix(Self.order.count)), Self.order)
            assertHostOrder(imports)
            let afterStore = complete("import store\nimport |", data).map(\.label)
            XCTAssertEqual(afterStore.last, "store")
            assertHostOrder(Array(afterStore.dropLast()))
            XCTAssertEqual(complete("import t|", data).first?.label, "telegram")

            let sections = LoomCompletion.browserSections(source: "import store\nVStack { Text(\"Hi\") }", data: data, query: "", filter: .libraries)
            var libraries: [String] = []
            for name in sections.compactMap(\.libraryName) where libraries.last != name { libraries.append(name) }
            XCTAssertEqual(libraries.first, "store")
            assertHostOrder(Array(libraries.dropFirst()))
        }
    }

    func testTelegramCallsOfferTheirStringChoices() {
        let data = data()
        let expected: [String: (values: [String], detail: String)] = [
            "telegram.chats.list": (["root", "archive"], "chat folder"),
            "telegram.chats.peers": (["root", "archive"], "chat folder"),
            "telegram.chats.unreadPeerIds": (["root", "archive"], "chat folder"),
            "telegram.stickers.packs": (["stickers", "masks", "emoji"], "sticker namespace"),
            "telegram.stickers.installedItems": (["stickers", "masks", "emoji"], "sticker namespace"),
            "telegram.stickers.archivedPacks": (["stickers", "masks", "emoji"], "sticker namespace"),
            "telegram.stickers.search": (["installed", "remote", "all"], "search scope"),
            "telegram.themes.list": (["cloud", "local"], "kind")
        ]
        for (call, choice) in expected {
            let items = complete("import telegram\nstate c = nil from \(call)(\"|\")", data)
            XCTAssertEqual(Set(items.map(\.label)), Set(choice.values), call)
            XCTAssertEqual(Set(items.map(\.detail)), [choice.detail], call)
        }
        XCTAssertEqual(complete("import telegram\nstate c = nil from telegram.chats.list(\"ar|\")", data).map(\.label), ["archive"])
        XCTAssertTrue(complete("import telegram\nstate c = nil from telegram.messages.page(\"|\")", data).isEmpty)
    }

    func testTelegramReturnTypesDocumentTheirRecordShapes() {
        let data = data()
        func shape(_ group: String, _ label: String) -> String? {
            (complete("import telegram\nButton(\"x\") { let r = await telegram.\(group).| }", data) + complete("import telegram\nstate c = nil from telegram.\(group).|", data))
                .first { $0.label == label }?.doc?.returnShape
        }
        XCTAssertEqual(shape("chats", "list"), "{ items: [ChatRow], hasEarlier: bool, hasLater: bool, isLoading: bool, nextCursor: string? } — ChatRow: { id, peerId, peer, title, lastMessageTimestamp, unreadCount, isUnread, isMuted }")
        XCTAssertEqual(shape("chats", "peers"), "{ id, kind (user|bot|group|channel|community), title, username?, avatars: [Media] }")
        XCTAssertEqual(shape("stickers", "packs"), "{ id, title, name, count } (items: { id, file: Media })")
        XCTAssertEqual(shape("stickers", "search"), "{ kind, id, resourceId?, image?, mimeType?, representations: [{ resourceId, width, height }] }")
        XCTAssertEqual(shape("themes", "list"), "{ id, title, slug, emoticon?, isDefault, installCount, file?, settings: { accentColor, outgoingAccentColor, messageColors, wallpaper } }")
        XCTAssertEqual(shape("messages", "page"), "{ items: [Message], hasEarlier: bool, hasLater: bool, nextCursor: string? }")
    }

    func testTheEngineProfileKeepsCompletionNeutral() {
        var data = data()
        data.hints = .engine
        XCTAssertTrue(complete("import telegram\nstate c = nil from telegram.chats.list(\"|\")", data).isEmpty)
        XCTAssertEqual(Set(complete("import telegram\nButton(\"x\") { let r = await telegram.themes.list(\"|\") }", data).map(\.label)), ["cloud", "local"])
        XCTAssertNil(complete("import telegram\nstate c = nil from telegram.chats.|", data).first { $0.label == "list" }?.doc?.returnShape)
        let imports = complete("import |", data).map(\.label)
        XCTAssertEqual(Array(imports.prefix(7)), LoomCompletionHints.engine.libraryOrder)
    }
}
