import Foundation
import HostedRows
import InAppSettings
import InputDataUI
import Postbox
import TelegramCore
import TelegramMediaResources
import XCTest
import LoomCore
import LoomUI
import ChatHistoryModel
import TelegramTheme
import TelegramUtils
import LoomSignalBridge; import FoundationUtils; import Colors
@testable import ChatUI

final class ChatTopicSeparatorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testDateHoverCounterAndThreadInsets() throws {
        applyMacEnglishStrings()
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))
        func source(_ thread: Int64, _ start: Int32) -> Value {
            ChatLoomDrawnDateHover.cacheSource(for: .peer(peerId: peer, fromId: nil, tags: nil, reactions: nil, threadId: thread, minDate: start, maxDate: 199))
        }
        let original = source(9_007_199_254_740_992, 100), current = source(9_007_199_254_740_993, 100)
        XCTAssertTrue(original != current && current != source(9_007_199_254_740_993, 101) && ChatLoomDrawnDateHover.cacheSource(for: nil) == .null)
        let policy = try XCTUnwrap(ChatLoomDrawnDateHover.makePolicy())
        policy.handle("hover", [.int(1), original, .double(100)])
        policy.handle("probeChecked", [.int(1), original, .double(100.3)])
        policy.handle("reply", [.int(1), original, .int(1), .double(101)])
        policy.handle("hover", [.int(1), current, .double(102)])
        XCTAssertEqual(policy.value(of: "displayed"), .null)
        policy.handle("probeChecked", [.int(1), current, .double(102.3)])
        policy.handle("reply", [.int(1), current, .int(4), .double(103)])
        policy.handle("prepareCounter", [.int(400), .int(62), .bool(false), .record(["dateInset": .int(40), "verticalDateInset": .int(120), "counterGap": .int(6)])])
        guard case let .record(plan)? = policy.value(of: "counterPlan") else { return XCTFail() }
        XCTAssertTrue(plan["width"]?.asDouble == 292 && plan["label"]?.asString == "(4 messages)")

        for state in [MonoforumUIState.horizontal, .vertical, .sidebar] {
            XCTAssertFalse(messageEntries([], monoforumState: state).contains { if case .topThreadInset = $0 { return true }; return false })
        }
        XCTAssertEqual(messageEntries([], addTopThreadInset: 24, monoforumState: .horizontal).compactMap { if case let .topThreadInset(h, _, _) = $0 { return h }; return nil }, [24])
    }
}

extension ChatHistoryMediaModeTests {
    func testDrawnTopicKeepsOnePressTargetAndServiceRowsNeverMountViews() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount(), revisions = LoomLiveRevisions()
        LoomScreenSource.liveDocuments = (revisions, { _, _ in })
        defer { LoomScreenSource.liveDocuments = nil }
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))), context: context, mode: .history)
        var opened: [Int64] = []
        interaction.updateChatLocationThread = { if let id = $0 { opened.append(id) } }
        let frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        func topic(_ title: String, _ id: Int64) throws -> ChatLoomHistoryTopicItem {
            try XCTUnwrap(ChatLoomHistorySeparatorItem.make(frame.size, entry: .topicSeparator(.absoluteLowerBound(), .topic(id, .init(title: title, icon: nil, iconColor: 0, isClosed: false)), .bubble, .init(nil, .init(monoforumState: .horizontal))), interaction: interaction, presentation: theme) as? ChatLoomHistoryTopicItem)
        }
        let item = try topic("Design Review", 17)
        let service = try XCTUnwrap(ChatLoomHistoryServiceItem.make(frame.size, entry: bubbleTestEntry(cardMessage(id: 5, chat: user(context.peerId, name: "Alice"), media: [TelegramMediaAction(action: .historyScreenshot)]), isRead: false),
                                                                    interaction: interaction, presentation: theme, anyAction: true))
        let window = UITestBootstrap.window(size: frame.size, deferred: false)
        window.mount(list.view); defer { window.close() }
        func publish(_ items: [HostedRowItem], width: CGFloat, settled: Bool) {
            list.set(newestFirst: items, animated: false, drawnWidth: .init(points: width, epoch: Int(width), isSettled: settled))
            list.view.updateNow()
        }
        func press(_ row: ChatLoomHistoryTopicItem, _ title: String) -> Bool {
            let shown = list.view.elements(where: { $0.style.accessibilityLabel == title && $0.style.accessibilityRole == "button" })
            list.view.onEmit?("drawnTopic", [.int(list.key(for: row))])
            return shown.count == 1
        }
        for (width, settled) in [(CGFloat(400), true), (300, false), (300, true)] {
            publish([service, item], width: width, settled: settled)
            for row in [service, item] as [HostedRowItem] {
                XCTAssertNotNil(list.drawnRows.registration(for: list.key(for: row)))
            }
            XCTAssertTrue(list.view.subviews.isEmpty && list.view.elements(where: { $0.kind == .media }).isEmpty)
        }
        XCTAssertTrue(press(item, "Design Review") && opened == [17])
        list.hideSeparators([list.key(for: item)])
        list.view.updateNow()
        XCTAssertTrue(!press(item, "Design Review") && opened == [17])
        list.hideSeparators([])
        let handoff = try topic("Handoff", 23)
        publish([handoff], width: 300, settled: true)
        XCTAssertTrue(press(handoff, "Handoff") && opened == [17, 23])
        XCTAssertTrue(list.performDrawnService(.topic, item: handoff) && !list.performDrawnService(.datePill, item: handoff) && opened == [17, 23, 23])
        var edited = list.view.runtime.document
        edited.title = "Edited"
        revisions.publish(id: "chat.history.list.drawn", document: edited)
        let deadline = Date(timeIntervalSinceNow: 5)
        while list.view.runtime.document != edited, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(list.view.runtime.document.title, "Edited")
        XCTAssertNotNil(list.drawnRows.registration(for: list.key(for: handoff)))
        XCTAssertTrue(press(handoff, "Handoff") && opened == [17, 23, 23, 23])
    }
}
