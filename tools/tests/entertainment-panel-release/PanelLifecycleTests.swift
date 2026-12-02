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

private final class StickerPanelModel {
    let lifecycle: EmojiesDataLifecycle
    let featured = PanelFeaturedPacks<Featured>(isUnread: { $0.unread }, id: { AnyHashable($0.id) })
    let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    let featuredSource: LiveSource<[Featured]>
    let packsSource: LiveSource<[Row]>
    private let transitionDisposable = MetaDisposable()

    private(set) var rows: [Row] = []
    private(set) var badge: Bool?
    private(set) var releases = 0
    private(set) var rebuilds = 0
    private(set) var appliedTransitions = 0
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
        self.appliedTransitions += 1
        self.lifecycle.didApplyTransition()
    }

    private func release() {
        transitionDisposable.set(nil)
        featured.stop()
        rows = []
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

    func testRebuildOnShowRestoresRows() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [])
        panel.lifecycle.willAppear()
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
        XCTAssertFalse(panel.lifecycle.isRebuilding)
    }

    func testPrepareOnChatOpenRebuildsOffscreenAndReleasesAgain() {
        let scheduler = FakeScheduler()
        let panel = StickerPanelModel(scheduler: scheduler, packs: packs, featured: [Featured(id: 1, unread: true)])
        panel.lifecycle.willAppear()
        panel.lifecycle.willDisappear()
        scheduler.firePending()
        XCTAssertTrue(panel.lifecycle.isReleased)

        var stageChanges: [Bool] = []
        panel.lifecycle.prepare(onStage: { stageChanges.append($0) })
        XCTAssertEqual(panel.rebuilds, 1)
        XCTAssertFalse(panel.lifecycle.isReleased)
        XCTAssertEqual(panel.rows, packs)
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

final class ReactionPanelPackOrderTests: XCTestCase {
    func testPublishesInstalledOrderBeforeStartingFeaturedAndStopsWhenHidden() {
        let installed = ValuePromise<[Int]>(ignoreRepeated: true)
        let featured = LiveSource<[Int]>([40, 41, 42])
        let onStage = ValuePromise(true, ignoreRepeated: true)
        var tabOrders: [[Int]] = []
        var featuredSubscriptionsAtPublication: [Int] = []
        let disposable = EmojiesDataLifecycle.installedBeforeFeatured(
            installed.get(), featured: featured.signal(), emptyFeatured: [], onStage: onStage.get()
        ).start(next: { installed, featuredIds in
            tabOrders.append(installed + featuredIds)
            featuredSubscriptionsAtPublication.append(featured.subscriptions)
        })
        defer { disposable.dispose() }

        XCTAssertTrue(tabOrders.isEmpty)
        XCTAssertEqual(featured.active, 0)
        installed.set(Array(0..<9))
        XCTAssertEqual(tabOrders, [Array(0..<9), Array(0..<9) + [40, 41, 42]])
        XCTAssertEqual(featuredSubscriptionsAtPublication, [0, 1])

        onStage.set(false)
        XCTAssertEqual(featured.active, 0)
        featured.value = [43]
        XCTAssertEqual(tabOrders.count, 2)
        onStage.set(true)
        XCTAssertEqual(featured.active, 1)
        XCTAssertEqual(tabOrders.last, Array(0..<9) + [43])
    }

    func testClosingBeforeTheInstalledReadFinishesDoesNotStartFeatured() {
        let installed = ValuePromise<[Int]>(ignoreRepeated: true)
        let featured = LiveSource<[Int]>([40, 41, 42])
        var published = false
        let disposable = EmojiesDataLifecycle.installedBeforeFeatured(
            installed.get(), featured: featured.signal(), emptyFeatured: [], onStage: .single(true)
        ).start(next: { _, _ in published = true })

        disposable.dispose()
        installed.set(Array(0..<9))
        XCTAssertFalse(published)
        XCTAssertEqual(featured.subscriptions, 0)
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

final class GifControllerSourceGuardTests: XCTestCase {
    func testReleaseAttachesLifecycleAndClearsSession() throws {
        let library = try source("GifPanelLoomLibrary.swift")
        let released = try XCTUnwrap(slice(library, from: "libraries.implementSource(\"gifPanel.released\")", to: "libraries.implementAction(\"gifPanel.visibility\")"))
        XCTAssertTrue(released.contains("session.lifecycle.attach"))
        XCTAssertTrue(released.contains("session?.release()"))
        XCTAssertTrue(released.contains("update(.bool(true))"))
        XCTAssertTrue(released.contains("update(.bool(false))"))
        XCTAssertTrue(released.contains("session?.lifecycle.didApplyTransition()"))
    }

    func testReleasedStateKeepsTabAndQuery() throws {
        let loom = try source("Loom/entertainment.gifs.loom")
        let body = try XCTUnwrap(slice(loom, from: "else if name == \"released\"", to: "on queryChanged"))
        XCTAssertTrue(body.contains("live = false"))
        XCTAssertTrue(body.contains("feeds = [:]"))
        XCTAssertTrue(body.contains("gifPanel.cancel(\"\")"))
        XCTAssertTrue(body.contains("search = [\"query\": search.query, \"items\": [], \"next\": nil, \"loading\": true]"))
        XCTAssertTrue(body.contains("live = true"))
        XCTAssertTrue(body.contains("emit(\"loadContent\")"))
    }

    func testAppearanceDrivesLifecycle() throws {
        let library = try source("GifPanelLoomLibrary.swift")
        let visibility = try XCTUnwrap(slice(library, from: "libraries.implementAction(\"gifPanel.visibility\")", to: "libraries.implementAction(\"gifPanel.search\")"))
        XCTAssertTrue(visibility.contains("session.lifecycle.willAppear()"))
        XCTAssertTrue(visibility.contains("session.lifecycle.willDisappear()"))
        XCTAssertTrue(visibility.contains("session.lifecycle.hostWillAppear()"))
        XCTAssertTrue(visibility.contains("session.lifecycle.hostWillDisappear()"))
        XCTAssertTrue(visibility.contains("session.lifecycle.prepare("))
        let loom = try source("Loom/entertainment.gifs.loom")
        XCTAssertTrue(loom.contains("gifPanel.visibility(\"willAppear\")"))
        XCTAssertTrue(loom.contains("gifPanel.visibility(\"willDisappear\")"))
        XCTAssertTrue(loom.contains("gifPanel.visibility(\"hostWillAppear\")"))
        XCTAssertTrue(loom.contains("gifPanel.visibility(\"hostWillDisappear\")"))
        XCTAssertTrue(loom.contains("gifPanel.visibility(\"prepare\")"))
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
    func testGifScrollupClosesSearchAndScrollsToTop() throws {
        let loom = try source("Loom/entertainment.gifs.loom")
        let scrollup = try XCTUnwrap(slice(loom, from: "on scrollup()", to: "on selectTab"))
        XCTAssertTrue(scrollup.contains("emit(\"closeSearch\")"))
        XCTAssertTrue(scrollup.contains("gifPanel.scrollToTop()"))
    }

    func testGifLoadsMoreOnlyWhileVisible() throws {
        let body = try XCTUnwrap(slice(try source("Loom/entertainment.gifs.loom"), from: "on scrollEnd()", to: "on willAppear()"))
        XCTAssertTrue(body.contains("if visible {"))
    }

}

private final class WindowedEmojiPanelModel {
    let lifecycle: EmojiesDataLifecycle
    let skeleton: [Row]
    private(set) var rows: [Row] = []
    private(set) var transitions = 0
    private(set) var releases = 0

    init(scheduler: FakeScheduler, skeleton: [Row]) {
        self.skeleton = skeleton
        self.lifecycle = EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace, schedule: scheduler.schedule, now: { 0 })
        self.lifecycle.attach(release: { [unowned self] in
            self.release()
        }, rebuild: { [unowned self] in
            self.apply(self.skeleton)
        })
        self.apply(skeleton)
    }

    func show() {
        self.lifecycle.willAppear()
    }

    func hide() {
        self.lifecycle.willDisappear()
    }

    func prepare() {
    }

    private func release() {
        self.releases += 1
        self.rows = []
    }

    private func apply(_ rows: [Row]) {
        self.rows = rows
        self.transitions += 1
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

    func testReopenWithinTheGraceKeepsRows() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.hide()
        model.show()
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertEqual(model.releases, 0)
        XCTAssertEqual(model.rows.count, 120)
    }

    func testReleasedPanelReopensInOneTransition() {
        let scheduler = FakeScheduler()
        let model = WindowedEmojiPanelModel(scheduler: scheduler, skeleton: skeleton())
        model.show()
        model.hide()
        scheduler.firePending()
        XCTAssertEqual(model.releases, 1)
        let before = model.transitions
        model.show()
        XCTAssertEqual(model.transitions, before + 1)
        XCTAssertEqual(model.rows.count, 120)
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

}
