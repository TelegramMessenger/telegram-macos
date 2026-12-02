import Cocoa
import AvatarUI
import LoomCore
import Postbox
import ShortPeerRow
import TelegramCore
import TelegramTheme
import LoomUI
import TGUIKit

final class NewsFeedRows {
    struct Visible {
        let viewport: CGRect
        let rows: [(item: NewsRow, frame: CGRect)]
    }

    struct SlotContent {
        let content: NewsNativePostContent?
        let recommendation: EngineFeedRecommendation?
        let surface: EngineFeedSurface
    }

    static let keyStride = 1 << 24

    static func scope(of key: Int) -> Int {
        key / keyStride
    }

    let scope: Int
    let scrollId: String

    init(scope: Int = 0, scrollId: String = "feed0", keyOffset: Int = 0) {
        self.scope = scope
        self.scrollId = scrollId
        nextKey = scope * NewsFeedRows.keyStride + keyOffset
    }

    var animatesMorph: () -> Bool = { true }
    var defersOffscreenWidth = false
    var quietRows = Set<AnyHashable>()

    private static let measuredViewportMargin: CGFloat = 200

    private func viewportBand() -> Range<CGFloat>? {
        guard let view, let scroll = view.scrollElement(id: scrollId), scroll.frame.height > 0 else { return nil }
        let top = scroll.scrollOffset.y - scroll.contentInsetTop - NewsFeedRows.measuredViewportMargin
        return top ..< top + scroll.frame.height + NewsFeedRows.measuredViewportMargin * 2
    }

    func keepingScrollPosition(_ update: () -> Void) {
        guard let view, let scroll = view.scrollElement(id: scrollId), let anchor = view.scrollPosition(of: scroll) else {
            update()
            return
        }
        view.setScrollPosition(anchor, in: scroll, updateImmediately: false)
        update()
        if let placed = view.scrollPosition(of: scroll), placed.key == anchor.key, abs(placed.offset - anchor.offset) < 0.5 {
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
        }
    }

    weak var view: LoomView? {
        didSet {
            guard oldValue !== view else { return }
            if let id = scrollObserver { oldValue?.removeScrollObserver(id) }
            scrollObserver = nil
            attachScrollObserver()
        }
    }
    var scrolled: (() -> Void)? {
        didSet { attachScrollObserver() }
    }

    private var keys: [AnyHashable: Int] = [:]
    private var nextKey = 0
    private var order: [Int] = []
    private var items: [Int: NewsRow] = [:]
    private var feedbackTimes: [Int: NewsFeedbackTimes] = [:]
    private var interestToggles: [Int: [Int32: NewsInterestToggle]] = [:]
    private var interestTaps: [Int: (id: Int32, origin: CGPoint)] = [:]
    private var postTimes: [Int: NewsPostRowTimes] = [:]
    private var morphUntil: [Int: Double] = [:]
    private var freshTimes: [Int: NewsPostFresh] = [:]
    private var cascadeTimes: [Int: NewsPostCascade] = [:]
    private var galleryImages: [Int: [String]] = [:]
    private(set) var avatars: LoomPeerAvatars?
    private(set) var images = NewsRowImages(fallback: nil)

    func share(avatars: LoomPeerAvatars?, images: NewsRowImages) {
        self.avatars = avatars
        self.images = images
        lock.lock()
        postCache = [:]
        lock.unlock()
    }
    var republish: (() -> Void)?
    var galleryMoved: (() -> Void)?
    var avatarPlan: [AnyHashable: NewsStickyAvatars.RowAvatar] = [:]
    private var scrollObserver: Int?
    private let lock = NSLock()

    deinit {
        if let id = scrollObserver { view?.removeScrollObserver(id) }
    }

    static let avatarFont: (CGSize) -> NSFont = { size in
        .avatar(size.width <= NewsPostRowItem.avatarSize ? 8 : size.width >= 36 ? 16 : 9)
    }

    private static let cascadeLifetime: Double = 1.2

    static func heightHint(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, record["kind"]?.asString == "post", let height = record["height"]?.asDouble else { return nil }
        return CGFloat(height)
    }

    private static let elementPrefix = "news_row_"

    static func elementId(_ key: Int) -> String {
        "\(elementPrefix)\(key)"
    }

    private static func rowKey(elementId id: String) -> Int? {
        guard id.hasPrefix(elementPrefix) else { return nil }
        return Int(id.dropFirst(elementPrefix.count))
    }

    static func peerDropTarget(in view: LoomView, atWindowPoint point: NSPoint, rows: (Int) -> NewsFeedRows?) -> PeerDropTarget? {
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local),
              let row = view.deepestElement(at: local, where: { rowKey(elementId: $0.style.id) != nil }),
              let key = rowKey(elementId: row.style.id), let item = rows(key)?.postItem(key) else { return nil }
        let visible = view.convert(view.visibleRect, to: nil)
        let rect = view.convert(view.rect(of: row), to: nil).intersection(visible)
        guard !rect.isEmpty else { return nil }
        return PeerDropTarget(item: .message(item.post.message, chat: item.post.peer), rect: rect)
    }

    static func blockElementId(_ key: Int) -> String {
        "news_post_block_\(key)"
    }

    static func galleryElementId(_ key: Int) -> String {
        "news_gallery_\(key)"
    }

    static func tileElementId(_ key: Int, _ index: Int) -> String {
        "news_tile_\(key)_\(index)"
    }

    private struct PostCacheEntry {
        let item: NewsPostRowItem
        let width: CGFloat
        let time: String
        let times: NewsPostRowTimes
        let state: NewsPostRowState
        let theme: ObjectIdentifier
        let value: Value
    }

    private var postCache: [Int: PostCacheEntry] = [:]

    private func expiring<T>(_ moments: inout [Int: T], key: Int, now: Double, until: (T) -> Double, nextRelease: inout Double?) -> T? {
        guard let moment = moments[key] else { return nil }
        let end = until(moment)
        if end <= now {
            moments[key] = nil
            return nil
        }
        nextRelease = min(nextRelease ?? end, end)
        return moment
    }

    @discardableResult
    func update(_ list: [NewsRow], width: CGFloat) -> [Value] {
        var ids: [Value] = []
        var changed = Set<String>()
        var live = Set<Int>()
        var order: [Int] = []
        var feedbackPeers: [Peer] = []
        var postPeers: [Peer] = []
        let now = CACurrentMediaTime()
        var nextRelease: Double?
        var startedMorph = false
        let currentTheme = ObjectIdentifier(theme)
        let band = defersOffscreenWidth ? viewportBand() : nil
        var rowTop: CGFloat = 0
        lock.lock()
        for item in list {
            let itemTop = rowTop
            rowTop += item.height
            let keepsWidth = band.map { itemTop >= $0.upperBound || itemTop + item.height <= $0.lowerBound } ?? false
            let rowWidth = keepsWidth && item.isMeasured ? item.width : width
            let key: Int
            if let existing = keys[item.stableId] {
                key = existing
            } else {
                nextKey += 1
                key = nextKey
                keys[item.stableId] = key
            }
            live.insert(key)
            order.append(key)
            let cascade = expiring(&cascadeTimes, key: key, now: now, until: { $0.at + $0.delay + NewsFeedRows.cascadeLifetime }, nextRelease: &nextRelease)
            if let feedback = item as? NewsPostFeedbackRowItem {
                var times = feedbackTimes[key] ?? NewsFeedbackTimes()
                if let previous = items[key] as? NewsPostFeedbackRowItem, previous !== feedback {
                    times.advance(from: previous, to: feedback, now: CACurrentMediaTime())
                }
                feedbackTimes[key] = times
                feedbackPeers.append(feedback.post.peer)
                ids.append(feedback.record(key: key, times: times, avatar: LoomPeerAvatars.name(feedback.post.peer.id), cascade: NewsRowCascade.value(cascade)))
            } else if let post = item as? NewsPostRowItem {
                let previous = items[key] as? NewsPostRowItem
                var firstTileVisible = true
                if let previous, previous !== post, post.post.animatesPresentation, !NewsMorphMotion.reducesMotion,
                   previous.post.displayMode != post.post.displayMode || previous.post.isTextExpanded != post.post.isTextExpanded {
                    morphUntil[key] = now + NewsMorphMotion.duration + 0.1
                    startedMorph = true
                    if previous.isExpanded {
                        firstTileVisible = (element(NewsFeedRows.galleryElementId(key))?.scrollOffset.x ?? previous.galleryOffset) < 1
                    }
                }
                if let previous, previous !== post, (morphUntil[key] ?? 0) <= now {
                    post.galleryOffset = previous.galleryOffset
                }
                var times = postTimes[key] ?? NewsPostRowTimes()
                if let previous, previous !== post {
                    times.advance(from: previous, to: post, now: now)
                }
                postTimes[key] = times
                if let until = morphUntil[key] {
                    if until <= now {
                        morphUntil[key] = nil
                    } else {
                        nextRelease = min(nextRelease ?? until, until)
                    }
                }
                let fresh = expiring(&freshTimes, key: key, now: now, until: { $0.at + $0.delay + NewsPostRowItem.freshDuration }, nextRelease: &nextRelease)
                var state = NewsPostRowState()
                state.morphing = morphUntil[key] != nil
                state.firstTileVisible = firstTileVisible
                state.fresh = fresh
                state.cascade = cascade
                state.avatar = avatarPlan[item.stableId] ?? .own
                state.quiet = quietRows.contains(item.stableId)
                if let cached = postCache[key], cached.item === post, cached.width == rowWidth, cached.time == post.timeText.string, cached.times == times, cached.state == state, cached.theme == currentTheme {
                    ids.append(cached.value)
                } else {
                    if rowWidth > 0 {
                        _ = post.makeSize(rowWidth)
                    }
                    let specs = post.imageSpecs
                    images.replace(row: key, specs: specs)
                    galleryImages[key] = post.galleryTileNames
                    let value = post.record(key: key, width: rowWidth, times: times, avatar: LoomPeerAvatars.name(post.post.peer.id), state: state)
                    postCache[key] = PostCacheEntry(item: post, width: rowWidth, time: post.timeText.string, times: times, state: state, theme: currentTheme, value: value)
                    ids.append(value)
                    if let previous, previous !== post, post.isExpanded {
                        changed.insert("news-body:\(key)")
                        changed.insert("news-preview:\(key)")
                    }
                }
                postPeers.append(post.post.peer)
            } else if let interests = item as? NewsInterestsRowItem {
                var toggles = interestToggles[key] ?? [:]
                if let previous = items[key] as? NewsInterestsRowItem, previous !== interests {
                    toggles.merge(interests.toggles(from: previous, now: CACurrentMediaTime(), tap: interestTaps.removeValue(forKey: key))) { $1 }
                }
                interestToggles[key] = toggles
                ids.append(interests.record(key: key, width: rowWidth, toggles: toggles, cascade: NewsRowCascade.value(cascade)))
            } else {
                ids.append(NewsFeedRows.record(key, item, width: rowWidth))
            }
            items[key] = item
        }
        for (stableId, key) in keys where !live.contains(key) {
            keys[stableId] = nil
            items[key] = nil
            feedbackTimes[key] = nil
            interestToggles[key] = nil
            interestTaps[key] = nil
            postTimes[key] = nil
            morphUntil[key] = nil
            freshTimes[key] = nil
            cascadeTimes[key] = nil
            galleryImages[key] = nil
            postCache[key] = nil
        }
        self.order = order
        lock.unlock()
        images.retain(rows: live, scope: scope)
        if !feedbackPeers.isEmpty || !postPeers.isEmpty { avatars?.update(feedbackPeers + postPeers) }
        if !changed.isEmpty { view?.invalidateMedia { changed.contains($0) } }
        if let nextRelease {
            scheduleRelease(at: nextRelease)
        }
        if startedMorph, animatesMorph() {
            view?.runtime.animateNextFlush(NewsMorphMotion.duration, curve: NewsMorphMotion.curve)
        }
        return ids
    }

    func markFresh(_ runs: [[NewsRow]], now: Double, delay: Double, stagger: Double) {
        lock.lock()
        var position = 0
        for run in runs {
            for (index, item) in run.enumerated() {
                guard let key = keys[item.stableId] else { continue }
                freshTimes[key] = NewsPostFresh(at: now, delay: delay + Double(position) * stagger, first: index == 0, last: index == run.count - 1)
                position += 1
            }
        }
        lock.unlock()
    }

    func markCascade(_ list: [NewsRow], now: Double, stagger: Double, maxIndex: Int) {
        lock.lock()
        for (index, item) in list.enumerated() {
            guard let key = keys[item.stableId] else { continue }
            cascadeTimes[key] = NewsPostCascade(at: now, delay: Double(min(index, maxIndex)) * stagger)
        }
        lock.unlock()
    }

    private var releaseAt: Double?

    private func scheduleRelease(at time: Double) {
        if let releaseAt, releaseAt <= time, releaseAt > CACurrentMediaTime() { return }
        releaseAt = time
        let delay = max(0, time - CACurrentMediaTime()) + 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.releaseAt = nil
            self.republish?()
        }
    }

    private func postItem(_ key: Int) -> NewsPostRowItem? {
        lock.lock()
        defer { lock.unlock() }
        return items[key] as? NewsPostRowItem
    }

    func open(_ key: Int) {
        postItem(key)?.open()
    }

    func openPeer(_ key: Int) {
        guard let item = postItem(key) else { return }
        item.arguments.openPeer(item.post)
    }

    func openTile(_ key: Int, _ index: Int) {
        postItem(key)?.openGallery(index, source: { [weak self] tile in self?.galleryProxy(key: key, index: tile) })
    }

    func swipe(_ key: Int, _ action: String) {
        guard let item = postItem(key) else { return }
        switch action {
        case "displayMode":
            item.arguments.toggleDisplayMode(item.post)
        case "interesting":
            item.perform(.interesting)
        case "notInterested":
            item.perform(.notInterested)
        default:
            break
        }
    }

    func menu(_ key: Int) -> Value {
        postItem(key)?.menuValue(key: key) ?? .list([])
    }

    func menuPick(_ key: Int, _ action: String) {
        let anchor: NSView? = action == "shareExternally" ? (view?.interactionView(id: NewsFeedRows.blockElementId(key)) ?? view) : view
        postItem(key)?.performMenu(action, anchor: anchor)
    }

    private func element(_ id: String) -> Element? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        return view.element(id: id, within: scroll)
    }

    func closeReveal(animated: Bool = true) {
        view?.closeReveal(animated: animated)
    }

    func activate(_ key: Int) {
        lock.lock()
        let item = items[key]
        lock.unlock()
        (item as? NewsEmptyRowItem)?.action?()
    }

    func feedback(_ key: Int, _ action: String) {
        lock.lock()
        let item = items[key]
        lock.unlock()
        (item as? NewsPostFeedbackRowItem)?.perform(action)
    }

    func interest(_ key: Int, _ id: Int32) {
        let origin = tapOrigin(key: key, id: id)
        lock.lock()
        let item = items[key]
        if let origin { interestTaps[key] = (id, origin) }
        lock.unlock()
        (item as? NewsInterestsRowItem)?.toggle(id)
    }

    private func tapOrigin(key: Int, id: Int32) -> CGPoint? {
        guard let view, let event = NSApp.currentEvent, event.window === view.window, event.type == .leftMouseUp || event.type == .leftMouseDown, let element = self.element(NewsInterestsRowItem.chipElementId(key: key, id: id)) else { return nil }
        let rect = view.rect(of: element)
        let point = view.convert(event.locationInWindow, from: nil)
        guard rect.contains(point) else { return nil }
        return CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
    }

    private static func record(_ key: Int, _ item: NewsRow, width: CGFloat) -> Value {
        if let item = item as? NewsShimmerRowItem {
            return .record([
                "key": .int(key),
                "kind": .string("shimmer"),
                "skeleton": item.metrics.skeleton(width: width, height: item.height),
            ])
        }
        if let item = item as? NewsEmptyRowItem {
            return .record([
                "key": .int(key),
                "kind": .string("empty"),
                "text": .string(item.text),
                "action": item.actionTitle.map(Value.string) ?? .null,
            ])
        }
        return .record(["key": .int(key), "kind": .string("none")])
    }

    func isMorphing(_ stableId: AnyHashable) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let key = keys[stableId], let until = morphUntil[key] else { return false }
        return until > CACurrentMediaTime()
    }

    func stickyAvatarRecord(for item: NewsPostRowItem, owner: NewsPostRowItem, x: CGFloat, y: CGFloat) -> Value? {
        guard let itemKey = key(of: item), let ownerKey = key(of: owner) else { return nil }
        lock.lock()
        let morphing = morphUntil[ownerKey].map { $0 > CACurrentMediaTime() } ?? false
        lock.unlock()
        var fields: [String: Value] = [:]
        fields["key"] = .int(itemKey)
        fields["match"] = .int(ownerKey)
        fields["avatar"] = .string(LoomPeerAvatars.name(item.post.peer.id))
        fields["name"] = .string(item.nameText.string)
        fields["x"] = .double(Double(x))
        fields["y"] = .double(Double(y))
        fields["morph"] = morphing ? NewsMorphMotion.record : NewsMorphMotion.idle
        return .record(LoomRecord(fields))
    }

    func key(of item: NewsRow) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return keys[item.stableId]
    }

    func row(forKey key: Int) -> NewsRow? {
        lock.lock()
        defer { lock.unlock() }
        return items[key]
    }

    func rowTop(key: Int) -> CGFloat? {
        guard let view, let scroll = view.scrollElement(id: scrollId), let row = element(NewsFeedRows.elementId(key)) else { return nil }
        return view.rect(of: row).minY - view.rect(of: scroll).minY
    }

    func visible() -> Visible? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        let viewport = view.rect(of: scroll)
        lock.lock()
        let keyed = order.compactMap { key in items[key].map { (key, $0) } }
        lock.unlock()
        var rows: [(item: NewsRow, frame: CGRect)] = []
        for (key, item) in keyed {
            guard let element = self.element(NewsFeedRows.elementId(key)) else { continue }
            let frame = view.rect(of: element)
            guard frame.intersects(viewport) else { continue }
            if let post = item as? NewsPostRowItem {
                syncGalleryOffset(post)
            }
            rows.append((item, frame))
        }
        return Visible(viewport: viewport, rows: rows)
    }

    func syncGalleryOffset(_ item: NewsPostRowItem) {
        guard item.isExpanded, let key = key(of: item), view != nil else {
            item.galleryOffset = 0
            return
        }
        item.galleryOffset = element(NewsFeedRows.galleryElementId(key))?.scrollOffset.x ?? 0
    }

    func scrollToTop() {
        guard let view else { return }
        view.updateNow()
        guard let scroll = view.scrollElement(id: scrollId) else { return }
        view.scroll(scroll, toOffset: 0, animated: false)
    }

    func slotContent(_ source: String) -> SlotContent? {
        let parts = source.split(separator: ":")
        guard parts.count == 2, let key = Int(parts[1]), let item = postItem(key), let layout = item.expandedLayout else { return nil }
        let content: NewsNativePostContent?
        switch parts[0] {
        case "news-body":
            content = layout.body
        case "news-preview":
            content = layout.preview
        default:
            return nil
        }
        return SlotContent(content: content, recommendation: item.post.recommendation(for: item.post.message.id), surface: item.post.surface)
    }

    var accountMedia: LoomNativeControlFactory?

    var media: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            if source.hasPrefix("peerStatus:") {
                return self.accountMedia?(element, changed).map(NewsFollowingControl.init)
            }
            guard source.hasPrefix("news-body:") || source.hasPrefix("news-preview:") else { return nil }
            return NewsPostSlotControl(rows: self)
        }
    }

    private func galleryProxy(key: Int, index: Int) -> NSView? {
        guard let view, view.window != nil, let tile = self.element(NewsFeedRows.tileElementId(key, index)) else { return nil }
        if let gallery = self.element(NewsFeedRows.galleryElementId(key)) {
            let viewport = view.rect(of: gallery)
            let frame = view.rect(of: tile)
            if frame.minX < viewport.minX {
                view.scroll(gallery, byX: frame.minX - viewport.minX)
            } else if frame.maxX > viewport.maxX {
                view.scroll(gallery, byX: frame.maxX - viewport.maxX)
            }
        }
        return view.interactionView(id: NewsFeedRows.tileElementId(key, index))
    }

    func allowsReveal() -> Bool {
        guard let view, let window = view.window else { return true }
        lock.lock()
        let now = CACurrentMediaTime()
        if morphUntil.values.contains(where: { $0 > now }) {
            lock.unlock()
            return false
        }
        let galleries = galleryImages.filter { !$0.value.isEmpty }.map { $0.key }
        let layout = items.values.lazy.compactMap { ($0 as? NewsPostRowItem)?.context.layout }.first
        lock.unlock()
        if layout == .minimisize { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        for key in galleries {
            guard let gallery = self.element(NewsFeedRows.galleryElementId(key)), gallery.contentSize.width > gallery.frame.width + 1 else { continue }
            if view.rect(of: gallery).contains(point) { return false }
        }
        return true
    }

    private func galleryScrolled(_ id: String, offset: CGFloat) {
        guard let key = Int(id.dropFirst("news_gallery_".count)), let item = postItem(key) else { return }
        item.galleryOffset = offset
        item.arguments.recordReadActivity()
        galleryMoved?()
    }

    private func attachScrollObserver() {
        guard scrollObserver == nil, scrolled != nil, let view else { return }
        scrollObserver = view.addScrollObserver(strips: true) { [weak self] element in
            guard let self else { return }
            let id = element.style.id
            if id.hasPrefix("news_gallery_") {
                self.galleryScrolled(id, offset: element.scrollOffset.x)
            } else if id == self.scrollId {
                self.scrolled?()
            }
        }
    }
}

final class NewsFollowingControl: LoomNativeControl {
    private let control: LoomNativeControl

    init(_ control: LoomNativeControl) {
        self.control = control
    }

    var view: NSView { control.view }

    var followsAncestorOpacity: Bool { true }

    var followsAncestorMotion: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let layer = control.view.layer
        let followed = layer?.opacity
        control.update(element, theme: theme, animated: animated)
        if let layer, let followed, layer.opacity != followed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = followed
            CATransaction.commit()
        }
    }

    func frame(for rect: CGRect) -> CGRect {
        control.frame(for: rect)
    }
}
