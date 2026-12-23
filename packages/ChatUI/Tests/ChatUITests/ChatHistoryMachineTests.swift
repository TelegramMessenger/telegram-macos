import ChatHistoryModel
import ChatModeTypes
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import XCTest
@testable import ChatUI

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

private struct StoredHistory {
    let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))
    var threads: [Int32: Int64] = [:]
    var holes: [ClosedRange<Int32>] = []
    var readIds: [Int64: Int32] = [:]

    init(_ ids: ClosedRange<Int32>) {
        for id in ids { threads[id] = 0 }
    }

    func index(_ id: Int32) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), timestamp: id)
    }

    func entry(_ id: Int32) -> MessageHistoryEntry {
        let message = makeChatTestMessage(stableId: UInt32(id), id: index(id).id, timestamp: id, flags: [.Incoming], author: nil, text: "\(id)")
        return MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
    }

    func stored(_ location: ChatLocation) -> [Int32] {
        threads.filter { location.threadId == nil || $0.value == location.threadId }.keys.sorted()
    }

    func topic(_ id: Int64) -> ChatLocation {
        .thread(ChatReplyThreadMessage(peerId: peer, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil,
                                       maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: .init(), initialAnchor: .automatic, isNotAvailable: false))
    }

    func window(_ input: ChatHistoryLocationInput) -> ChatHistoryWindow {
        let read = readIds[input.chatLocation.threadId ?? 0]
        let anchor: Int32
        switch input.content {
        case .Initial: anchor = read ?? .max
        case let .InitialSearch(.id(id, _, _), _, _): anchor = id.id
        case let .InitialSearch(.index(index, _, _), _, _): anchor = index.id.id
        case let .Navigation(.message(index), _, _, _), let .Scroll(.message(index), _, _, _, _, _): anchor = index.id.id
        case .Navigation(.lowerBound, _, _, _), .Scroll(.lowerBound, _, _, _, _, _): anchor = 0
        case .Navigation, .Scroll: anchor = .max
        }
        if holes.contains(where: { $0.contains(anchor) }) { return ChatHistoryWindow(holeEarlier: true, holeLater: true, isLoading: true) }
        let below = holes.filter { $0.upperBound < anchor }.map(\.upperBound).max() ?? .min
        let above = holes.filter { $0.lowerBound > anchor }.map(\.lowerBound).min() ?? .max
        let all = stored(input.chatLocation)
        let earlier = all.filter { $0 < anchor }.suffix(input.content.count), later = all.filter { $0 >= anchor }.prefix(input.content.count + 1)
        let kept = Set(input.keptMessageIds.map(\.id))
        let shown = (earlier.filter { $0 > below || kept.contains($0) }) + (later.filter { $0 < above || kept.contains($0) })
        return ChatHistoryWindow(
            messages: shown.map(index), hasEarlier: all.first.map { $0 < (earlier.first ?? anchor) } == true, hasLater: all.last.map { $0 > (later.last ?? anchor) } == true,
            holeEarlier: earlier.first.map { $0 < below } ?? (below > .min), holeLater: later.last.map { $0 > above } ?? (above < .max),
            endsAtNewest: anchor == .max, readIndex: read.map(index)
        )
    }
}

private final class HistoryDriver {
    private struct Subscription {
        let input: ChatHistoryLocationInput
        var serial = 0
        var shown: ChatHistoryWindow?
    }

    var stored: StoredHistory
    var machine: ChatHistoryMachine
    var rows = 12
    var visible: [Int32] = []
    private(set) var lost: [Int32] = []
    private(set) var effects: [ChatHistoryMachine.Effect] = []
    private(set) var frames: [ChatHistoryFrame] = []
    private var request: Subscription?
    private var preload: Subscription?
    private var answers: [ChatHistoryAnswer] = []
    private var edge: (above: MessageIndex, request: Int32)?
    private var inFlight: ChatHistoryFrame?

    init(_ stored: StoredHistory, rules: ChatHistoryMachine.Rules = .init(readsLiveEdge: true)) {
        self.stored = stored
        machine = ChatHistoryMachine(rules: rules)
    }

    var place: ChatHistoryMachine.Place {
        let ends = (oldest: visible.first == shown.first, newest: visible.last == shown.last)
        return .init(visible: visible.map(stored.index), showsOldestRow: ends.oldest, showsNewestRow: ends.newest,
                     followsNewest: ends.newest && frames.last?.answer.window?.hasLater == false)
    }
    var shown: [Int32] { frames.last?.answer.window?.messages.map(\.id.id) ?? [] }
    var loads: [ChatHistoryLocationInput] {
        effects.compactMap { if case let .load(input) = $0 { return input } else { return nil } }
    }
    var hasWork: Bool { !answers.isEmpty || edge != nil || inFlight != nil || machine.isWaitingForFrame }

    func open(_ content: ChatHistoryLocation = .Initial(count: 50, scrollPosition: nil), at location: ChatLocation? = nil, tag: HistoryViewInputTag? = nil) {
        send(.show(content, location ?? .peer(stored.peer), tag: tag))
    }

    func jump(_ target: ChatHistoryMachine.Jump.Target) {
        let scroll: TableScrollState = target == .newest ? .down(true) : target == .oldest ? .up(true) : .center(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: 0)
        send(.jump(.init(target: target, scroll: scroll)))
    }

    func reach(_ edge: ChatHistoryMachine.Edge) {
        scroll(edge == .older ? -shown.count : shown.count)
    }

    func scroll(_ delta: Int) {
        guard let first = visible.first.flatMap(shown.firstIndex(of:)) else { return }
        show(from: first + delta)
        let near = shown.count / 6, start = shown.firstIndex(of: visible[0])!
        let isNear = delta < 0 ? start <= near : shown.count - start - visible.count <= near
        if isNear { send(.scrolled(place, toward: delta < 0 ? .older : .newer)) }
    }

    private func show(from start: Int) {
        let start = max(0, min(start, shown.count - rows))
        visible = Array(shown[start ..< min(shown.count, start + rows)])
    }

    func send(_ event: ChatHistoryMachine.Event) {
        for effect in machine.handle(event) {
            effects.append(effect)
            switch effect {
            case let .load(input):
                answers.removeAll { $0.input.id != preload?.input.id }
                request = subscribe(input)
            case let .preload(input):
                answers.removeAll { $0.input.id == preload?.input.id }
                preload = subscribe(input)
            case .promotePreload:
                answers.removeAll { $0.input.id == request?.input.id }
                (request, preload) = (preload, nil)
            case .cancelPreload:
                answers.removeAll { $0.input.id == preload?.input.id }
                preload = nil
            case let .readLiveEdge(newest, id):
                edge = (newest, id)
            default:
                break
            }
        }
    }

    private func subscribe(_ input: ChatHistoryLocationInput) -> Subscription {
        var subscription = Subscription(input: input)
        publish(&subscription, type: nil)
        return subscription
    }

    private func publish(_ subscription: inout Subscription, type: ViewUpdateType?) {
        let window = stored.window(subscription.input)
        let isFirst = subscription.shown == nil || subscription.shown?.isLoading == true && !window.isLoading
        subscription.serial += 1
        subscription.shown = window
        var answer = ChatHistoryAnswer(input: subscription.input, serial: subscription.serial)
        answer.change = ChatHistoryChange(type: .Generic(type: type ?? .Generic), side: subscription.input.content.side)
        if !window.isLoading {
            answer.window = window
            if case let .InitialSearch(.id(id, _, _), _, _) = subscription.input.content { answer.target = window.messages.first { $0.id == id } }
            if isFirst, type != .FillHole {
                switch subscription.input.content {
                case .Initial, .InitialSearch: answer.change.type = .Initial(fadeIn: false)
                case let .Scroll(index, _, _, position, _, animated):
                    answer.change.type = .Generic(type: .UpdateVisible)
                    answer.change.scroll = .index(index: index, position: position, directionHint: .Up, animated: animated)
                default: answer.change.type = .Generic(type: .UpdateVisible)
                }
            }
        }
        answers.append(answer)
    }

    func change(_ type: ViewUpdateType = .Generic, _ body: (inout StoredHistory) -> Void) {
        body(&stored)
        if var current = request { publish(&current, type: type); request = current }
        if var current = preload { publish(&current, type: type); preload = current }
    }

    func deliver() {
        if let edge {
            self.edge = nil
            let entries = stored.stored(.peer(stored.peer)).filter { stored.index($0) > edge.above }.map(stored.entry)
            return send(.liveEdge(entries, request: edge.request, place))
        }
        guard !answers.isEmpty else { return }
        let answer = answers.removeFirst()
        let inputs = [request?.input.id, preload?.input.id]
        if inputs.contains(answer.input.id) { send(.answered(answer, place)) }
    }

    func present() {
        if let frame = inFlight {
            inFlight = nil
            let followed = place.followsNewest
            frames.append(frame)
            send(.applied(request: frame.answer.input.id))
            settleVisible(frame, followed: followed)
            send(.scrolled(place, toward: nil))
        } else {
            inFlight = machine.frame(timeDifference: 0)
        }
    }

    private func settleVisible(_ frame: ChatHistoryFrame, followed: Bool) {
        guard !shown.isEmpty else { return visible = [] }
        switch frame.change.scroll {
        case let .index(.message(index), _, _, _)?: return show(from: (shown.firstIndex(of: index.id.id) ?? 0) - rows / 2)
        case .scroll(.up)?, .index(.lowerBound, _, _, _)?: return show(from: 0)
        case .scroll?, .index?: return show(from: shown.count)
        default: break
        }
        let kept = visible.filter { stored.threads[$0] != nil && (stored.threads[$0] == frame.answer.input.chatLocation.threadId || frame.answer.input.chatLocation.threadId == nil) }
        if case .Initial = frame.change.type { return show(from: shown.count) }
        guard !followed, let first = kept.first else { return show(from: shown.count) }
        lost += kept.filter { !shown.contains($0) }
        show(from: shown.firstIndex(of: first) ?? 0)
    }

    func settle(file: StaticString = #filePath, line: UInt = #line) {
        var steps = 0
        while hasWork {
            deliver()
            present()
            steps += 1
            if steps > 200 { return XCTFail("The history never settles", file: file, line: line) }
        }
    }
}

final class ChatHistoryMachineTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func opened(_ stored: StoredHistory, rules: ChatHistoryMachine.Rules = .init(readsLiveEdge: true)) -> HistoryDriver {
        let driver = HistoryDriver(stored, rules: rules)
        driver.open()
        driver.settle()
        return driver
    }

    func testOpeningWaitsForInputsAndReportsOneFrame() {
        let driver = HistoryDriver(StoredHistory(1 ... 200))
        driver.machine.expect(\.search)
        driver.open()
        driver.deliver()
        XCTAssertFalse(driver.machine.isWaitingForFrame)
        driver.machine.set(\.search, .init("", []))
        driver.settle()
        XCTAssertEqual(driver.frames.count, 1)
        XCTAssertEqual(driver.shown, Array(151 ... 200))
        XCTAssertEqual(driver.loads.count, 1)
        guard case .Initial? = driver.frames.first?.change.type else { return XCTFail() }
    }

    func testUnchangedInputsAskForNoFrame() {
        let driver = opened(StoredHistory(1 ... 200))
        driver.machine.set(\.search, .init("", []))
        driver.machine.set(\.style, driver.machine.inputs.style)
        driver.machine.set(overlay: .init())
        XCTAssertFalse(driver.machine.isWaitingForFrame)
        let revision = driver.frames.last?.inputsRevision
        driver.machine.set(overlay: .init(mediaRevealed: [driver.stored.index(5).id]))
        driver.settle()
        XCTAssertEqual(driver.frames.count, 2)
        XCTAssertEqual(driver.frames.last?.inputsRevision, revision)
    }

    func testPagingLoadsOncePerEdgeAndKeepsTheVisibleMessage() {
        let driver = opened(StoredHistory(1 ... 400))
        driver.reach(.older)
        driver.reach(.older)
        XCTAssertEqual(driver.loads.count, 2)
        driver.deliver()
        driver.reach(.older)
        XCTAssertEqual(driver.loads.count, 2)
        driver.settle()
        XCTAssertEqual(driver.lost, [])
        XCTAssertEqual(driver.shown.first, 261)
        XCTAssertEqual(driver.frames.last?.change.side, .upper)
        driver.reach(.newer)
        XCTAssertEqual(driver.loads.count, 3)
        driver.settle()
        XCTAssertEqual(driver.shown.last, 400)
        driver.reach(.newer)
        driver.settle()
        driver.reach(.newer)
        driver.settle()
        let count = driver.loads.count
        driver.reach(.newer)
        XCTAssertEqual(driver.loads.count, count)
    }

    func testJumpWithinTheWindowNeedsNoLoad() {
        let driver = opened(StoredHistory(1 ... 400))
        driver.jump(.message(driver.stored.index(380).id))
        XCTAssertEqual(driver.effects.last, .finishJump(landed: true))
        driver.settle()
        XCTAssertTrue(driver.visible.contains(380))
        driver.jump(.newest)
        XCTAssertEqual(driver.effects.last, .finishJump(landed: true))
        XCTAssertEqual(driver.loads.count, 1)
        XCTAssertNil(driver.machine.preload)
    }

    func testJumpAcrossAGapWaitsForTheFillAndKeepsTheOldRowsMeanwhile() {
        var stored = StoredHistory(1 ... 400)
        stored.holes = [80 ... 160]
        let driver = opened(stored)
        let target = stored.index(120)
        driver.jump(.message(target.id))
        driver.settle()
        XCTAssertEqual(driver.shown, Array(351 ... 400))
        XCTAssertNotNil(driver.machine.preload)
        driver.change(.FillHole) { $0.holes = [] }
        driver.settle()
        XCTAssertNil(driver.machine.preload)
        XCTAssertTrue(driver.visible.contains(120))
        XCTAssertEqual(driver.shown, Array(90 ... 150))
        XCTAssertEqual(driver.effects.filter { $0 == .finishJump(landed: true) }.count, 1)
        driver.reach(.newer)
        driver.settle()
        XCTAssertTrue(driver.shown.contains(150) && driver.shown.contains(240))
    }

    func testJumpToAMissingMessageLeavesTheHistoryAlone() {
        let driver = opened(StoredHistory(1 ... 200))
        driver.change { $0.threads[40] = nil }
        driver.settle()
        let shown = driver.shown
        driver.jump(.message(driver.stored.index(40).id))
        driver.settle()
        XCTAssertEqual(driver.effects.suffix(2), [.cancelPreload, .finishJump(landed: false)])
        XCTAssertEqual(driver.shown, shown)
        XCTAssertEqual(driver.loads.count, 1)
    }

    func testJumpToAGapKeepsTheRequestedMessageWhilePreloading() {
        var stored = StoredHistory(1 ... 400)
        stored.holes = [80 ... 160]
        let driver = opened(stored)
        let target = stored.index(120)
        driver.jump(.messageAt(target))
        driver.settle()
        let preloads = driver.effects.compactMap { effect -> ChatHistoryLocationInput? in
            if case let .preload(input) = effect { return input } else { return nil }
        }
        XCTAssertEqual(preloads.last?.keptMessageIds, [target.id])
        driver.change(.FillHole) { $0.holes = [] }
        driver.settle()
        XCTAssertNil(driver.machine.preload)
        XCTAssertTrue(driver.visible.contains(120))
        XCTAssertEqual(driver.effects.filter { $0 == .finishJump(landed: true) }.count, 1)
    }

    func testOnlyTheLastJumpLands() {
        let driver = opened(StoredHistory(1 ... 900))
        driver.jump(.message(driver.stored.index(100).id))
        driver.jump(.message(driver.stored.index(500).id))
        driver.settle()
        XCTAssertTrue(driver.visible.contains(500))
        XCTAssertEqual(driver.effects.filter { $0 == .finishJump(landed: true) }.count, 1)
        driver.jump(.message(driver.stored.index(100).id))
        driver.send(.cancelJump)
        driver.settle()
        XCTAssertTrue(driver.visible.contains(500))
        driver.jump(.newest)
        driver.settle()
        XCTAssertEqual(driver.shown.last, 900)
    }

    func testTopicSwitchDropsTheOldTopicsAnswersJumpAndReadIndex() {
        var stored = StoredHistory(1 ... 300)
        for id in stored.threads.keys { stored.threads[id] = Int64(id % 2 + 1) }
        stored.readIds = [1: 280, 2: 291]
        let driver = HistoryDriver(stored)
        driver.open(at: stored.topic(1))
        driver.settle()
        XCTAssertEqual(driver.frames.last?.readIndex, stored.index(280))
        driver.jump(.message(stored.index(20).id))
        driver.change { $0.threads[301] = 2 }
        driver.open(at: stored.topic(2))
        XCTAssertEqual(driver.effects.suffix(4).dropLast(), [.cancelPreload, .leaveMessage, .leaveTopic])
        XCTAssertEqual(driver.machine.unread, .awaiting)
        driver.machine.set(\.threadRead, stored.index(250).id)
        XCTAssertFalse(driver.machine.isWaitingForFrame)
        driver.settle()
        XCTAssertTrue(driver.shown.allSatisfy { $0 % 2 == 1 } && driver.shown.last == 301)
        XCTAssertEqual(driver.frames.last?.readIndex, stored.index(291))
        XCTAssertFalse(driver.effects.contains(.finishJump(landed: true)))
        driver.open(tag: .tag(.pinned))
        XCTAssertTrue(driver.effects.suffix(3).contains(.leaveTopic))
    }

    func testChangingOnlyTheTagKeepsTheTopic() {
        let driver = opened(StoredHistory(1 ... 200))
        driver.open(tag: .tag(.photo))
        driver.machine.set(\.discussionRead, driver.stored.index(150).id)
        XCTAssertFalse(driver.machine.isWaitingForFrame)
        XCTAssertEqual(driver.effects.suffix(2).first, .leaveMessage)
        XCTAssertNotEqual(driver.machine.unread, .awaiting)
        driver.settle()
        XCTAssertEqual(driver.machine.request?.tag, .tag(.photo))
    }

    func testUnreadAnchorIsFoundOnceAndSurvivesLaterLoading() {
        var stored = StoredHistory(1 ... 200)
        stored.readIds = [0: 180]
        let driver = opened(stored, rules: .init(scrollsToUnread: true))
        XCTAssertEqual(driver.frames.last?.readIndex, stored.index(180))
        XCTAssertEqual(driver.effects.filter { $0 == .scrollToUnread }.count, 1)
        driver.change { $0.readIds = [0: 200] }
        driver.settle()
        driver.change { $0.holes = [1 ... 400] }
        driver.settle()
        XCTAssertEqual(driver.frames.last?.readIndex, stored.index(180))
        driver.send(.unreadAnchor(stored.index(190)))
        driver.settle()
        XCTAssertEqual(driver.frames.last?.readIndex, stored.index(190))
        stored.readIds = [0: 200]
        XCTAssertNil(opened(stored).frames.last?.readIndex)
    }

    func testEditsAndDeletesWhileScrolledNeverLoadAgain() {
        let driver = opened(StoredHistory(1 ... 400))
        driver.reach(.older)
        driver.settle()
        driver.visible = Array(295 ... 306)
        let loads = driver.loads.count, frames = driver.frames.count
        driver.change { $0.threads[301] = nil }
        driver.change { $0.threads[299] = nil }
        driver.change { $0.threads[401] = 0 }
        driver.deliver(); driver.deliver(); driver.deliver()
        driver.settle()
        XCTAssertEqual(driver.loads.count, loads)
        XCTAssertEqual(driver.frames.count, frames + 1)
        XCTAssertNil(driver.frames.last?.change.scroll)
        XCTAssertTrue(driver.visible.contains(300) && driver.lost.isEmpty)
        XCTAssertFalse(driver.shown.contains(301) || driver.shown.contains(299))
    }

    func testFilledHoleReloadsAroundTheVisibleMessage() {
        var stored = StoredHistory(1 ... 400)
        for id in 340 ... 359 as ClosedRange<Int32> { stored.threads[id] = nil }
        stored.holes = [340 ... 359]
        let driver = opened(stored)
        XCTAssertEqual(driver.shown, Array(360 ... 400))
        driver.visible = Array(362 ... 373)
        driver.change(.FillHole) { stored in
            stored.holes = []
            for id in 340 ... 359 as ClosedRange<Int32> { stored.threads[id] = 0 }
        }
        driver.settle()
        XCTAssertEqual(driver.loads.last?.content, .Navigation(index: .message(stored.index(368)), anchorIndex: .message(stored.index(368)), count: 30, side: .upper))
        XCTAssertTrue(driver.shown.contains(359) && driver.lost.isEmpty)
        XCTAssertEqual(driver.visible, Array(362 ... 373))
    }

    func testALateEdgeReportNeverUnloadsAJumpsTarget() {
        let driver = opened(StoredHistory(1 ... 400))
        driver.reach(.older)
        driver.settle()
        driver.visible = Array(389 ... 400)
        driver.jump(.message(driver.stored.index(300).id))
        driver.send(.scrolled(driver.place, toward: .newer))
        driver.settle()
        XCTAssertTrue(driver.visible.contains(300) && driver.shown.contains(300))
        XCTAssertEqual(driver.loads.count, 2)
    }

    func testArrivingMessagesNeverUnloadTheRowsBeingRead() {
        let driver = HistoryDriver(StoredHistory(1 ... 30))
        driver.open(.Initial(count: 30, scrollPosition: nil))
        driver.settle()
        driver.visible = Array(1 ... 12)
        for id in 31 ... 45 as ClosedRange<Int32> {
            driver.change { $0.threads[id] = 0 }
            driver.settle()
        }
        XCTAssertEqual(driver.visible, Array(1 ... 12))
        XCTAssertEqual(driver.lost, [])
        XCTAssertEqual(driver.loads.count, 2)
    }

    func testATallWindowLoadsUntilItIsFull() {
        let driver = HistoryDriver(StoredHistory(1 ... 400))
        driver.rows = 60
        driver.open(.Initial(count: 30, scrollPosition: nil))
        driver.settle()
        XCTAssertEqual(driver.visible, Array(341 ... 400))
        XCTAssertEqual(driver.loads.count, 2)
    }

    func testMessagesBeyondAGapStayVisibleAtTheNewestEdge() {
        let driver = opened(StoredHistory(1 ... 200))
        driver.change(.FillHole) { stored in
            stored.holes = [201 ... 220]
            for id in 221 ... 225 as ClosedRange<Int32> { stored.threads[id] = 0 }
        }
        driver.settle()
        XCTAssertEqual(driver.frames.last?.heldBack.map(\.index.id.id), Array(221 ... 225))
        XCTAssertEqual(driver.shown.last, 200)
        driver.change(.FillHole) { stored in
            stored.holes = []
            for id in 201 ... 220 as ClosedRange<Int32> { stored.threads[id] = 0 }
        }
        driver.settle()
        XCTAssertEqual(driver.frames.last?.heldBack.count, 0)
        XCTAssertEqual(driver.shown.last, 225)
    }

    func testContentsWithTheirOwnMessagesNeverPageThroughStorage() {
        let driver = opened(StoredHistory(1 ... 100), rules: .init(isCustom: true))
        driver.reach(.older)
        XCTAssertEqual(driver.effects.last, .loadMoreContents)
        driver.reach(.newer)
        driver.change(.FillHole) { $0.threads[101] = 0 }
        driver.settle()
        XCTAssertEqual(driver.loads.count, 1)
        XCTAssertEqual(driver.shown.last, 101)
        driver.jump(.message(driver.stored.index(52).id))
        XCTAssertEqual(driver.effects.last, .finishJump(landed: true))
    }

    func testAHiddenFloorNeverPagesIntoTheHiddenPast() {
        let driver = opened(StoredHistory(1 ... 900), rules: .init(hidesHistory: true))
        XCTAssertNil(driver.frames.last?.readIndex)
        driver.reach(.older)
        XCTAssertEqual(driver.loads.count, 1)
        driver.jump(.oldest)
        XCTAssertEqual(driver.effects.last, .finishJump(landed: true))
        XCTAssertNil(driver.machine.preload)
    }

    func testRandomSessionsAlwaysSettleAndKeepTheirPlace() {
        for seed in 1 ... 150 as ClosedRange<UInt64> {
            var random = SeededGenerator(state: seed)
            var stored = StoredHistory(1 ... 600)
            for id in stored.threads.keys { stored.threads[id] = Int64(id % 3 + 1) }
            if Bool.random(using: &random) { stored.holes = [200 ... 260] }
            if Bool.random(using: &random) { stored.readIds = [0: Int32.random(in: 300 ... 600, using: &random)] }
            let driver = opened(stored)
            driver.rows = [6, 14, 50].randomElement(using: &random)!
            var jumps = 0
            for _ in 0 ..< 60 {
                switch Int.random(in: 0 ..< 13, using: &random) {
                case 0: driver.scroll(-Int.random(in: 1 ... (driver.hasWork ? 3 : 40), using: &random))
                case 1: driver.scroll(Int.random(in: 1 ... (driver.hasWork ? 3 : 40), using: &random))
                case 2:
                    jumps += 1
                    driver.jump(.message(driver.stored.index(Int32.random(in: 1 ... 640, using: &random)).id))
                case 3:
                    jumps += 1
                    driver.jump(Bool.random(using: &random) ? .newest : .oldest)
                case 4: driver.change { stored in stored.threads[(stored.threads.keys.max() ?? 0) + 1] = 1 }
                case 5: driver.change { $0.threads[Int32.random(in: 1 ... 600, using: &random)] = nil }
                case 6: driver.change(.FillHole) { $0.holes = [] }
                case 7 where Int.random(in: 0 ..< 4, using: &random) == 0:
                    driver.open(at: Bool.random(using: &random) ? stored.topic(Int64.random(in: 1 ... 3, using: &random)) : nil)
                case 8, 9, 10: driver.deliver()
                default: driver.present()
                }
            }
            driver.change(.FillHole) { $0.holes = [] }
            driver.settle()
            XCTAssertNil(driver.machine.preload, "seed \(seed)")
            let finished = driver.effects.filter { if case .finishJump = $0 { return true } else { return $0 == .cancelPreload } }.count
            XCTAssertGreaterThanOrEqual(finished, jumps, "seed \(seed)")
            guard let request = driver.machine.request, !driver.visible.isEmpty else { return XCTFail("seed \(seed)") }
            XCTAssertEqual(driver.shown, driver.stored.window(request).messages.map(\.id.id), "seed \(seed)")
            driver.change(.FillHole) { _ in }
            driver.settle()
            XCTAssertEqual(driver.lost, [], "seed \(seed)")
            let all = driver.stored.stored(request.chatLocation)
            for edge in [ChatHistoryMachine.Edge.older, .newer] {
                for _ in 0 ..< 20 where (edge == .older ? driver.shown.first : driver.shown.last) != (edge == .older ? all.first : all.last) {
                    let before = driver.loads.count
                    driver.reach(edge)
                    XCTAssertLessThanOrEqual(driver.loads.count, before + 1, "seed \(seed)")
                    driver.settle()
                }
                XCTAssertEqual(edge == .older ? driver.shown.first : driver.shown.last, edge == .older ? all.first : all.last, "seed \(seed)")
            }
        }
    }
}
