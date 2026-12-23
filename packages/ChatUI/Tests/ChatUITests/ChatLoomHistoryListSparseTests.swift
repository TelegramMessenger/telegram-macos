import AppKit
import ChatCompactRows
import ChatCore
import ChatDrawnRows
import ColorPalette
import HostedRows
import LoomCompiler
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

final class ChatLoomHistoryListSparseTests: XCTestCase {
    private final class StubRowItem: HostedRowItem {
        private let idValue: AnyHashable
        private let heightValue: CGFloat
        init(id: Int, height: CGFloat) { self.idValue = AnyHashable(id); self.heightValue = height; super.init(NSMakeSize(400, height)) }
        override var stableId: AnyHashable { idValue }
        override var height: CGFloat { heightValue }
    }

    fileprivate static func makeAttachedList(_ name: String = "chat.history.list.drawn", theme: LoomTheme = .light, localize: @escaping (String) -> String = { $0 }) throws -> (ChatLoomHistoryList, LoomView, ChatLoomHistoryList.DrawnWidth, TelegramPresentationTheme) {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let document = try Document(data: try LoomScreenBuild.binary(at: directory.appendingPathComponent("Sources/ChatUI/Loom/\(name).loomb"), profile: .telegram), limits: .bundled)
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: false))
        var context = LoomUIContext(theme: theme, localize: localize)
        context.libraries = context.libraries.merged(with: LoomLibraries.rowData(owner))
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])], frame: NSRect(x: 0, y: 0, width: 400, height: 600), trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        view.structuralAnimation = 0
        view.renderMargins = (0, 0)
        let list = ChatLoomHistoryList(attaching: view, presentation: presentation, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached())
        return (list, view, ChatLoomHistoryList.DrawnWidth(points: 400, epoch: 1, isSettled: true), presentation)
    }

    func testEventLogTranslatedLinksAndMixedRowKeys() throws {
        UITestBootstrap.install()
        let sentence = "Nach der Änderung der Gruppenberechtigungen gelten die folgenden Einschränkungen für die nächsten Nachrichten von %2$@ und %1$@ unbegrenzt."
        for theme in [LoomTheme.light, .dark] {
            let (list, view, width, _) = try Self.makeAttachedList("channel.eventlog", theme: theme, localize: { $0 == "EventLog.Service.Demoted1" ? sentence : $0 })
            let window = Window(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            defer { window.contentView = nil }
            let actor: Value = ["id": "8", "title": "Moderator"]
            let member: Value = ["id": "9", "title": "Ana 🐈", "username": "ana"]
            let event: Value = ["id": "123", "kind": "restriction", "flags": 0, "member": member, "actor": actor]
            let post: Value = ["id": "124", "kind": "post", "actor": actor, "hasMessage": true]
            view.runtime.set("data", ["complete": true, "events": [event, post]])
            view.runtime.handle("change", ["data"])
            list.set(newestFirst: [StubRowItem(id: 1, height: 52)], animated: false, drawnWidth: width)
            view.updateNow()
            let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertEqual(view.runtime.lazyIndex(of: .int(list.order[0]), in: rows), 2)
            XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "body-123")).frame.height, 30)
            func elements(_ children: [Any]?) -> [NSAccessibilityElement] {
                (children ?? []).compactMap { $0 as? NSAccessibilityElement }.flatMap { [$0] + elements($0.accessibilityChildren()) }
            }
            let links = elements(view.accessibilityChildren()).filter { $0.accessibilityRole() == .link }
            XCTAssertEqual(links.compactMap { $0.accessibilityLabel() }.suffix(2), ["(@ana)", "Ana 🐈"])
            for _ in 0..<2 { view.runtime.handle("key", ["up"]) }
            XCTAssertEqual(view.runtime.value(of: "focusedLink"), "peer:9")
            let link = try XCTUnwrap(links.last), frame = link.accessibilityFrame()
            let hit = view.accessibilityHitTest(CGPoint(x: frame.midX, y: frame.midY)) as? NSAccessibilityElement
            XCTAssertEqual(hit?.accessibilityLabel(), "Ana 🐈")
            XCTAssertTrue(link.accessibilityPerformPress())
        }
    }

    private func assertPositionsMatchOrder(_ positions: ChatLoomHistoryList.RowPositions, order: [Int], probes: [Int], file: StaticString = #filePath, line: UInt = #line) {
        let expected = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, order.count - 1 - $0.offset) })
        for key in probes { XCTAssertEqual(positions[key], expected[key], "key \(key)", file: file, line: line) }
    }

    func testRowPositionsIncrementalInsertAndRemoveMatchFullRebuild() {
        var order = Array(10 ... 30)
        var positions = ChatLoomHistoryList.RowPositions(order)
        let probes = Array(0 ... 60) + [10_000, 10_001]
        assertPositionsMatchOrder(positions, order: order, probes: probes)

        let appendAt = order.count; order.append(contentsOf: [31, 32])
        XCTAssertTrue(positions.applyInsert(at: appendAt, inserted: order[appendAt ..< appendAt + 2], tail: order[(appendAt + 2)...], total: order.count))
        assertPositionsMatchOrder(positions, order: order, probes: probes)

        let midAt = order.count - 3; order.insert(contentsOf: [33, 34, 35], at: midAt)
        XCTAssertTrue(positions.applyInsert(at: midAt, inserted: order[midAt ..< midAt + 3], tail: order[(midAt + 3)...], total: order.count))
        assertPositionsMatchOrder(positions, order: order, probes: probes)

        let rem = order.count - 5
        XCTAssertTrue(positions.applyRemove(at: rem, removed: order[rem ..< rem + 2], tail: order[(rem + 2)...], total: order.count - 2))
        order.removeSubrange(rem ..< rem + 2)
        assertPositionsMatchOrder(positions, order: order, probes: probes)

        var sparse = [1, 10_000, 20_000]
        var sparsePos = ChatLoomHistoryList.RowPositions(sparse)
        sparse.insert(30_000, at: 2)
        XCTAssertTrue(sparsePos.applyInsert(at: 2, inserted: sparse[2 ..< 3], tail: sparse[3...], total: sparse.count))
        assertPositionsMatchOrder(sparsePos, order: sparse, probes: [1, 10_000, 20_000, 30_000])
        XCTAssertTrue(sparsePos.applyRemove(at: 1, removed: sparse[1 ..< 2], tail: sparse[2...], total: sparse.count - 1))
        sparse.remove(at: 1)
        assertPositionsMatchOrder(sparsePos, order: sparse, probes: [1, 10_000, 20_000, 30_000])

        let belowBase = [5] + order
        XCTAssertFalse(positions.applyInsert(at: 0, inserted: belowBase[0 ..< 1], tail: belowBase[1...], total: belowBase.count))
    }

    func testSparseMutationsThemeSwitchRowViewsAndUserInfoMetrics() throws {
        UITestBootstrap.install()
        let (list, view, width, _) = try Self.makeAttachedList()
        var items: [HostedRowItem] = (0 ..< 210).map { StubRowItem(id: 210 - $0, height: CGFloat(44 + ($0 % 4) * 8)) }
        list.set(newestFirst: items, animated: false, drawnWidth: width)

        func verifySync(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
            let rows = view.runtime.value(of: "rows")?.asList ?? []
            XCTAssertTrue(rows.count == items.count && list.order.count == items.count, label, file: file, line: line)
            for (i, item) in items.enumerated() {
                let idx = items.count - 1 - i
                XCTAssertTrue(list.orderIndex(of: item) == idx && list.item(for: list.order[idx]) === item && LoomTableRow.height(rows[idx]) == ChatLoomHistoryList.height(item), "\(label) \(i)", file: file, line: line)
            }
        }
        verifySync("initial")
        XCTAssertTrue(!list.hasRowViews && list.visibleRowViews.isEmpty && list.rowView(for: items[0]) == nil && list.rowView(for: items[100]) == nil)

        let arrived = StubRowItem(id: 1001, height: 64)
        items.insert(arrived, at: 0)
        list.set(newestFirst: items, animated: false, drawnWidth: width, inserted: [arrived.stableId])
        verifySync("insert signal")
        XCTAssertGreaterThan(LoomTableRow.insertion((view.runtime.value(of: "rows")?.asList ?? []).last!), 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(LoomTableRow.insertion((view.runtime.value(of: "rows")?.asList ?? []).last!), 0)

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
            var lookups = 0
            var t = baseTheme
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
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        let (list, view, width, presentation) = try ChatLoomHistoryListSparseTests.makeAttachedList()
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let peer = user(peerId, name: "Gift")
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)

        let msg1 = makeChatTestMessage(stableId: 101, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 101), timestamp: 1_700_000_000, author: peer, peers: SimpleDictionary([peerId: peer]))
        let serviceCard = ChatCompactServiceCardItem(NSMakeSize(400, 96), entry: .MessageEntry(msg1, msg1.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: presentation, message: msg1, header: nil, channelCommentButton: nil)
        _ = serviceCard.makeSize(400, oldWidth: 0)

        let msg2 = Message(stableId: 102, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 102), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_005, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Fallback outgoing message", attributes: [], media: [], peers: SimpleDictionary([peerId: peer]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let fallback = try XCTUnwrap(ChatHistoryContentFallbackItem.make(NSMakeSize(400, 0), entry: .MessageEntry(msg2, msg2.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: presentation, channelCommentButton: nil, lastResort: true))
        _ = fallback.makeSize(400, oldWidth: 0)

        let items: [HostedRowItem] = [fallback, serviceCard]
        list.set(newestFirst: items, animated: false, drawnWidth: width)
        view.updateNow()
        let rowsBefore = view.runtime.value(of: "rows")?.asList ?? []
        let cardRev = LoomTableRow.identity(rowsBefore[0])?.revision, fallbackRev = LoomTableRow.identity(rowsBefore[1])?.revision

        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        _ = serviceCard.makeSize(800, oldWidth: 400)
        _ = fallback.makeSize(800, oldWidth: 400)
        list.set(newestFirst: items, animated: false, drawnWidth: ChatLoomHistoryList.DrawnWidth(points: 800, epoch: 2, isSettled: true))
        view.updateNow()
        let rowsAfter = view.runtime.value(of: "rows")?.asList ?? []
        XCTAssertNotEqual(LoomTableRow.identity(rowsAfter[0])?.revision, cardRev)
        XCTAssertNotEqual(LoomTableRow.identity(rowsAfter[1])?.revision, fallbackRev)
    }
}
