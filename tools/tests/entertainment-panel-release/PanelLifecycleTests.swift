import XCTest
import SwiftSignalKit
@testable import PanelLifecycle

private final class FakeScheduler {
    final class Entry {
        let timeout: Double
        let fire: () -> Void
        var cancelled = false
        init(timeout: Double, fire: @escaping () -> Void) {
            self.timeout = timeout
            self.fire = fire
        }
    }
    private(set) var entries: [Entry] = []

    var schedule: EmojiesDataLifecycle.Schedule {
        return { [unowned self] timeout, fire in
            let entry = Entry(timeout: timeout, fire: fire)
            self.entries.append(entry)
            return ActionDisposable {
                entry.cancelled = true
            }
        }
    }

    var pending: [Entry] {
        return entries.filter { !$0.cancelled }
    }

    func firePending() {
        for entry in pending {
            entry.fire()
        }
    }
}

private final class LiveSource<T> {
    private(set) var active = 0
    private(set) var subscriptions = 0
    private(set) var deliveries = 0
    private var subscribers = Bag<(T) -> Void>()
    var value: T {
        didSet {
            for subscriber in subscribers.copyItems() {
                subscriber(value)
            }
        }
    }

    init(_ value: T) {
        self.value = value
    }

    func signal() -> Signal<T, NoError> {
        return Signal { [unowned self] subscriber in
            self.active += 1
            self.subscriptions += 1
            self.deliveries += 1
            subscriber.putNext(self.value)
            let index = self.subscribers.add({ value in
                self.deliveries += 1
                subscriber.putNext(value)
            })
            return ActionDisposable { [unowned self] in
                self.active -= 1
                self.subscribers.remove(index)
            }
        }
    }
}

private struct Featured: Equatable {
    let id: Int
    let unread: Bool
}

private struct Row: Equatable {
    let id: String
    let height: CGFloat
}

private func layout(_ rows: [Row]) -> [(stableId: AnyHashable, minY: CGFloat, maxY: CGFloat)] {
    var y: CGFloat = 0
    return rows.map { row in
        defer { y += row.height }
        return (stableId: AnyHashable(row.id), minY: y, maxY: y + row.height)
    }
}

private final class StickerPanelModel {
    let lifecycle: EmojiesDataLifecycle
    let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
    let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    let featuredSource: LiveSource<[Featured]>
    let packsSource: LiveSource<[Row]>
    private let transitionDisposable = MetaDisposable()

    private(set) var rows: [Row] = []
    private(set) var documentOffset: CGFloat = 0
    private(set) var selectedPack: AnyHashable?
    private(set) var badge: Bool?
    private(set) var releases = 0
    private(set) var rebuilds = 0
    private(set) var appliedTransitions = 0
    private var restore: PanelScrollAnchor?
    var readyFlips = 0

    init(scheduler: FakeScheduler, packs: [Row], featured: [Featured]) {
        self.lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule)
        self.packsSource = LiveSource(packs)
        self.featuredSource = LiveSource(featured)
        let release: () -> Void = { [weak self] in
            self?.release()
        }
        let rebuild: () -> Void = { [weak self] in
            self?.rebuilds += 1
            self?.start()
        }
        self.lifecycle.attach(release: release, rebuild: rebuild)
        self.start()
    }

    deinit {
        transitionDisposable.dispose()
        featured.stop()
        lifecycle.invalidate()
    }

    private func start() {
        featured.start(featuredSource.signal(), onStage: onStage.get())
        let hasUnread = featured.hasUnread
        let signal = combineLatest(packsSource.signal(), featured.items.get()) |> mapToSignal { packs, featured -> Signal<([Row], Bool, Bool), NoError> in
            return hasUnread.get() |> map { (packs, !featured.isEmpty, $0) }
        }
        transitionDisposable.set(signal.start(next: { [weak self] packs, _, hasUnread in
            self?.apply(packs, hasUnread: hasUnread)
        }))
    }

    private func apply(_ packs: [Row], hasUnread: Bool) {
        self.rows = packs
        self.badge = hasUnread
        if let restore = self.restore {
            self.restore = nil
            if let row = layout(rows).first(where: { $0.stableId == restore.stableId }) {
                self.documentOffset = row.minY + restore.offset
            } else {
                self.documentOffset = 0
            }
        }
        self.selectedPack = visibleRows().first(where: { $0.stableId != AnyHashable("whitespace") })?.stableId
        self.appliedTransitions += 1
        self.lifecycle.didApplyTransition()
    }

    private func visibleRows() -> [(stableId: AnyHashable, minY: CGFloat)] {
        return layout(rows).filter { $0.maxY > documentOffset }.map { (stableId: $0.stableId, minY: $0.minY) }
    }

    private func release() {
        let anchor = PanelScrollAnchor.topVisible(rows: visibleRows(), documentOffset: documentOffset, accept: { $0 != AnyHashable("whitespace") })
        transitionDisposable.set(nil)
        featured.stop()
        restore = anchor
        rows = []
        documentOffset = 0
        selectedPack = nil
        badge = nil
        releases += 1
    }

    func appear() {
        onStage.set(true)
        lifecycle.willAppear()
    }

    func disappear() {
        onStage.set(false)
        lifecycle.willDisappear()
    }

    func scroll(to offset: CGFloat) {
        documentOffset = offset
        selectedPack = visibleRows().first(where: { $0.stableId != AnyHashable("whitespace") })?.stableId
    }

    func replacePacks(_ packs: [Row]) {
        packsSource.value = packs
    }
}

private let packs: [Row] = [
    Row(id: "whitespace", height: 46),
    Row(id: "saved", height: 200),
    Row(id: "packA", height: 300),
    Row(id: "packB", height: 300),
    Row(id: "packC", height: 300),
    Row(id: "packD", height: 300),
]

final class StickerPanelReleaseTests: XCTestCase {
    func testReleasedAfterFiveMinutesHidden() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.rows, packs)
        XCTAssertEqual(panel.featuredSource.active, 1)
        XCTAssertEqual(panel.packsSource.active, 1)

        panel.lifecycle.willDisappear()
        XCTAssertEqual(scheduler.pending.count, 1)
        XCTAssertEqual(scheduler.pending.first?.timeout, 300)
        XCTAssertEqual(panel.releases, 0)

        scheduler.firePending()
        XCTAssertEqual(panel.releases, 1)
        XCTAssertTrue(panel.lifecycle.isReleased)
        XCTAssertEqual(panel.rows, [])
        XCTAssertEqual(panel.featuredSource.active, 0)
        XCTAssertEqual(panel.packsSource.active, 0)
        XCTAssertFalse(panel.featured.isStarted)
    }

    func testNoReleaseWhileShown() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
        XCTAssertTrue(scheduler.pending.isEmpty)

        panel.lifecycle.willDisappear()
        let armed = scheduler.pending
        XCTAssertEqual(armed.count, 1)
        panel.lifecycle.willAppear()
        XCTAssertTrue(scheduler.pending.isEmpty)
        armed.first?.fire()
        panel.lifecycle.releaseNow()
        XCTAssertEqual(panel.releases, 0)
        XCTAssertFalse(panel.lifecycle.isReleased)
        XCTAssertEqual(panel.rows, packs)
        XCTAssertEqual(panel.packsSource.active, 1)
    }

    func testRebuildOnShowRestoresScrollAndSelectedPack() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
        panel.scroll(to: 46 + 200 + 300 + 120)
        XCTAssertEqual(panel.selectedPack, AnyHashable("packB"))
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertEqual(panel.rows, [])

        var grown = packs
        grown[1] = Row(id: "saved", height: 260)
        grown.insert(Row(id: "recent", height: 140), at: 2)
        panel.replacePacks(grown)

        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.rebuilds, 1)
        XCTAssertEqual(panel.rows, grown)
        XCTAssertEqual(panel.documentOffset, 46 + 260 + 140 + 300 + 120)
        XCTAssertEqual(panel.selectedPack, AnyHashable("packB"))
        XCTAssertFalse(panel.lifecycle.isRebuilding)
    }

    func testRebuildAtTopStaysAtTop() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.documentOffset, 0)
        XCTAssertEqual(panel.selectedPack, AnyHashable("saved"))
    }

    func testRestoreTargetGoneFallsBackToTop() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
        panel.scroll(to: 46 + 200 + 300 + 10)
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        panel.replacePacks(packs.filter { $0.id != "packB" })
        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.documentOffset, 0)
    }

    func testPrepareOnChatOpenRebuildsOffscreenAndReleasesAgain() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.lifecycle.willAppear()
        panel.scroll(to: 46 + 200 + 50)
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertTrue(panel.lifecycle.isReleased)

        var stageChanges: [Bool] = []
        panel.lifecycle.prepare(onStage: { stageChanges.append($0) })
        XCTAssertEqual(panel.rebuilds, 1)
        XCTAssertFalse(panel.lifecycle.isReleased)
        XCTAssertEqual(panel.rows, packs)
        XCTAssertEqual(panel.documentOffset, 46 + 200 + 50)
        XCTAssertEqual(panel.badge, true)
        XCTAssertEqual(stageChanges, [true, false])
        XCTAssertEqual(scheduler.pending.count, 1)
        XCTAssertEqual(scheduler.pending.first?.timeout, 300)

        scheduler.firePending()
        XCTAssertEqual(panel.releases, 2)
        XCTAssertEqual(panel.packsSource.active, 0)
        XCTAssertEqual(panel.featuredSource.active, 0)
    }

    func testPrepareIsNoOpWhileNotReleased() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
        panel.lifecycle.willDisappear()
        panel.lifecycle.prepare(onStage: { _ in XCTFail() })
        XCTAssertEqual(panel.rebuilds, 0)
        XCTAssertEqual(panel.packsSource.subscriptions, 1)
    }

    func testPanelOwnerIsNotRetainedByLifecycleOrFeatured() {
        let scheduler = FakeScheduler()
        weak var weakPanel: StickerPanelModel?
        var featuredSource: LiveSource<[Featured]>?
        autoreleasepool {
            let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: false)])
            panel.lifecycle.willAppear()
            panel.lifecycle.willDisappear()
            weakPanel = panel
            featuredSource = panel.featuredSource
        }
        XCTAssertNil(weakPanel)
        XCTAssertEqual(featuredSource?.active, 0)
        scheduler.firePending()
    }
}

final class StickerPanelUnreadBadgeTests: XCTestCase {
    func testBadgeFollowsFeaturedWhileShown() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: false)])
        panel.appear()
        XCTAssertEqual(panel.badge, false)
        panel.featuredSource.value = [Featured(id: 1, unread: false), Featured(id: 2, unread: true)]
        XCTAssertEqual(panel.badge, true)
    }

    func testHiddenPanelDropsFeaturedSubscriptionAndKeepsItsSummary() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: false)])
        panel.appear()
        XCTAssertEqual(panel.featuredSource.active, 1)
        panel.disappear()
        XCTAssertEqual(panel.featuredSource.active, 0)
        XCTAssertEqual(panel.badge, false)
        XCTAssertEqual(panel.rows, packs)

        let transitions = panel.appliedTransitions
        panel.featuredSource.value = [Featured(id: 1, unread: false), Featured(id: 2, unread: true)]
        XCTAssertEqual(panel.badge, false)
        XCTAssertEqual(panel.appliedTransitions, transitions)

        panel.appear()
        XCTAssertEqual(panel.featuredSource.active, 1)
        XCTAssertEqual(panel.badge, true)
    }

    func testReshowWithUnchangedFeaturedAppliesNoTransition() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true), Featured(id: 2, unread: false)])
        panel.appear()
        panel.disappear()
        let transitions = panel.appliedTransitions
        panel.appear()
        XCTAssertEqual(panel.featuredSource.active, 1)
        XCTAssertEqual(panel.appliedTransitions, transitions)
    }

    func testOffscreenPrepareLoadsFeaturedOnceAndDropsIt() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.appear()
        panel.disappear()
        scheduler.firePending()
        XCTAssertTrue(panel.lifecycle.isReleased)

        let onStage = panel.onStage
        panel.lifecycle.prepare(onStage: { onStage.set($0) })
        XCTAssertEqual(panel.badge, true)
        XCTAssertEqual(panel.rows, packs)
        XCTAssertEqual(panel.featuredSource.active, 0)
        XCTAssertEqual(panel.featuredSource.subscriptions, 2)
    }

    func testKeepsOnlyTheFirstFeaturedItem() {
        let source = LiveSource<[Featured]>([Featured(id: 1, unread: false), Featured(id: 2, unread: false), Featured(id: 3, unread: true)])
        let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
        featured.start(source.signal(), onStage: .single(true))
        var items: [[Featured]] = []
        var unread: [Bool] = []
        let itemsDisposable = featured.items.get().start(next: { items.append($0) })
        let unreadDisposable = featured.hasUnread.get().start(next: { unread.append($0) })
        XCTAssertEqual(items, [[Featured(id: 1, unread: false)]])
        XCTAssertEqual(unread, [true])
        source.value = []
        XCTAssertEqual(items, [[Featured(id: 1, unread: false)], []])
        XCTAssertEqual(unread, [true, false])
        itemsDisposable.dispose()
        unreadDisposable.dispose()
        featured.stop()
    }

    func testBadgeIsCorrectAfterChangesWhileReleased() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.badge, true)
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertNil(panel.badge)
        XCTAssertEqual(panel.featuredSource.active, 0)

        let deliveries = panel.featuredSource.deliveries
        panel.featuredSource.value = [Featured(id: 1, unread: false)]
        XCTAssertEqual(panel.featuredSource.deliveries, deliveries)

        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.badge, false)
        XCTAssertEqual(panel.featuredSource.active, 1)

        panel.featuredSource.value = [Featured(id: 1, unread: false), Featured(id: 3, unread: true)]
        XCTAssertEqual(panel.badge, true)
    }

    func testOneFeaturedSubscriptionFeedsPipelineAndBadge() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.lifecycle.willAppear()
        XCTAssertEqual(panel.featuredSource.active, 1)
        XCTAssertEqual(panel.featuredSource.subscriptions, 1)
    }

    func testTheFirstLoadStartsEmptyAndReadsFeaturedOnlyAfterTheDelay() {
        let source = LiveSource<[Featured]>([Featured(id: 1, unread: true), Featured(id: 2, unread: false)])
        let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
        let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
        featured.start(source.signal(), onStage: onStage.get(), firstLoadDelay: 0.05, queue: .mainQueue())
        var items: [[Featured]] = []
        var unread: [Bool] = []
        var loadStates: [Bool] = []
        let itemsDisposable = featured.items.get().start(next: { items.append($0) })
        let unreadDisposable = featured.hasUnread.get().start(next: { unread.append($0) })
        let snapshotDisposable = featured.snapshot.get().start(next: { loadStates.append($0.isLoaded) })
        XCTAssertEqual(items, [[]])
        XCTAssertEqual(unread, [false])
        XCTAssertEqual(loadStates, [false])
        XCTAssertEqual(source.active, 0)
        let loaded = expectation(description: "featured")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 2)
        XCTAssertEqual(source.active, 1)
        XCTAssertEqual(items, [[], [Featured(id: 1, unread: true)]])
        XCTAssertEqual(unread, [false, true])
        XCTAssertEqual(loadStates, [false, true])
        onStage.set(false)
        XCTAssertEqual(source.active, 0)
        onStage.set(true)
        XCTAssertEqual(source.active, 1)
        XCTAssertEqual(source.subscriptions, 2)
        XCTAssertEqual(items, [[], [Featured(id: 1, unread: true)]])
        itemsDisposable.dispose()
        unreadDisposable.dispose()
        snapshotDisposable.dispose()
        featured.stop()
    }

    func testAnEmptyFeaturedListEndsThePendingSlot() {
        let source = LiveSource<[Featured]>([])
        let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
        featured.start(source.signal(), onStage: .single(true), firstLoadDelay: 0.05, queue: .mainQueue())
        var snapshots: [Bool] = []
        let disposable = featured.snapshot.get().start(next: { snapshots.append($0.isLoaded) })
        let loaded = expectation(description: "featured")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 2)
        XCTAssertEqual(snapshots, [false, true])
        disposable.dispose()
        featured.stop()
    }

    func testHasUnreadSkipsRepeatedValues() {
        let source = LiveSource<[Featured]>([Featured(id: 1, unread: true)])
        let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
        featured.start(source.signal(), onStage: .single(true))
        var values: [Bool] = []
        let disposable = featured.hasUnread.get().start(next: { values.append($0) })
        source.value = [Featured(id: 1, unread: true), Featured(id: 2, unread: false)]
        source.value = [Featured(id: 2, unread: false)]
        source.value = []
        XCTAssertEqual(values, [true, false])
        disposable.dispose()
        featured.stop()
        XCTAssertEqual(source.active, 0)
    }

    func testStopDropsLastValues() {
        let source = LiveSource<[Featured]>([Featured(id: 1, unread: true)])
        let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
        featured.start(source.signal(), onStage: .single(true))
        featured.stop()
        var received = false
        let disposable = featured.hasUnread.get().start(next: { _ in received = true })
        let items = featured.items.get().start(next: { _ in received = true })
        XCTAssertFalse(received)
        disposable.dispose()
        items.dispose()
    }

    func testDeinitDisposesSource() {
        let source = LiveSource<[Featured]>([Featured(id: 1, unread: true)])
        autoreleasepool {
            let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
            featured.start(source.signal(), onStage: .single(true))
            XCTAssertEqual(source.active, 1)
        }
        XCTAssertEqual(source.active, 0)
    }
}

final class PanelScrollAnchorTests: XCTestCase {
    func testTopReturnsNoAnchor() {
        let rows: [(stableId: AnyHashable, minY: CGFloat)] = [(AnyHashable("a"), 0), (AnyHashable("b"), 100)]
        XCTAssertNil(PanelScrollAnchor.topVisible(rows: rows, documentOffset: 0, accept: { _ in true }))
        XCTAssertNil(PanelScrollAnchor.topVisible(rows: rows, documentOffset: 1, accept: { _ in true }))
    }

    func testSkipsRejectedRowsAndKeepsOffsetIntoAcceptedRow() {
        let rows: [(stableId: AnyHashable, minY: CGFloat)] = [(AnyHashable("spacer"), 100), (AnyHashable("b"), 101), (AnyHashable("c"), 301)]
        let anchor = PanelScrollAnchor.topVisible(rows: rows, documentOffset: 150, accept: { $0 != AnyHashable("spacer") })
        XCTAssertEqual(anchor, PanelScrollAnchor(stableId: AnyHashable("b"), offset: 49))
    }

    func testNoAcceptedRowGivesNoAnchor() {
        let rows: [(stableId: AnyHashable, minY: CGFloat)] = [(AnyHashable("spacer"), 0)]
        XCTAssertNil(PanelScrollAnchor.topVisible(rows: rows, documentOffset: 20, accept: { _ in false }))
    }
}

final class GifPanelPendingRestoreTests: XCTestCase {
    private let anchor = PanelScrollAnchor(stableId: AnyHashable("gif-17"), offset: 12)

    func testWaitsForCurrentContent() {
        let pending = PanelPendingScrollRestore()
        pending.set(anchor)
        XCTAssertNil(pending.take(contentArrived: false, contains: { _ in true }))
        XCTAssertEqual(pending.anchor, anchor)
        XCTAssertEqual(pending.take(contentArrived: true, contains: { _ in true }), anchor)
        XCTAssertNil(pending.anchor)
        XCTAssertNil(pending.take(contentArrived: true, contains: { _ in true }))
    }

    func testMissingRowDropsRestore() {
        let pending = PanelPendingScrollRestore()
        pending.set(anchor)
        XCTAssertNil(pending.take(contentArrived: true, contains: { _ in false }))
        XCTAssertNil(pending.anchor)
    }

    func testTabOrSearchChangeCancels() {
        let pending = PanelPendingScrollRestore()
        pending.set(anchor)
        pending.cancel()
        XCTAssertNil(pending.take(contentArrived: true, contains: { _ in true }))
    }

    func testLaterPagesNeverJumpAfterFirstContent() {
        let pending = PanelPendingScrollRestore()
        pending.set(anchor)
        XCTAssertNil(pending.take(contentArrived: true, contains: { _ in false }))
        XCTAssertNil(pending.take(contentArrived: true, contains: { _ in true }))
    }
}

private let root = entertainmentSourcesPath

private func source(_ name: String) throws -> String {
    return try String(contentsOfFile: root + name, encoding: .utf8)
}

private func slice(_ text: String, from start: String, to end: String) -> String? {
    guard let lower = text.range(of: start), let upper = text.range(of: end, range: lower.upperBound ..< text.endIndex) else {
        return nil
    }
    return String(text[lower.lowerBound ..< upper.lowerBound])
}

private func occurrences(_ text: String, _ needle: String) -> Int {
    return text.components(separatedBy: needle).count - 1
}

final class StickersControllerSourceGuardTests: XCTestCase {
    func testReleaseLeavesReadinessAlone() throws {
        let body = try XCTUnwrap(slice(try source("StickersViewController.swift"), from: "let releaseData: () -> Void", to: "self.dataLifecycle.attach"))
        XCTAssertFalse(body.contains("ready"))
    }

    func testReleaseRecordsPositionBeforePurgingRows() throws {
        let body = try XCTUnwrap(slice(try source("StickersViewController.swift"), from: "let releaseData: () -> Void", to: "self.dataLifecycle.attach"))
        let position = try XCTUnwrap(body.range(of: "self.releasedPosition()"))
        let purge = try XCTUnwrap(body.range(of: "self.genericView.releaseContent()"))
        let store = try XCTUnwrap(body.range(of: "self.position.set(position)"))
        XCTAssertTrue(position.lowerBound < purge.lowerBound)
        XCTAssertTrue(purge.lowerBound < store.lowerBound)
        XCTAssertTrue(body.contains("featuredPacks.stop()"))
        XCTAssertTrue(body.contains("transitionDisposable.set(nil)"))
    }

    func testFeaturedIsSubscribedOnlyByThePipeline() throws {
        let text = try source("StickersViewController.swift")
        XCTAssertEqual(occurrences(text, "viewTracker.featuredStickerPacks()"), 1)
        let start = try XCTUnwrap(slice(text, from: "let startPipeline: () -> Void", to: "let releaseData: () -> Void"))
        XCTAssertTrue(start.contains("featuredPacks.start(context.account.viewTracker.featuredStickerPacks(), onStage: onStage.get(), firstLoadDelay: 1.0, queue: prepareQueue)"))
        let clear = try XCTUnwrap(start.range(of: "prepareQueue.async"))
        let transition = try XCTUnwrap(start.range(of: "transitionDisposable.set(transition.start(next: applyTransition))"))
        XCTAssertTrue(clear.lowerBound < transition.lowerBound)
        XCTAssertTrue(text.contains("let hasUnreadFeatured = featuredPacks.hasUnread"))
        XCTAssertTrue(text.contains("return hasUnreadFeatured.get() |> map {"))
    }

    func testAppearanceDrivesLifecycle() throws {
        let text = try source("StickersViewController.swift")
        let willAppear = try XCTUnwrap(slice(text, from: "public override func viewWillAppear", to: "func releaseDataNow()"))
        XCTAssertTrue(willAppear.contains("dataLifecycle.willAppear()"))
        let willDisappear = try XCTUnwrap(slice(text, from: "public override func viewWillDisappear", to: "public override func viewWillAppear"))
        XCTAssertTrue(willDisappear.contains("dataLifecycle.willDisappear()"))
        XCTAssertTrue(text.contains("self.dataLifecycle.didApplyTransition()"))
    }

    func testRestoreScrollsWithoutAnimation() throws {
        let text = try source("StickersViewController.swift")
        XCTAssertTrue(text.contains("state = .top(id: index.collectionId, innerId: nil, animated: false, focus: .init(focus: false), inset: offset)"))
    }
}

final class GifControllerSourceGuardTests: XCTestCase {
    func testViewDidLoadKeepsHostOnDeinit() throws {
        let body = try XCTUnwrap(slice(try source("GifKeyboardController.swift"), from: "public override func viewDidLoad()", to: "public override func viewDidDisappear"))
        XCTAssertFalse(body.contains("onDeinit"))
    }

    func testReleaseLeavesReadinessAlone() throws {
        let body = try XCTUnwrap(slice(try source("GifKeyboardController.swift"), from: "let releaseData: () -> Void", to: "let startPipeline"))
        XCTAssertFalse(body.contains("ready"))
        let anchor = try XCTUnwrap(body.range(of: "scrollAnchor()"))
        let purge = try XCTUnwrap(body.range(of: "releaseContent()"))
        XCTAssertTrue(anchor.lowerBound < purge.lowerBound)
    }

    func testReleasedStateKeepsTabAndQuery() throws {
        let body = try XCTUnwrap(slice(try source("GifKeyboardController.swift"), from: "func released() -> State", to: "private final class Arguments"))
        XCTAssertTrue(body.contains("state.tab = self.tab"))
        XCTAssertTrue(body.contains("state.hasData = false"))
        XCTAssertTrue(body.contains("Search(request: search.request"))
    }

    func testTransitionWaitsForDataAfterRelease() throws {
        let text = try source("GifKeyboardController.swift")
        XCTAssertTrue(text.contains("|> filter { $0.hasData }"))
        XCTAssertTrue(text.contains("var hasData: Bool = true"))
        XCTAssertTrue(text.contains("self.dataLifecycle.didApplyTransition()"))
    }

    func testAppearanceDrivesLifecycle() throws {
        let text = try source("GifKeyboardController.swift")
        let willAppear = try XCTUnwrap(slice(text, from: "public override func viewWillAppear", to: "public override func viewWillDisappear"))
        XCTAssertTrue(willAppear.contains("dataLifecycle.willAppear()"))
        let willDisappear = try XCTUnwrap(slice(text, from: "public override func viewWillDisappear", to: "func releaseDataNow()"))
        XCTAssertTrue(willDisappear.contains("dataLifecycle.willDisappear()"))
    }
}

final class EntertainmentPrepareSourceGuardTests: XCTestCase {
    func testChatOpenPreparesTheSelectedSection() throws {
        let body = try XCTUnwrap(slice(try source("EntertainmentViewController.swift"), from: "public func prepareForPresentation()", to: "DispatchQueue.main.async"))
        XCTAssertTrue(body.contains("self.prepareReleasedData(of: self.section.selectedSection.controller)"))
    }

    func testShownPanelPreparesTheOtherSections() throws {
        let body = try XCTUnwrap(slice(try source("EntertainmentViewController.swift"), from: "public override func viewDidAppear", to: "window?.set(handler:"))
        XCTAssertTrue(body.contains("prepareHiddenSections()"))
    }

    func testRowsDropTheirLayers() throws {
        XCTAssertTrue(try source("StickerPackPanelRowItem.swift").contains("extension StickerPackPanelRowView: EmojiesPurgeableRowView"))
        XCTAssertTrue(try source("StickerPackItems.swift").contains("extension StickerPackRowView: EmojiesPurgeableRowView"))
        XCTAssertTrue(try source("GifKeyboardTabRowItem.swift").contains("extension GifKeyboardTabRowView: EmojiesPurgeableRowView"))
    }
}

final class HostVisibilityHoldTests: XCTestCase {
    private func makeLifecycle(_ scheduler: FakeScheduler, released: @escaping () -> Void = {}, rebuilt: @escaping () -> Void = {}) -> EmojiesDataLifecycle {
        let lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule)
        lifecycle.attach(release: released, rebuild: rebuilt)
        return lifecycle
    }

    func testHiddenTabIsNotArmedWhileHostIsOnScreen() {
        let scheduler = FakeScheduler()
        var releases = 0
        let lifecycle = makeLifecycle(scheduler, released: { releases += 1 })
        lifecycle.hostWillAppear()
        lifecycle.willAppear()
        lifecycle.willDisappear()
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertFalse(lifecycle.isArmed)

        lifecycle.hostWillDisappear()
        XCTAssertEqual(scheduler.pending.count, 1)
        XCTAssertEqual(scheduler.pending.first?.timeout, 300)
        scheduler.firePending()
        XCTAssertEqual(releases, 1)
    }

    func testSelectedPanelIsArmedWhenTheHostHides() {
        let scheduler = FakeScheduler()
        let lifecycle = makeLifecycle(scheduler)
        lifecycle.hostWillAppear()
        lifecycle.willAppear()
        lifecycle.willDisappear()
        lifecycle.hostWillDisappear()
        XCTAssertTrue(lifecycle.isArmed)
        XCTAssertEqual(scheduler.pending.count, 1)
    }

    func testHostAppearingCancelsAnArmedRelease() {
        let scheduler = FakeScheduler()
        var releases = 0
        let lifecycle = makeLifecycle(scheduler, released: { releases += 1 })
        lifecycle.willDisappear()
        let armed = scheduler.pending
        XCTAssertEqual(armed.count, 1)
        lifecycle.hostWillAppear()
        XCTAssertTrue(scheduler.pending.isEmpty)
        armed.first?.fire()
        lifecycle.releaseNow()
        XCTAssertEqual(releases, 0)
        XCTAssertFalse(lifecycle.isReleased)
    }

    func testPrepareWhileHostIsOnScreenRebuildsWithoutArming() {
        let scheduler = FakeScheduler()
        var rebuilds = 0
        var lifecycle: EmojiesDataLifecycle!
        lifecycle = makeLifecycle(scheduler, rebuilt: {
            rebuilds += 1
            lifecycle.didApplyTransition()
        })
        lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertTrue(lifecycle.isReleased)

        lifecycle.hostWillAppear()
        lifecycle.prepare(onStage: { _ in })
        XCTAssertEqual(rebuilds, 1)
        XCTAssertFalse(lifecycle.isReleased)
        XCTAssertTrue(scheduler.pending.isEmpty)

        lifecycle.hostWillDisappear()
        XCTAssertEqual(scheduler.pending.count, 1)
        lifecycle.invalidate()
    }

    func testHostHidingDoesNotArmAReleasedOrVisiblePanel() {
        let scheduler = FakeScheduler()
        let lifecycle = makeLifecycle(scheduler)
        lifecycle.willAppear()
        lifecycle.hostWillDisappear()
        XCTAssertTrue(scheduler.pending.isEmpty)
        lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertTrue(lifecycle.isReleased)
        lifecycle.hostWillAppear()
        lifecycle.hostWillDisappear()
        XCTAssertTrue(scheduler.pending.isEmpty)
    }
}

final class ShownDataTrimTests: XCTestCase {
    private final class Panel {
        let lifecycle: EmojiesDataLifecycle
        var releases = 0
        var rebuilds = 0
        var stage: [Bool] = []

        final class Clock {
            var value: Double = 0
        }
        let clock = Clock()

        init(_ scheduler: FakeScheduler, trims: Bool = true) {
            let clock = self.clock
            lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule, now: { clock.value })
            lifecycle.attach(release: { [unowned self] in
                self.releases += 1
            }, rebuild: { [unowned self] in
                self.rebuilds += 1
            })
            if trims {
                lifecycle.trimsShownData(onStage: { [unowned self] in
                    self.stage.append($0)
                })
            }
        }

        func show() {
            lifecycle.hostWillAppear()
            lifecycle.willAppear()
            lifecycle.didShowFullData()
        }

        func hide() {
            lifecycle.willDisappear()
            lifecycle.hostWillDisappear()
        }
    }

    func testShownDataIsTrimmedAMinuteAfterTheHostHides() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.show()
        XCTAssertTrue(scheduler.pending.isEmpty)
        panel.hide()
        XCTAssertTrue(panel.lifecycle.isTrimArmed)
        XCTAssertEqual(scheduler.pending.map(\.timeout).sorted(), [60, 300])

        scheduler.pending.first(where: { $0.timeout == 60 })?.fire()
        XCTAssertEqual(panel.releases, 1)
        XCTAssertEqual(panel.rebuilds, 1)
        XCTAssertEqual(panel.stage, [true])
        XCTAssertFalse(panel.lifecycle.isReleased)
        XCTAssertFalse(panel.lifecycle.needsTrim)
        XCTAssertFalse(panel.lifecycle.isTrimArmed)

        panel.lifecycle.didApplyTransition()
        XCTAssertEqual(panel.stage, [true, false])
        XCTAssertEqual(scheduler.pending.map(\.timeout), [300])

        scheduler.firePending()
        XCTAssertEqual(panel.releases, 2)
        XCTAssertTrue(panel.lifecycle.isReleased)
    }

    func testReopeningBeforeTheTrimKeepsTheFullData() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.show()
        panel.hide()
        let armed = scheduler.pending
        panel.show()
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertFalse(panel.lifecycle.isTrimArmed)
        armed.forEach { $0.fire() }
        XCTAssertEqual(panel.releases, 0)
        XCTAssertEqual(panel.rebuilds, 0)
    }

    func testOffscreenPreparedDataIsNotTrimmed() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.lifecycle.hostWillAppear()
        panel.lifecycle.willAppear()
        panel.hide()
        XCTAssertFalse(panel.lifecycle.isTrimArmed)
        XCTAssertEqual(scheduler.pending.map(\.timeout), [300])
    }

    func testTrimmedPanelShownAgainIsTrimmedAgain() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.show()
        panel.hide()
        scheduler.pending.first(where: { $0.timeout == 60 })?.fire()
        panel.lifecycle.didApplyTransition()
        panel.show()
        panel.hide()
        XCTAssertTrue(panel.lifecycle.isTrimArmed)
        scheduler.pending.first(where: { $0.timeout == 60 })?.fire()
        XCTAssertEqual(panel.releases, 2)
        XCTAssertEqual(panel.rebuilds, 2)
    }

    func testShowAfterReleaseRebuildsThenTrims() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.show()
        panel.hide()
        panel.lifecycle.releaseNow()
        XCTAssertTrue(panel.lifecycle.isReleased)
        XCTAssertTrue(scheduler.pending.isEmpty)
        panel.lifecycle.didShowFullData()
        XCTAssertFalse(panel.lifecycle.needsTrim)
        panel.show()
        XCTAssertEqual(panel.rebuilds, 1)
        panel.lifecycle.didApplyTransition()
        XCTAssertTrue(panel.lifecycle.needsTrim)
        panel.hide()
        XCTAssertTrue(panel.lifecycle.isTrimArmed)
    }

    func testTrimKeepsTheOriginalReleaseDeadline() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler)
        panel.show()
        panel.hide()
        panel.clock.value = 60
        scheduler.pending.first(where: { $0.timeout == 60 })?.fire()
        XCTAssertEqual(scheduler.pending.map(\.timeout), [240])
        panel.clock.value = 61
        panel.lifecycle.didApplyTransition()
        XCTAssertEqual(scheduler.pending.map(\.timeout), [239])

        panel.show()
        panel.hide()
        XCTAssertEqual(scheduler.pending.map(\.timeout).sorted(), [60, 300])
    }

    func testRefusedTrimKeepsDataAndTheRelease() {
        let scheduler = FakeScheduler()
        var releases = 0
        var rebuilds = 0
        let lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule)
        lifecycle.attach(release: { releases += 1 }, rebuild: { rebuilds += 1 })
        lifecycle.trimsShownData(onStage: { _ in XCTFail() }, canTrim: { false })
        lifecycle.hostWillAppear()
        lifecycle.willAppear()
        lifecycle.didShowFullData()
        lifecycle.willDisappear()
        lifecycle.hostWillDisappear()
        scheduler.pending.first(where: { $0.timeout == 60 })?.fire()
        XCTAssertEqual(releases, 0)
        XCTAssertEqual(rebuilds, 0)
        XCTAssertFalse(lifecycle.isReleased)
        XCTAssertTrue(lifecycle.isArmed)
        scheduler.pending.first(where: { $0.timeout == 300 })?.fire()
        XCTAssertEqual(releases, 1)
    }

    func testPanelsWithoutTrimKeepTheirData() {
        let scheduler = FakeScheduler()
        let panel = Panel(scheduler, trims: false)
        panel.show()
        panel.hide()
        XCTAssertFalse(panel.lifecycle.isTrimArmed)
        XCTAssertEqual(scheduler.pending.map(\.timeout), [300])
    }

    func testEmojiPanelTrimsOnlyInTheChatPanel() throws {
        let text = try source("EmojiesController.swift")
        XCTAssertTrue(text.contains("if defersFullSet {\n            self.dataLifecycle.trimsShownData(onStage: { value in"))
        let appear = try XCTUnwrap(slice(text, from: "public override func viewDidAppear(_ animated: Bool) {", to: "public override func viewWillDisappear"))
        XCTAssertTrue(appear.contains("dataLifecycle.didShowFullData()"))
    }
}

private final class EmojiPanelModel {
    let lifecycle: EmojiesDataLifecycle
    let pending = PanelPendingScrollRestore()
    let topInset: CGFloat
    var prefix: [Row]
    var full: [Row]
    var prefixAtRebuild: [Row]?
    var firstScreenRows = Int.max
    var pendingPack: String?
    var deferredRebuild = false
    private var rebuildInFlight: (() -> Void)?
    private(set) var rows: [Row] = []
    private(set) var documentOffset: CGFloat
    private(set) var releases = 0
    private(set) var appliedTransitions = 0

    init(scheduler: FakeScheduler, prefix: [Row], full: [Row], topInset: CGFloat = 46) {
        self.prefix = prefix
        self.full = full
        self.topInset = topInset
        self.documentOffset = -topInset
        self.lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule, now: { 0 })
        self.lifecycle.attach(release: { [unowned self] in
            self.release()
        }, rebuild: { [unowned self] in
            let rebuild: () -> Void = { [unowned self] in
                self.rebuildInFlight = nil
                let rows = self.prefixAtRebuild ?? self.prefix
                if self.pending.anchor != nil {
                    self.apply(rows)
                } else {
                    self.apply(Array(rows.prefix(self.firstScreenRows)))
                    if rows.count > self.firstScreenRows {
                        self.apply(rows)
                    }
                }
            }
            if self.deferredRebuild {
                self.rebuildInFlight = rebuild
            } else {
                rebuild()
            }
        })
        self.lifecycle.trimsShownData(onStage: { _ in }, canTrim: { [unowned self] in
            return self.canTrim()
        })
        self.apply(prefix)
    }

    func show() {
        if !lifecycle.isRebuilding {
            pending.cancel()
        }
        lifecycle.hostWillAppear()
        lifecycle.willAppear()
        lifecycle.didShowFullData()
    }

    func finishRebuild() {
        rebuildInFlight?()
    }

    func loadFull() {
        apply(full)
    }

    func hide() {
        lifecycle.willDisappear()
        lifecycle.hostWillDisappear()
    }

    func scroll(toContentTop top: CGFloat) {
        documentOffset = top - topInset
    }

    var contentTop: CGFloat {
        return documentOffset + topInset
    }

    private func anchor() -> PanelScrollAnchor? {
        let visible = layout(rows).filter { $0.maxY > documentOffset && $0.stableId != AnyHashable("whitespace") }
        return PanelScrollAnchor.atContentTop(rows: visible, documentOffset: documentOffset, topInset: topInset)
    }

    private func sections(_ rows: [Row]) -> [PanelPrefixSection] {
        return rows.filter { $0.id != "whitespace" }.map { PanelPrefixSection(rowIds: [AnyHashable($0.id)], count: Int($0.height), isPrefixed: true) }
    }

    private func canTrim() -> Bool {
        let limit = sections(prefix).reduce(0, { $0 + $1.count })
        if let pack = pendingPack, !PanelPrefixSection.keeps(row: AnyHashable(pack), sections: sections(rows), limit: limit) {
            return false
        }
        guard let anchor = anchor() else {
            return true
        }
        return PanelPrefixSection.keeps(row: anchor.stableId, sections: sections(rows), limit: limit)
    }

    private func apply(_ rows: [Row]) {
        self.rows = rows
        appliedTransitions += 1
        let laidOut = layout(rows)
        if let anchor = pending.take(fits: { anchor in
            guard let row = laidOut.first(where: { $0.stableId == anchor.stableId }) else {
                return false
            }
            return anchor.offset < row.maxY - row.minY
        }), let row = laidOut.first(where: { $0.stableId == anchor.stableId }) {
            documentOffset = PanelScrollAnchor.restoredDocumentOffset(rowMinY: row.minY, anchor: anchor, topInset: topInset)
        }
        lifecycle.didApplyTransition()
    }

    private func release() {
        releases += 1
        pending.set(lifecycle.isTrimming ? anchor() : nil)
        rows = []
        documentOffset = -topInset
    }
}

final class EmojiTrimScrollAnchorTests: XCTestCase {
    private let prefix: [Row] = [
        Row(id: "whitespace", height: 46),
        Row(id: "packA", height: 300),
        Row(id: "packB", height: 300),
    ]
    private let full: [Row] = [
        Row(id: "whitespace", height: 46),
        Row(id: "packA", height: 300),
        Row(id: "packB", height: 300),
        Row(id: "packC", height: 300),
        Row(id: "packD", height: 300),
    ]

    private func shownAndScrolled(_ scheduler: FakeScheduler, toContentTop top: CGFloat, configure: (EmojiPanelModel) -> Void = { _ in }) -> EmojiPanelModel {
        let panel = EmojiPanelModel(scheduler: scheduler, prefix: prefix, full: full)
        configure(panel)
        panel.show()
        panel.loadFull()
        panel.scroll(toContentTop: top)
        panel.hide()
        return panel
    }

    private func fire(_ scheduler: FakeScheduler, timeout: Double) {
        scheduler.pending.first(where: { $0.timeout == timeout })?.fire()
    }

    func testAnchorIsMeasuredBelowTheHeaderInset() {
        let rows: [(stableId: AnyHashable, minY: CGFloat, maxY: CGFloat)] = [("packA", 46, 346), ("packB", 346, 646)]
        let anchor = PanelScrollAnchor.atContentTop(rows: rows, documentOffset: 350, topInset: 46)
        XCTAssertEqual(anchor, PanelScrollAnchor(stableId: AnyHashable("packB"), offset: 50))
        XCTAssertEqual(PanelScrollAnchor.restoredDocumentOffset(rowMinY: 346, anchor: anchor!, topInset: 46), 350)
        XCTAssertNil(PanelScrollAnchor.atContentTop(rows: rows, documentOffset: -46, topInset: 46))
        XCTAssertNil(PanelScrollAnchor.atContentTop(rows: rows, documentOffset: -45.5, topInset: 46))
    }

    func testShallowAnchorTrimsAndRestoresOffscreen() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 50)
        let before = panel.documentOffset
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 1)
        XCTAssertEqual(panel.rows, prefix)
        XCTAssertEqual(panel.documentOffset, before)
        XCTAssertNil(panel.pending.anchor)

        panel.show()
        XCTAssertEqual(panel.documentOffset, before)
        panel.loadFull()
        XCTAssertEqual(panel.rows, full)
        XCTAssertEqual(panel.documentOffset, before)
    }

    func testAnchoredRebuildArrivesInOneTransition() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 50)
        panel.firstScreenRows = 2
        let before = panel.documentOffset
        let transitions = panel.appliedTransitions
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.appliedTransitions, transitions + 1)
        XCTAssertEqual(panel.rows, prefix)
        XCTAssertEqual(panel.documentOffset, before)
    }

    func testDeepAnchorSkipsTheTrimAndKeepsData() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 900 + 20)
        let before = panel.documentOffset
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 0)
        XCTAssertFalse(panel.lifecycle.isReleased)
        XCTAssertEqual(panel.rows, full)
        XCTAssertEqual(panel.documentOffset, before)
        XCTAssertNil(panel.pending.anchor)
        XCTAssertEqual(scheduler.pending.map(\.timeout), [300])

        panel.show()
        panel.loadFull()
        XCTAssertEqual(panel.documentOffset, before)
    }

    func testDeepAnchorIsReleasedAfterFiveMinutesAndOpensAtTop() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 900 + 20)
        fire(scheduler, timeout: 60)
        fire(scheduler, timeout: 300)
        XCTAssertTrue(panel.lifecycle.isReleased)
        XCTAssertNil(panel.pending.anchor)
        panel.lifecycle.prepare(onStage: { _ in })
        panel.show()
        panel.loadFull()
        XCTAssertEqual(panel.contentTop, 0)
    }

    func testAnchorInASectionThePrefixCutsSkipsTheTrim() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 150)
        panel.prefix = [Row(id: "whitespace", height: 46), Row(id: "packA", height: 300), Row(id: "packB", height: 100)]
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 0)
        XCTAssertEqual(panel.rows, full)
        XCTAssertEqual(panel.contentTop, 46 + 300 + 150)
    }

    func testPendingPackOutsideThePrefixSkipsTheTrim() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 0, configure: { $0.pendingPack = "packD" })
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 0)
        XCTAssertEqual(panel.rows, full)
    }

    func testPendingPackInsideThePrefixAllowsTheTrim() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 0, configure: { $0.pendingPack = "packB" })
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 1)
        XCTAssertEqual(panel.rows, prefix)
    }

    func testReopenDuringTheOffscreenRebuildKeepsTheAnchor() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 50, configure: { $0.deferredRebuild = true })
        let before = panel.documentOffset
        fire(scheduler, timeout: 60)
        XCTAssertTrue(panel.lifecycle.isRebuilding)
        XCTAssertEqual(panel.rows, [])
        panel.show()
        XCTAssertNotNil(panel.pending.anchor)
        panel.finishRebuild()
        XCTAssertEqual(panel.rows, prefix)
        XCTAssertEqual(panel.documentOffset, before)
        panel.loadFull()
        XCTAssertEqual(panel.documentOffset, before)
    }

    func testMissingAnchorAfterTheTrimOpensAtTopWithoutAJump() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 50)
        panel.prefixAtRebuild = [Row(id: "whitespace", height: 46), Row(id: "packA", height: 300)]
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 1)
        XCTAssertEqual(panel.contentTop, 0)
        XCTAssertNil(panel.pending.anchor)
        panel.show()
        panel.loadFull()
        XCTAssertEqual(panel.contentTop, 0)
    }

    func testFiveMinuteReleaseStillOpensAtTop() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 46 + 300 + 50)
        fire(scheduler, timeout: 300)
        XCTAssertTrue(panel.lifecycle.isReleased)
        XCTAssertNil(panel.pending.anchor)
        panel.lifecycle.prepare(onStage: { _ in })
        XCTAssertEqual(panel.contentTop, 0)
        panel.show()
        panel.loadFull()
        XCTAssertEqual(panel.contentTop, 0)
    }

    func testTrimAtTopSavesNoAnchor() {
        let scheduler = FakeScheduler()
        let panel = shownAndScrolled(scheduler, toContentTop: 0)
        fire(scheduler, timeout: 60)
        XCTAssertEqual(panel.releases, 1)
        XCTAssertNil(panel.pending.anchor)
        XCTAssertEqual(panel.contentTop, 0)
    }

    func testPrefixSectionRule() {
        let sections = [
            PanelPrefixSection(rowIds: ["group"], count: 50, isPrefixed: true),
            PanelPrefixSection(rowIds: ["a", "aa"], count: 1500, isPrefixed: true),
            PanelPrefixSection(rowIds: ["b"], count: 450, isPrefixed: true),
            PanelPrefixSection(rowIds: ["c"], count: 10, isPrefixed: true),
            PanelPrefixSection(rowIds: ["featured"], count: 20, isPrefixed: false),
        ]
        XCTAssertTrue(PanelPrefixSection.keeps(row: "recent", sections: sections, limit: 2000))
        XCTAssertTrue(PanelPrefixSection.keeps(row: "aa", sections: sections, limit: 2000))
        XCTAssertTrue(PanelPrefixSection.keeps(row: "b", sections: sections, limit: 2000))
        XCTAssertFalse(PanelPrefixSection.keeps(row: "c", sections: sections, limit: 2000))
        XCTAssertFalse(PanelPrefixSection.keeps(row: "featured", sections: sections, limit: 100000))
    }

    func testPanelsMeasureAnchorsBelowTheirHeaderInset() throws {
        let emoji = try source("EmojiesController.swift")
        XCTAssertTrue(emoji.contains("return PanelScrollAnchor.atContentTop(rows: rows, documentOffset: self.tableView.documentOffset.y, topInset: self.tableView.contentInsets.top)"))
        let gif = try source("GifKeyboardController.swift")
        XCTAssertTrue(gif.contains("return PanelScrollAnchor.atContentTop(rows: rows, documentOffset: self.tableView.documentOffset.y, topInset: self.tableView.contentInsets.top)"))
        let stickers = try source("StickersViewController.swift")
        XCTAssertTrue(stickers.contains("PanelScrollAnchor.atContentTop(rows: self.genericView.scrollRows(), documentOffset: self.genericView.tableView.documentOffset.y, topInset: self.genericView.tableView.contentInsets.top"))
        for text in [emoji, gif, stickers] {
            XCTAssertFalse(text.contains("PanelScrollAnchor.topVisible("))
        }
    }

    func testEmojiControllerWiring() throws {
        let text = try source("EmojiesController.swift")
        let release = try XCTUnwrap(slice(text, from: "let releaseData: () -> Void = { [weak self] in", to: "let startPipeline: () -> Void"))
        XCTAssertTrue(release.contains("$0.dataLifecycle.isTrimming ? $0.genericView.scrollAnchor() : nil"))
        let saved = try XCTUnwrap(release.range(of: "self.pendingScrollRestore.set(anchor)"))
        let purged = try XCTUnwrap(release.range(of: "self.genericView.releaseContent(state:"))
        XCTAssertTrue(saved.lowerBound < purged.lowerBound)
        XCTAssertTrue(text.contains("self.pendingScrollRestore.take(fits: { view.anchorFits($0) })"))
        XCTAssertTrue(text.contains("onMainQueue: onMain && !restoring, animateEverything: false, grouping: true, makeFirstFast: !restoring)"))
        XCTAssertTrue(text.contains("return PanelPrefixSection.keeps(row: anchor.stableId, sections: sections, limit: emojiPanelPrefixItems)"))
        XCTAssertTrue(text.contains("if let pack = scrollToOnNextAppear.with({ $0 }), !PanelPrefixSection.keeps(row: AnyHashable(InputDataEntryId.custom(_id_section(pack.id.id, \"a\"))), sections: sections, limit: emojiPanelPrefixItems) {"))
        XCTAssertTrue(text.contains("if state.search != nil || state.selectedEmojiCategory != nil {\n                    return false"))
        let appear = try XCTUnwrap(slice(text, from: "public override func viewWillAppear(_ animated: Bool) {", to: "public override func viewDidAppear"))
        XCTAssertTrue(appear.contains("if !dataLifecycle.isRebuilding {\n            pendingScrollRestore.cancel()"))
        let small = try String(contentsOfFile: entertainmentSourcesPath + "../../../DiceCache/Sources/DiceCache/DiceCache.swift")
        XCTAssertTrue(small.contains("open var emojies_small: Signal<ItemCollectionsView, NoError> {\n        return postbox.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 2000)"))
        XCTAssertTrue(text.contains("private let emojiPanelPrefixItems = 2000"))
    }
}

private final class FakeTableScroll {
    private var listeners: [() -> Void] = []
    private var updateScheduled = false
    private(set) var offset: CGFloat = 0

    func addListener(_ f: @escaping () -> Void) {
        listeners.append(f)
    }

    func setOffset(_ value: CGFloat) {
        offset = value
        if updateScheduled {
            return
        }
        updateScheduled = true
        DispatchQueue.main.async {
            self.updateScheduled = false
            for listener in self.listeners {
                listener()
            }
        }
    }
}

private final class StickerActivityModel {
    let lifecycle: EmojiesDataLifecycle
    let table = FakeTableScroll()
    private var suppressed = 0
    private(set) var activities = 0

    init(scheduler: FakeScheduler) {
        lifecycle = EmojiesDataLifecycle(schedule: scheduler.schedule)
        lifecycle.attach(release: {}, rebuild: {})
        table.addListener { [weak self] in
            guard let self, self.lifecycle.isVisible, self.suppressed == 0 else {
                return
            }
            self.activities += 1
        }
    }

    func applyTransition(scrollTo offset: CGFloat) {
        suppressed += 1
        table.setOffset(offset)
        DispatchQueue.main.async { [weak self] in
            self?.suppressed -= 1
        }
    }

    func userScroll(to offset: CGFloat) {
        table.setOffset(offset)
    }
}

final class StickerActivityTests: XCTestCase {
    func testOffscreenScrollSendsNoActivity() {
        let model = StickerActivityModel(scheduler: FakeScheduler())
        model.applyTransition(scrollTo: 300)
        model.userScroll(to: 400)
        spin(0.05)
        XCTAssertEqual(model.activities, 0)
    }

    func testTransitionScrollWhileShownSendsNoActivity() {
        let model = StickerActivityModel(scheduler: FakeScheduler())
        model.lifecycle.willAppear()
        model.applyTransition(scrollTo: 300)
        spin(0.05)
        XCTAssertEqual(model.activities, 0)
        model.userScroll(to: 320)
        spin(0.05)
        XCTAssertEqual(model.activities, 1)
    }

    func testCoalescedUserScrollBeforeTransitionIsCoveredToo() {
        let model = StickerActivityModel(scheduler: FakeScheduler())
        model.lifecycle.willAppear()
        model.userScroll(to: 100)
        model.applyTransition(scrollTo: 300)
        spin(0.05)
        XCTAssertEqual(model.activities, 0)
    }
}

private func spin(_ seconds: Double) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}

final class ActivityAndRestoreSourceGuardTests: XCTestCase {
    func testStickerActivityOnlyFromVisibleNonTransitionScrolls() throws {
        let text = try source("StickersViewController.swift")
        XCTAssertEqual(occurrences(text, "shouldSendActivity(true)"), 1)
        let body = try XCTUnwrap(slice(text, from: "private func scrollDidChange()", to: "private func suppressScrollActivityUntilNextTurn()"))
        XCTAssertTrue(body.contains("guard self.dataLifecycle.isVisible, self.scrollActivitySuppressed == 0 else"))
        XCTAssertTrue(body.contains("self.shouldSendActivity(true)"))
        XCTAssertTrue(text.contains("self?.scrollDidChange()"))
        let resume = try XCTUnwrap(slice(text, from: "private func resumeScrollActivityNextTurn()", to: "private func navigationIndex"))
        XCTAssertTrue(resume.contains("DispatchQueue.main.async"))
        let apply = try XCTUnwrap(slice(text, from: "let applyTransition: ((TableUpdateTransition", to: "let transitionDisposable = self.disposable"))
        let suppress = try XCTUnwrap(apply.range(of: "self.suppressScrollActivityUntilNextTurn()"))
        let merge = try XCTUnwrap(apply.range(of: "self.genericView.tableView.merge(with: transition)"))
        let resumeCall = try XCTUnwrap(apply.range(of: "self.resumeScrollActivityNextTurn()"))
        let center = try XCTUnwrap(apply.range(of: "self.genericView.packsView.scroll(to: .center("))
        XCTAssertTrue(suppress.lowerBound < merge.lowerBound)
        XCTAssertTrue(center.lowerBound < resumeCall.lowerBound)
    }

    func testGifRestoreIsCancelledByScrollUpAndUserScroll() throws {
        let text = try source("GifKeyboardController.swift")
        let scrollup = try XCTUnwrap(slice(text, from: "public override func scrollup", to: "self.makeSearchCommand?(.close)"))
        XCTAssertTrue(scrollup.contains("self.pendingScrollRestore.cancel()"))
        let body = try XCTUnwrap(slice(text, from: "private func scrollDidChange()", to: "public override func viewDidAppear"))
        XCTAssertTrue(body.contains("self.dataLifecycle.isVisible"))
        XCTAssertTrue(body.contains("documentOffset.y != self.restoreGuardOffset"))
        XCTAssertTrue(body.contains("self.pendingScrollRestore.cancel()"))
        let apply = try XCTUnwrap(slice(text, from: "let applyTransition: ((sections:", to: "let transitionDisposable = self.disposable"))
        let restore = try XCTUnwrap(apply.range(of: "self.genericView.restoreScroll(anchor)"))
        let guardOffset = try XCTUnwrap(apply.range(of: "self.restoreGuardOffset = tableView.documentOffset.y"))
        XCTAssertTrue(restore.lowerBound < guardOffset.lowerBound)
    }

    func testGifLoadsMoreOnlyWhileVisible() throws {
        let body = try XCTUnwrap(slice(try source("GifKeyboardController.swift"), from: "genericView.tableView.setScrollHandler", to: "switch position.direction"))
        XCTAssertTrue(body.contains("guard let self, self.dataLifecycle.isVisible else"))
    }

    func testHostVisibilityReachesEveryPanel() throws {
        let text = try source("EntertainmentViewController.swift")
        let willAppear = try XCTUnwrap(slice(text, from: "public override func viewWillAppear", to: "public override func viewWillDisappear"))
        let section = try XCTUnwrap(willAppear.range(of: "section.viewWillAppear(animated)"))
        for name in ["emoji", "stickers", "gifs"] {
            let call = try XCTUnwrap(willAppear.range(of: "\(name).dataHostWillAppear()"))
            XCTAssertTrue(call.lowerBound < section.lowerBound)
        }
        let willDisappear = try XCTUnwrap(slice(text, from: "public override func viewWillDisappear", to: "private func toggleSearch"))
        let sectionHide = try XCTUnwrap(willDisappear.range(of: "section.viewWillDisappear(animated)"))
        for name in ["emoji", "stickers", "gifs"] {
            let call = try XCTUnwrap(willDisappear.range(of: "\(name).dataHostWillDisappear()"))
            XCTAssertTrue(sectionHide.lowerBound < call.lowerBound)
        }
        for file in ["EmojiesController.swift", "StickersViewController.swift", "GifKeyboardController.swift"] {
            let controller = try source(file)
            XCTAssertTrue(controller.contains("dataLifecycle.hostWillAppear()"), file)
            XCTAssertTrue(controller.contains("dataLifecycle.hostWillDisappear()"), file)
        }
    }
}

private final class WindowedEmojiPanelModel {
    let lifecycle: EmojiesDataLifecycle
    let pending = PanelPendingScrollRestore()
    let skeleton: [Row]
    let topInset: CGFloat = 46
    private(set) var rows: [Row] = []
    private(set) var documentOffset: CGFloat
    private(set) var transitions = 0
    private(set) var releases = 0

    init(scheduler: FakeScheduler, skeleton: [Row]) {
        self.skeleton = skeleton
        self.documentOffset = -46
        self.lifecycle = EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace, schedule: scheduler.schedule, now: { 0 })
        self.lifecycle.attach(release: { [unowned self] in
            self.release()
        }, rebuild: { [unowned self] in
            self.apply(self.skeleton)
        })
        self.apply(skeleton)
    }

    func scroll(to offset: CGFloat) {
        self.documentOffset = offset
    }

    func show() {
        let windowedAnchor = self.lifecycle.isReleased ? self.pending.anchor : nil
        if !self.lifecycle.isRebuilding {
            self.pending.cancel()
        }
        if let windowedAnchor {
            self.pending.set(windowedAnchor)
        }
        self.lifecycle.willAppear()
    }

    func hide() {
        self.lifecycle.willDisappear()
    }

    func prepare() {
    }

    private func release() {
        let anchor = PanelScrollAnchor.atContentTop(rows: layout(self.rows), documentOffset: self.documentOffset, topInset: self.topInset)
        self.releases += 1
        self.rows = []
        self.documentOffset = -self.topInset
        self.pending.set(anchor)
    }

    private func apply(_ rows: [Row]) {
        self.rows = rows
        self.transitions += 1
        let frames = layout(rows)
        if let anchor = self.pending.take(fits: { anchor in
            return frames.first(where: { $0.stableId == anchor.stableId }).map { anchor.offset < $0.maxY - $0.minY } ?? false
        }), let row = frames.first(where: { $0.stableId == anchor.stableId }) {
            self.documentOffset = PanelScrollAnchor.restoredDocumentOffset(rowMinY: row.minY, anchor: anchor, topInset: self.topInset)
        }
        self.lifecycle.didApplyTransition()
    }
}

final class WindowedPanelLifecycleTests: XCTestCase {
    private func skeleton() -> [Row] {
        return (0 ..< 120).map { Row(id: "pack\($0)", height: CGFloat(60 + ($0 * 53) % 500)) }
    }

    func testGraceIsShortAndThereIsNoTrim() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.hide()
        XCTAssertEqual(scheduler.pending.map(\.timeout), [EntertainmentWindowedPanels.releaseGrace])
        XCTAssertLessThanOrEqual(EntertainmentWindowedPanels.releaseGrace, 10)
        XCTAssertGreaterThanOrEqual(EntertainmentWindowedPanels.releaseGrace, 5)
        XCTAssertFalse(model.lifecycle.isTrimArmed)
        scheduler.firePending()
        XCTAssertTrue(model.lifecycle.isReleased)
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertFalse(model.lifecycle.isArmed)
    }

    func testReopenWithinTheGraceKeepsRowsAndOffset() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.scroll(to: 5321)
        model.hide()
        model.show()
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertEqual(model.releases, 0)
        XCTAssertEqual(model.documentOffset, 5321)
        XCTAssertEqual(model.rows.count, 120)
    }

    func testReleasedPanelReopensAtItsAnchorInOneTransition() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.scroll(to: 9876)
        model.hide()
        scheduler.firePending()
        XCTAssertEqual(model.releases, 1)
        let before = model.transitions
        model.show()
        XCTAssertEqual(model.transitions, before + 1)
        XCTAssertEqual(model.documentOffset, 9876)
        XCTAssertNil(model.pending.anchor)
    }

    func testReleasedAtTopReopensAtTop() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.hide()
        scheduler.firePending()
        model.show()
        XCTAssertEqual(model.documentOffset, -46)
    }

    func testHiddenTabInsideAVisibleHostIsKept() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.lifecycle.hostWillAppear()
        model.show()
        model.hide()
        XCTAssertTrue(scheduler.pending.isEmpty)
        model.lifecycle.hostWillDisappear()
        XCTAssertEqual(scheduler.pending.map(\.timeout), [EntertainmentWindowedPanels.releaseGrace])
    }

    func testRepeatedOpensLeaveNothingAfterTheLastGrace() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        for index in 0 ..< 6 {
            model.show()
            model.scroll(to: CGFloat(index * 1500))
            model.hide()
            if index % 2 == 0 {
                scheduler.firePending()
            }
        }
        scheduler.firePending()
        XCTAssertTrue(model.lifecycle.isReleased)
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertFalse(model.lifecycle.isArmed)
    }
}

final class WindowedEmojiControllerSourceGuardTests: XCTestCase {
    func testWindowedLifecycleWiring() throws {
        let text = try source("EmojiesController.swift")
        XCTAssertTrue(text.contains("self.dataLifecycle = windowed ? EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace) : EmojiesDataLifecycle()"))
        XCTAssertTrue(text.contains("let defersFullSet = self.defersFullSetUntilShown && !windowed"))
        let prepare = try XCTUnwrap(slice(text, from: "func prepareReleasedData() {", to: "func whenDataRebuilt"))
        XCTAssertTrue(prepare.contains("guard self.isLoaded(), !self.windowed else {"))
        let release = try XCTUnwrap(slice(text, from: "let releaseData: () -> Void = { [weak self] in", to: "let startPipeline: () -> Void"))
        XCTAssertTrue(release.contains("?? self.flatMap { $0.windowed ? $0.genericView.scrollAnchor() : nil }"))
        let reset = try XCTUnwrap(release.range(of: "self.windowStore?.reset()"))
        let saved = try XCTUnwrap(release.range(of: "self.pendingScrollRestore.set(anchor)"))
        XCTAssertTrue(reset.lowerBound < saved.lowerBound)
        let appear = try XCTUnwrap(slice(text, from: "public override func viewWillAppear(_ animated: Bool) {", to: "public override func viewDidAppear"))
        let keep = try XCTUnwrap(appear.range(of: "let windowedAnchor = windowed && dataLifecycle.isReleased ? pendingScrollRestore.anchor : nil"))
        let cancel = try XCTUnwrap(appear.range(of: "pendingScrollRestore.cancel()"))
        let restore = try XCTUnwrap(appear.range(of: "pendingScrollRestore.set(windowedAnchor)"))
        let rebuild = try XCTUnwrap(appear.range(of: "dataLifecycle.willAppear()"))
        XCTAssertTrue(keep.lowerBound < cancel.lowerBound && cancel.lowerBound < restore.lowerBound && restore.lowerBound < rebuild.lowerBound)
        let start = try XCTUnwrap(slice(text, from: "let startPipeline: () -> Void = {", to: "self.dataLifecycle.attach"))
        XCTAssertTrue(start.contains("_ = windowInitialAnchor.swap(windowed ? pendingScrollRestore.anchor.flatMap { emojiPanelPackId($0.stableId) } : nil)"))
    }

    func testWindowedPanelPlansOnlyWhileOnScreen() throws {
        let text = try source("EmojiesController.swift")
        XCTAssertTrue(text.contains("store.isActive = { [weak self] in\n                return self?.genericView.window != nil"))
        let appear = try XCTUnwrap(slice(text, from: "public override func viewDidAppear(_ animated: Bool) {", to: "public override func viewWillDisappear"))
        XCTAssertTrue(appear.contains("updateWindowLayout()"))
    }
}
