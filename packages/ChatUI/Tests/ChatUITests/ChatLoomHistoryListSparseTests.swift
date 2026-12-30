import ChatCore
import ColorPalette
import Foundation
import HostedRows
import InputDataUI
import LoomTelegram
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings
import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

final class ChatLoomHistoryListSparseTests: XCTestCase {
    final class StubRowItem: HostedRowItem {
        private let idValue: AnyHashable, heightValue: CGFloat
        init(id: Int, height: CGFloat) { self.idValue = AnyHashable(id); self.heightValue = height; super.init(NSMakeSize(400, height)) }
        override var stableId: AnyHashable { idValue }
        override var height: CGFloat { heightValue }
    }

    static func makeAttachedList(_ name: String = "chat.history.list.drawn", theme: LoomTheme = .light, localize: @escaping (String) -> String = { $0 }) throws -> (ChatLoomHistoryList, LoomView, ChatLoomHistoryList.DrawnWidth, TelegramPresentationTheme) {
        let document = try LoomScreenSource.bundled(id: name, bundle: ChatUIResources.bundle).bundledDocument()
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: false))
        var context = LoomUIContext(theme: theme, localize: localize)
        context.libraries = LoomLibraries(LoomTelegramLibraries.declarations).merged(with: LoomLibraries.rowData(owner))
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])], frame: NSRect(x: 0, y: 0, width: 400, height: 600), trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        view.structuralAnimation = 0
        view.renderMargins = (0, 0)
        let list = ChatLoomHistoryList(attaching: view, presentation: presentation, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached())
        return (list, view, ChatLoomHistoryList.DrawnWidth(points: 400, epoch: 1, isSettled: true), presentation)
    }

    static func openEventLog(theme: LoomTheme) throws -> (ChatLoomHistoryList, LoomView) {
        let sentence = "Nach der Änderung der Gruppenberechtigungen gelten die folgenden Einschränkungen für die nächsten Nachrichten von %2$@ und %1$@ unbegrenzt."
        let (list, view, width, _) = try makeAttachedList("channel.eventlog", theme: theme, localize: { $0 == "EventLog.Service.Demoted1" ? sentence : $0 })
        let actor: Value = ["id": "8", "title": "Moderator"]
        let member: Value = ["id": "9", "title": "Ana 🐈", "username": "ana"]
        let event: Value = ["id": "123", "kind": "restriction", "flags": 0, "member": member, "actor": actor]
        let post: Value = ["id": "124", "kind": "post", "actor": actor, "hasMessage": true]
        view.runtime.set("data", ["complete": true, "events": [event, post]])
        view.runtime.handle("change", ["data"])
        list.set(newestFirst: [StubRowItem(id: 1, height: 52)], animated: false, drawnWidth: width)
        view.updateNow()
        return (list, view)
    }

    func testEventLogMixesItsRowsWithMessagesAndWalksItsLinks() throws {
        UITestBootstrap.install()
        for theme in [LoomTheme.light, .dark] {
            let (list, view) = try Self.openEventLog(theme: theme)
            let row = try XCTUnwrap(view.renderedRows().first { $0.key == .int(list.order[0]) })
            XCTAssertEqual(row.index, 2)
            XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "body-123")).frame.height, 30)
            for _ in 0..<2 { view.runtime.handle("key", ["up"]) }
            XCTAssertEqual(view.runtime.value(of: "focusedLink"), "peer:9")
        }
    }

    private func assertPositionsMatchOrder(_ positions: ChatLoomHistoryList.RowPositions, _ order: [Int], line: UInt) {
        let expected = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, order.count - 1 - $0.offset) })
        for key in Array(0 ... 60) + [10_000, 10_001, 20_000, 30_000] { XCTAssertEqual(positions[key], expected[key], "key \(key)", line: line) }
    }

    private func insert(_ new: [Int], at i: Int, _ positions: inout ChatLoomHistoryList.RowPositions, _ order: inout [Int], line: UInt = #line) {
        order.insert(contentsOf: new, at: i)
        XCTAssertTrue(positions.applyInsert(at: i, inserted: order[i ..< i + new.count], tail: order[(i + new.count)...], total: order.count), line: line)
        assertPositionsMatchOrder(positions, order, line: line)
    }

    private func remove(_ count: Int, at i: Int, _ positions: inout ChatLoomHistoryList.RowPositions, _ order: inout [Int], line: UInt = #line) {
        XCTAssertTrue(positions.applyRemove(at: i, removed: order[i ..< i + count], tail: order[(i + count)...], total: order.count - count), line: line)
        order.removeSubrange(i ..< i + count)
        assertPositionsMatchOrder(positions, order, line: line)
    }

    func testRowPositionsIncrementalInsertAndRemoveMatchFullRebuild() {
        var order = Array(10 ... 30), positions = ChatLoomHistoryList.RowPositions(order)
        assertPositionsMatchOrder(positions, order, line: #line)
        insert([31, 32], at: order.count, &positions, &order)
        insert([33, 34, 35], at: order.count - 3, &positions, &order)
        remove(2, at: order.count - 5, &positions, &order)
        XCTAssertFalse(positions.applyInsert(at: 0, inserted: [5], tail: order[...], total: order.count + 1))
        var sparse = [1, 10_000, 20_000], sparsePositions = ChatLoomHistoryList.RowPositions(sparse)
        insert([30_000], at: 2, &sparsePositions, &sparse)
        remove(1, at: 1, &sparsePositions, &sparse)
    }

    private func rows(_ view: LoomView) -> [Value] { view.runtime.value(of: "rows")?.asList ?? [] }

    func testARowThatThePageRefusedComesBackAndTheNextMessageFindsItsPlace() throws {
        UITestBootstrap.install()
        let (list, view, width, _) = try Self.makeAttachedList()
        var items: [HostedRowItem] = [StubRowItem(id: 1, height: 44)]
        list.set(newestFirst: items, animated: false, drawnWidth: width)
        for id in 2 ... 3 {
            items.insert(StubRowItem(id: id, height: 44), at: 0)
            list.set(newestFirst: items, animated: false, drawnWidth: width, inserted: [items[0].stableId])
            view.runtime.set("rows", .list(rows(view).dropLast()))
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            XCTAssertEqual([list.rows.count, rows(view).count], [items.count, items.count])
        }
    }

    func testSparseMutationsThemeSwitchRowViewsAndUserInfoMetrics() throws {
        UITestBootstrap.install()
        let (list, view, width, _) = try Self.makeAttachedList()
        var items: [HostedRowItem] = (0 ..< 210).map { StubRowItem(id: 210 - $0, height: CGFloat(44 + ($0 % 4) * 8)) }
        list.set(newestFirst: items, animated: false, drawnWidth: width)

        func verifySync(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
            let rows = rows(view)
            XCTAssertTrue(rows.count == items.count && list.order.count == items.count, label, file: file, line: line)
            for (idx, item) in items.reversed().enumerated() {
                XCTAssertTrue(list.orderIndex(of: item) == idx && list.item(for: list.order[idx]) === item && LoomTableRow.height(rows[idx]) == ChatLoomHistoryList.height(item), "\(label) \(idx)", file: file, line: line)
            }
        }
        verifySync("initial")
        XCTAssertTrue(view.subviews.isEmpty)

        items.insert(StubRowItem(id: 1001, height: 64), at: 0)
        list.set(newestFirst: items, animated: false, drawnWidth: width, inserted: [items[0].stableId])
        verifySync("insert signal")
        XCTAssertGreaterThan(LoomTableRow.insertion(rows(view).last!), 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(LoomTableRow.insertion(rows(view).last!), 0)

        items.insert(StubRowItem(id: 1002, height: 72), at: 1); list.set(newestFirst: items, animated: false, drawnWidth: width); verifySync("head=1 insert")
        items[0] = StubRowItem(id: 1001, height: 96); list.set(newestFirst: items, animated: false, drawnWidth: width); verifySync("edit")
        items.remove(at: 1); list.set(newestFirst: items, animated: false, drawnWidth: width); verifySync("head=1 delete")
        items[0] = StubRowItem(id: 1001, height: 52); items.removeSubrange(2 ..< 5); list.set(newestFirst: items, animated: false, drawnWidth: width); verifySync("multi delete+edit")
        items.remove(at: 0); list.set(newestFirst: items, animated: false, drawnWidth: width); verifySync("head=0 delete")
        let rev = list.lastDrawnRevision
        list.reload(items: [items[0], items[1], items[2]])
        XCTAssertEqual(list.lastDrawnRevision, rev + 1)
        verifySync("batched reload")

        for (palette, baseTheme) in [(darkPalette, LoomTheme.dark), (dayClassicPalette, LoomTheme.light)] {
            var lookups = 0, t = baseTheme
            t.images = { _ in lookups += 1; return nil }
            view.theme = t
            list.updateAttachedReference(generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper()))
            lookups = 0
            _ = view.theme.images?("missing.probe.image")
            XCTAssertEqual(lookups, 1)
        }

        guard case var .record(metrics) = ChatHistoryMetrics.current.userInfo else { return XCTFail("Missing card metrics") }
        metrics["userInfoCardWidth"] = .int(120)
        let plan = ChatLoomHistoryUserInfoItem.plan("measure", [.record(["title": .string("Alex"), "country": .string("UK"), "code": .string("GB"), "groups": .int(0), "hidden": .int(0)]), .record(metrics)])
        guard case let .record(row)? = plan["rows"]?.asList?.first, case let .record(name)? = row["name"],
              case let .record(value)? = row["value"], case let .record(footer)? = plan["footer"] else { return XCTFail("Missing attributes") }
        let nameH = try XCTUnwrap(name["h"]?.asFiniteDouble), valueH = try XCTUnwrap(value["h"]?.asFiniteDouble), footerH = try XCTUnwrap(footer["h"]?.asFiniteDouble)
        XCTAssertTrue(nameH > valueH && valueH > 0 && footerH > 0)
        let expected = row.dimension("y") + CGFloat(max(nameH, valueH)) + metrics.dimension("userInfoAttributeSpacing")
        XCTAssertEqual(footer.dimension("y"), expected, accuracy: 0.01)
        XCTAssertEqual(plan.dimension("height"), expected + CGFloat(footerH) + metrics.dimension("userInfoRowFooterSpace"))
    }
}

extension ChatHistoryMediaModeTests {
    func testARefusedTextRowShowsTheFallbackUntilItCanBeDrawn() throws {
        try cardContext { _, peer, interaction in
            let (list, view, width, presentation) = try ChatLoomHistoryListSparseTests.makeAttachedList()
            let entry = bubbleTestEntry(plainTextMessage(chat: peer, text: "Hello"))
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 400, height: 0), entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil))
            _ = item.makeSize(400, oldWidth: 0)
            func shown(_ width: ChatLoomHistoryList.DrawnWidth) -> HostedRowItem? {
                list.set(newestFirst: [item], animated: false, drawnWidth: width)
                view.updateNow()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                return list.lastList.first
            }
            interaction.isMemberTagPreview = true
            XCTAssertTrue(shown(width) is ChatHistoryContentFallbackItem)
            interaction.isMemberTagPreview = false
            _ = item.makeSize(500, oldWidth: 400)
            XCTAssertTrue(shown(.init(points: 500, epoch: 2, isSettled: true)) === item)
        }
    }

    func testServiceCardAndContentFallbackRowsRepublishOnWidthResize() throws {
        let (list, view, width, presentation) = try ChatLoomHistoryListSparseTests.makeAttachedList()
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let peer = user(peerId, name: "Gift")
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)

        let msg1 = makeChatTestMessage(stableId: 101, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 101), timestamp: 1_700_000_000, author: peer, peers: EngineSimpleDictionary([peerId: peer]))
        let serviceCard = ChatCompactServiceCardItem(NSMakeSize(400, 96), entry: .MessageEntry(msg1, msg1.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: presentation, message: msg1, header: nil, channelCommentButton: nil)

        let msg2 = EngineRawMessage(stableId: 102, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 102), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_005, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Fallback outgoing message", attributes: [], media: [], peers: EngineSimpleDictionary([peerId: peer]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let fallback = try XCTUnwrap(ChatHistoryContentFallbackItem.make(NSMakeSize(400, 0), entry: .MessageEntry(msg2, msg2.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: presentation, channelCommentButton: nil, lastResort: true))

        let items: [HostedRowItem] = [fallback, serviceCard]
        for item in items { _ = item.makeSize(400, oldWidth: 0) }
        list.set(newestFirst: items, animated: false, drawnWidth: width)
        view.updateNow()
        func revisions() -> [Int?] { (view.runtime.value(of: "rows")?.asList ?? []).map { LoomTableRow.identity($0)?.revision } }
        let before = revisions()

        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        for item in items { _ = item.makeSize(800, oldWidth: 400) }
        list.set(newestFirst: items, animated: false, drawnWidth: ChatLoomHistoryList.DrawnWidth(points: 800, epoch: 2, isSettled: true))
        view.updateNow()
        for (new, old) in zip(revisions(), before) { XCTAssertNotEqual(new, old) }
    }
}
