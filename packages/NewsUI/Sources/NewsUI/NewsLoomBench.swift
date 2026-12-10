#if LOOM_BENCH
import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit

private final class NewsBenchForYouSource: NewsForYouFeedSource {
    private let base: ForYouFeedContext
    private let extra = ValuePromise<[EngineForYouItem]>([], ignoreRepeated: true)
    private let front = ValuePromise<[EngineForYouItem]>([], ignoreRepeated: true)
    private var appended: [EngineForYouItem] = []
    private var prepended: [EngineForYouItem] = []
    private(set) var loadMoreRequests = 0

    init(base: ForYouFeedContext) {
        self.base = base
    }

    var state: Signal<ForYouFeedContext.State, NoError> {
        return combineLatest(base.state, extra.get(), front.get())
        |> map { state, extra, front in
            var state = state
            state.items = front + state.items + extra
            state.isLoadingMore = false
            state.isRefreshing = false
            state.hasError = false
            return state
        }
    }

    func append(_ items: [EngineForYouItem]) {
        appended.append(contentsOf: items)
        extra.set(appended)
    }

    func prepend(_ items: [EngineForYouItem]) {
        prepended.insert(contentsOf: items, at: 0)
        front.set(prepended)
    }

    func loadMore() {
        loadMoreRequests += 1
    }

    func refresh() {}
}

private final class NewsBenchAddedSource: NewsAddedFeedSource {
    private let base: AddedFeedContext

    init(base: AddedFeedContext) {
        self.base = base
    }

    var state: Signal<AddedFeedContext.State, NoError> {
        return base.state
        |> map { state in
            var state = state
            if state.didLoadSnapshot {
                state.isLoadingInitial = false
                state.isLoadingNewer = false
                state.isLoadingOlder = false
                state.hasNewer = false
                state.hasOlder = false
                state.hasError = false
            }
            return state
        }
    }

    func loadNewer(force: Bool) {}
    func loadOlder() {}
    func jumpToNewest(completion: @escaping (Bool) -> Void) { completion(false) }
    func revalidate() {}
    func reload() {}
    func markRead(upTo position: EngineFeedPosition) {}
    func markAllRead() {}
}

private final class NewsBenchFeedService: NewsFeedService {
    private let base: any NewsFeedService
    let forYou: NewsBenchForYouSource
    let added: NewsBenchAddedSource

    init(context: any AccountContextProtocol) {
        self.base = makeNewsFeedService(context: context)
        self.forYou = NewsBenchForYouSource(base: context.engine.feed.forYouFeedContext(requestsHeld: true))
        self.added = NewsBenchAddedSource(base: context.engine.feed.addedFeedContext(filterId: 0, requestsHeld: true))
    }

    func makeForYouFeed() -> any NewsForYouFeedSource { forYou }
    func makeAddedFeed() -> any NewsAddedFeedSource { added }
    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> { base.resolveMessages(ids: ids) }
    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> { .single([]) }
    func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
        let titles = ["Technology", "Science", "Sports", "Music", "Travel", "Finance", "Movies", "Gaming"]
        return .single(EngineInterestCategories(categories: titles.enumerated().map { EngineInterestCategory(id: Int32($0.offset + 1), title: $0.element, emoji: nil, emojiFileId: nil) }, selectedIds: []))
    }
    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> { .complete() }
    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Never, NoError> { .complete() }
    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32) {}
    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> { .complete() }
    func feedSettings() -> Signal<EngineFeedSettings?, NoError> { .single(nil) }
}

public final class NewsLoomBench {
    public enum Surface {
        case sidebar
        case reader
    }

    public struct Placeholder {
        public let index: Int
        public let key: Int
        public let top: CGFloat
        public let bottom: CGFloat
    }

    private let service: NewsBenchFeedService
    private let model: NewsFeedModel
    private let pickTab: (Int) -> Bool
    private let pickMenu: (String) -> Bool
    private let readerFactory: (CGFloat) -> LoomScreenController?
    private let readerAttach: () -> Void
    private let readerPrewarm: (NSSize) -> Void
    private let newsPrewarm: (NSRect, NSSize) -> Void
    private let readerShown: (Bool) -> Void
    private let access: (Bool) -> Void
    private let homeController: () -> LoomScreenController?
    public let controller: ViewController
    public private(set) weak var reader: LoomScreenController?

    public init<Context: AccountContextProtocol>(context: Context) {
        let service = NewsBenchFeedService(context: context)
        let news = NewsController(context, service: service)
        self.service = service
        self.model = news.model
        self.controller = news
        self.pickTab = { [weak news] index in news?.pickTab(index) ?? false }
        self.pickMenu = { [weak news] id in news?.home?.handle("more", [.string(id)]) ?? false }
        self.readerFactory = { [weak news] width in news?.makeReader(paneWidth: width) }
        self.readerAttach = { [weak news] in news?.attachReader() }
        self.readerPrewarm = { [weak news] size in news?.prewarmReader(paneSize: size) }
        self.newsPrewarm = { [weak news] bounds, size in news?.prewarm(bounds: bounds, readerPane: { size }, stillHidden: { true }, settle: 0) }
        self.readerShown = { [weak news] shown in news?.setReaderShown(shown) }
        self.access = { [weak news] enabled in news?.updateFeedAccess(enabled) }
        self.homeController = { [weak news] in news?.home }
    }

    public func start() {
        access(true)
    }

    public func makeReader(paneWidth: CGFloat) -> LoomScreenController? {
        let screen = readerFactory(paneWidth)
        reader = screen
        return screen
    }

    public func attachReader() {
        readerAttach()
    }

    public func prewarmReader(paneSize: NSSize) {
        readerPrewarm(paneSize)
    }

    public func prewarmNews(bounds: NSRect, paneSize: NSSize) {
        newsPrewarm(bounds, paneSize)
    }

    public func setReaderShown(_ shown: Bool) {
        readerShown(shown)
    }

    public var currentTab: Int {
        model.currentPage
    }

    public var hasReader: Bool {
        model.stateValue.with { $0.hasReader }
    }

    public var isExpanded: Bool {
        model.stateValue.with { ($0.hasReader ? $0.readerMode : $0.displayMode) == .expanded }
    }

    public func selectTab(_ index: Int) -> Bool {
        pickTab(index)
    }

    public func setMode(expanded: Bool) {
        let mode: NewsDisplayMode = expanded ? .expanded : .compact
        if hasReader {
            reader?.set("mode", .int(mode.rawValue))
            model.setReaderMode(mode)
        } else {
            _ = pickMenu(expanded ? "expanded" : "compact")
        }
    }

    public func appendForYou(_ entries: [EngineFeedEntry]) {
        service.forYou.append(entries.map { .post($0) })
    }

    public func prependForYou(_ entries: [EngineFeedEntry]) {
        service.forYou.prepend(entries.map { .post($0) })
    }

    public var loadMoreRequests: Int {
        service.forYou.loadMoreRequests
    }

    private func list(_ surface: Surface) -> NewsFeedList? {
        switch surface {
        case .sidebar:
            return model.currentPage == 1 ? model.addedList.feed : model.forYouList.feed
        case .reader:
            return model.readerList
        }
    }

    public func loomView(_ surface: Surface) -> LoomView? {
        list(surface)?.rows.view
    }

    public func scrollId(_ surface: Surface) -> String? {
        list(surface)?.scrollId
    }

    public func rowCount(_ surface: Surface) -> Int {
        list(surface)?.count ?? 0
    }

    public func postCount(_ surface: Surface) -> Int {
        list(surface)?.allItems.reduce(0) { $0 + ($1 is NewsPostRowItem ? 1 : 0) } ?? 0
    }

    public func stubCount(_ surface: Surface) -> Int {
        list(surface)?.rows.stubbedKeys.count ?? 0
    }

    public func visiblePosts(_ surface: Surface) -> Int {
        visibleRecords(surface, kind: "post")
    }

    public func visibleStubs(_ surface: Surface) -> Int {
        visibleRecords(surface, kind: "stub")
    }

    private func visibleRecords(_ surface: Surface, kind: String) -> Int {
        guard let list = list(surface), let view = list.rows.view else { return 0 }
        guard let scroll = view.scrollElement(id: list.scrollId) else {
            return surface == .sidebar && kind == "post" ? visibleChannels(view) : 0
        }
        let viewport = view.rect(of: scroll)
        var count = 0
        for record in list.publishedRecords {
            guard case let .record(fields) = record, fields["kind"]?.asString == kind, let key = fields["key"]?.asInt,
                  let element = view.element(id: NewsFeedRows.elementId(key), within: scroll) else { continue }
            let frame = view.rect(of: element)
            if frame.intersects(viewport), frame.height > 0 {
                count += 1
            }
        }
        return count
    }

    private func visibleChannels(_ view: LoomView) -> Int {
        guard let scroll = view.scrollElement(id: "channelsScroll"), case let .list(channels)? = view.runtime.value(of: "channelList"),
              case let .list(tops)? = view.runtime.value(of: "itemY"), tops.count == channels.count else { return 0 }
        let viewport = view.rect(of: scroll)
        let offset = Double(scroll.scrollOffset.y)
        let first = max(0, (tops.firstIndex { ($0.asDouble ?? 0) + 100 >= offset } ?? channels.count) - 1)
        var count = 0
        for index in first ..< min(channels.count, first + 40) {
            guard case let .record(fields) = channels[index], fields["kind"]?.asString == "channel", let key = fields["key"]?.asString,
                  let element = view.element(id: "channel_\(key)", within: scroll) else { continue }
            let frame = view.rect(of: element)
            if frame.intersects(viewport), frame.height > 0 {
                count += 1
            } else if count > 0 {
                break
            }
        }
        return count
    }

    public struct UnloadStats {
        public let ms: Double
        public let lists: Int
        public let records: Int
        public let fullRecords: Int
        public let retained: Int
        public let encodedBytes: Int
    }

    public var unloadStats: UnloadStats? {
        (controller as? NewsBenchReaderDriving)?.benchUnload.map { UnloadStats(ms: $0.ms, lists: $0.lists, records: $0.records, fullRecords: $0.fullRecords, retained: $0.retained, encodedBytes: $0.encodedBytes) }
    }

    public var isUnloaded: Bool {
        (controller as? NewsBenchReaderDriving)?.benchIsUnloaded ?? false
    }

    public var isRestoring: Bool {
        lists.contains { $0.isRestoring }
    }

    public func placeholders(_ surface: Surface) -> [Placeholder] {
        guard let list = list(surface), let view = list.rows.view, let scroll = view.scrollElement(id: list.scrollId) else { return [] }
        let stubbed = list.rows.stubbedKeys
        guard !stubbed.isEmpty else { return [] }
        let origin = view.rect(of: scroll).minY - scroll.scrollOffset.y
        let reach = max(1, list.frame.height)
        let top = list.documentOffset.y - reach
        let bottom = list.documentOffset.y + list.frame.height + reach
        var result: [Placeholder] = []
        for key in stubbed {
            guard let item = list.rows.row(forKey: key), item.index >= 0, item.index < list.count, list.item(at: item.index) === item else { continue }
            let index = item.index
            let rect = list.rectOf(index: index)
            guard rect.maxY > top, rect.minY < bottom, let element = view.element(id: NewsFeedRows.elementId(key), within: scroll) else { continue }
            let frame = view.rect(of: element)
            result.append(Placeholder(index: index, key: key, top: frame.minY - origin, bottom: frame.maxY - origin))
        }
        return result
    }

    public func isMorphing(_ surface: Surface) -> Bool {
        guard let list = list(surface) else { return false }
        return list.allItems.contains { list.rows.isMorphing($0.stableId) }
    }

    public func forYouMessages() -> [[Message]] {
        model.stateValue.with { state in
            (state.forYou?.items ?? []).compactMap { item -> [Message]? in
                guard case let .post(post) = item else { return nil }
                return post.albumMessages.isEmpty ? [post.message] : post.albumMessages
            }
        }
    }

    public func preparePostTimes(expanded: Bool, reader: Bool, width: CGFloat) -> [Double] {
        guard let base = model.arguments else { return [] }
        let posts: [NewsPost] = model.stateValue.with { state in
            (state.forYou?.items ?? []).compactMap { item -> NewsPost? in
                guard case let .post(post) = item else { return nil }
                return post
            }
        }
        let arguments = NewsArguments(context: base.context, service: base.service, open: { _ in }, openPeer: { _ in }, addToChats: { _ in }, updateNews: { _, _ in }, copyLink: { _ in }, toggleInterest: { _ in }, performEmptyAction: { _ in }, swipeAction: { _, _ in }, undoFeedback: { _ in }, chooseFeedback: { _, _ in })
        var times: [Double] = []
        times.reserveCapacity(posts.count)
        for var post in posts {
            post.displayMode = expanded ? .expanded : .compact
            post.locksDisplayMode = reader
            let started = CACurrentMediaTime()
            let item = NewsPostRowItem(NSMakeSize(width, 100), stableId: post.identity, context: base.context, post: post, isActive: false, hidesSeparator: false, feedback: nil, arguments: arguments)
            _ = item.makeSize(width)
            times.append((CACurrentMediaTime() - started) * 1000)
        }
        return times
    }

    public struct FillStats {
        public let passes: Int
        public let fillMs: Double
        public let layoutMs: Double
        public let maxFillMs: Double
        public let maxLayoutMs: Double
    }

    private var lists: [NewsFeedList] {
        [model.forYouList.feed, model.addedList.feed] + (model.readerList.map { [$0] } ?? []) + (model.readerBackPane.map { [$0.feed] } ?? [])
    }

    public func setDormant(_ dormant: Bool) {
        for list in lists {
            list.setDormant(dormant)
        }
    }

    public func wake() -> Double {
        let started = CACurrentMediaTime()
        setDormant(false)
        return (CACurrentMediaTime() - started) * 1000
    }

    public var republishCount: Int {
        lists.reduce(0) { $0 + $1.republishCount }
    }

    public func republishCount(_ surface: Surface) -> Int {
        list(surface)?.republishCount ?? 0
    }

    public func lastRepublishMs(_ surface: Surface) -> Double {
        (list(surface)?.lastRepublishCost ?? 0) * 1000
    }

    public func touchRow(_ surface: Surface, quiet: Bool) -> Bool {
        guard let list = list(surface), let item = list.allItems.first(where: { $0 is NewsPostRowItem }) else { return false }
        if quiet {
            list.quietRows(adding: [item.stableId], removing: [])
        } else {
            list.quietRows(adding: [], removing: [item.stableId])
        }
        return true
    }

    public func timeUpdateNow(_ surface: Surface) -> Double {
        guard let view = loomView(surface) else { return 0 }
        let started = CACurrentMediaTime()
        view.updateNow()
        return (CACurrentMediaTime() - started) * 1000
    }

    public func fillStats(_ surface: Surface) -> FillStats? {
        guard let stats = list(surface)?.fillStats else { return nil }
        return FillStats(passes: stats.passes, fillMs: stats.fill * 1000, layoutMs: stats.layout * 1000, maxFillMs: stats.maxFill * 1000, maxLayoutMs: stats.maxLayout * 1000)
    }

    @discardableResult
    public func readerJump(posts: Int) -> String? {
        (controller as? NewsBenchReaderDriving)?.benchReaderJump(posts: posts)
    }

    public var readerSwitchAnchor: (identity: String, keepsTop: Bool, fraction: CGFloat)? {
        guard let feed = model.readerList, let anchor = feed.lastSwitchAnchor, let item = feed.item(stableId: anchor.stableId), let identity = item.feedPost?.identity else { return nil }
        return (identity, anchor.screenTop != nil, anchor.fraction)
    }

    public func readerTopIdentity() -> String? {
        (controller as? NewsBenchReaderDriving)?.benchReaderTopIdentity()
    }

    public var readerJumpTrace: (buildMs: Double, rows: Int)? {
        (controller as? NewsBenchReaderDriving)?.benchReaderJumpTrace.map { ($0.ms, $0.rows) }
    }

    public struct ReadingPoint {
        public let identity: String
        public let ordinal: Int
        public let fraction: Double
    }

    public var homeScreen: LoomScreenController? {
        homeController()
    }

    public var homeView: LoomView? {
        homeController()?.loomView
    }

    private static func isReaderPost(_ row: NewsRow) -> Bool {
        row is NewsPostRowItem
    }

    public var readerInsetTop: CGFloat {
        model.readerList?.contentInsets.top ?? 0
    }

    public func readingPoint(scrollOffsetY: CGFloat) -> ReadingPoint? {
        guard let feed = model.readerList else { return nil }
        let probe = scrollOffsetY + max(0, feed.frame.height - feed.contentInsets.top) / 3
        var ordinal = 0
        for item in feed.allItems where NewsLoomBench.isReaderPost(item) {
            let rect = feed.rectOf(item: item)
            if rect.maxY > probe, let post = item.feedPost {
                let fraction = rect.height > 0 ? Double(min(1, max(0, (probe - rect.minY) / rect.height))) : 0
                return ReadingPoint(identity: post.identity, ordinal: ordinal, fraction: fraction)
            }
            ordinal += 1
        }
        return nil
    }

    public func readerRowRect(identity: String) -> CGRect? {
        guard let feed = model.readerList, let item = feed.allItems.first(where: { NewsLoomBench.isReaderPost($0) && $0.feedPost?.identity == identity }) else { return nil }
        return feed.rectOf(item: item)
    }

    public func readerMenuPick(key: Int, action: String) {
        model.readerList?.rows.menuPick(key, action)
    }

    public func readerFileProgress(key: Int, index: Int, progress: Double?) {
        model.readerList?.rows.showFileProgress(key, index, progress)
    }

    public func readerFilePosts() -> [(key: Int, identity: String, files: Int)] {
        guard let feed = model.readerList else { return [] }
        return feed.allItems.compactMap { item in
            guard let row = item as? NewsPostRowItem, NewsLoomBench.isReaderPost(item), let key = feed.rows.key(of: item) else { return nil }
            let count = NewsPostFile.items(row.post).count
            return count > 0 ? (key, row.post.identity, count) : nil
        }
    }

    public func readerPostKeys(top: CGFloat, bottom: CGFloat) -> [(key: Int, identity: String)] {
        guard let feed = model.readerList else { return [] }
        var keys: [(key: Int, identity: String)] = []
        for item in feed.allItems where NewsLoomBench.isReaderPost(item) {
            let rect = feed.rectOf(item: item)
            guard rect.maxY > top, rect.minY < bottom, let key = feed.rows.key(of: item), let identity = item.feedPost?.identity else { continue }
            keys.append((key, identity))
        }
        return keys
    }

    public func readerRowKeys(top: CGFloat, bottom: CGFloat) -> [(key: Int, kind: String)] {
        guard let feed = model.readerList else { return [] }
        var keys: [(key: Int, kind: String)] = []
        for item in feed.allItems {
            let rect = feed.rectOf(item: item)
            guard rect.maxY > top, rect.minY < bottom, let key = feed.rows.key(of: item) else { continue }
            keys.append((key, item is NewsPostFeedbackRowItem ? "panel" : NewsLoomBench.isReaderPost(item) ? "post" : "other"))
        }
        return keys
    }

    public func jumpToPostForBench(identity: String) {
        (controller as? NewsBenchReaderDriving)?.benchJumpToPost(identity: identity)
    }

    public func readerOpenNewPosts() {
        (controller as? NewsBenchReaderDriving)?.benchOpenNewPosts()
    }

    public func readerMessageIds(identity: String) -> [MessageId] {
        guard let feed = model.readerList, let item = feed.allItems.first(where: { NewsLoomBench.isReaderPost($0) && $0.feedPost?.identity == identity }) as? NewsPostRowItem else { return [] }
        return [item.post.messageId]
    }

    public func resetViewedForBench() {
        (controller as? NewsBenchReaderDriving)?.benchResetViewed()
    }

    public struct ModeSwitchStats {
        public let ms: Double
        public let built: Int
        public let offsetDelta: Double
        public let at: CFTimeInterval
        public let records: Double
        public let flush: Double
        public let layout: Double
        public let render: Double
        public let layers: Int
    }

    public var readerModeSwitch: ModeSwitchStats? {
        model.readerList?.lastModeSwitch.map { ModeSwitchStats(ms: $0.ms, built: $0.built, offsetDelta: Double($0.offsetDelta), at: $0.at, records: $0.records, flush: $0.flush, layout: $0.layout, render: $0.render, layers: $0.created) }
    }

    public var readerRecordsBuilt: Int {
        model.readerList?.rows.recordsBuilt ?? 0
    }

    public struct OtherModeStats {
        public let rows: Int
        public let payloads: Int
        public let pending: Int
        public let bytes: Int
    }

    public var readerOtherMode: OtherModeStats? {
        guard let shadow = model.readerList?.otherMode else { return nil }
        let row = class_getInstanceSize(NewsPostRowItem.self) + MemoryLayout<NewsEntry>.stride + MemoryLayout<NewsPost>.stride + 64
        return OtherModeStats(rows: shadow.rows, payloads: shadow.payloads, pending: shadow.pending, bytes: shadow.rows * row)
    }

    public struct LayoutDrift {
        public let rows: Int
        public let heightSum: Double
        public let topSum: Double
        public let worst: Double
    }

    public func readerLayoutDrift() -> LayoutDrift? {
        guard let feed = model.readerList, let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId) else { return nil }
        let scrollTop = view.rect(of: scroll).minY
        var rows = 0
        var heightSum = 0.0
        var topSum = 0.0
        var worst = 0.0
        for item in feed.allItems where item is NewsPostRowItem {
            guard let key = feed.rows.key(of: item), let element = view.element(id: NewsFeedRows.elementId(key), within: scroll) else { continue }
            let laid = view.rect(of: element)
            guard laid.height > 0.5 else { continue }
            let model = feed.rectOf(item: item)
            let height = abs(Double(laid.height - model.height))
            let top = abs(Double((laid.minY - scrollTop) - (model.minY - feed.documentOffset.y)))
            rows += 1
            heightSum += height
            topSum += top
            worst = max(worst, max(height, top))
        }
        return LayoutDrift(rows: rows, heightSum: heightSum, topSum: topSum, worst: worst)
    }

    public func readerModelTop(identity: String) -> CGFloat? {
        guard let feed = model.readerList, let item = feed.allItems.first(where: { NewsLoomBench.isReaderPost($0) && $0.feedPost?.identity == identity }) else { return nil }
        return feed.rectOf(item: item).minY - feed.documentOffset.y
    }

    public func readerPostIdentities() -> [String] {
        model.readerList?.allItems.compactMap { NewsLoomBench.isReaderPost($0) ? $0.feedPost?.identity : nil } ?? []
    }
}
#endif
