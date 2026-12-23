import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientStoryPage {
    struct Mode: Equatable {
        var isPaused = true
        var isHeld = false
        var isCurrent = true
        var isMuted = false
    }

    static let prefix = "storyViewer:page:"
    private static let textInset = 2.0

    let name: String
    let screen: Screen
    let chrome: Screen
    var happened: (String, [Value]) -> Void = { _, _ in }
    private(set) var slice: StoryContentContextState.FocusedSlice?
    private(set) var media: ClientStoryMedia?
    private(set) var box = CGRect.zero
    private(set) var container = CGRect.zero
    private(set) var mode = Mode()
    private let stage: LoomRuntime
    private let library: ClientMedia
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private var isCaptionOpen = false
    private var original: String?
    private let originalWatch = MetaDisposable()

    init(_ name: String, _ app: ClientApp, stage: LoomRuntime, media: ClientMedia, labels: ClientLabels, avatars: ClientAvatars) throws {
        (self.name, self.stage, library, self.labels, self.avatars) = (name, stage, media, labels, avatars)
        screen = try app.screen("client.story.page", background: "#00000000", libraries: { _ in })
        chrome = try app.screen("stories.viewer.chrome", background: "#00000000", libraries: { _ in })
        screen.embedded = { [weak self] in $0 == "screen:chrome" ? self?.chrome : nil }
        screen.draw { [weak self] name, canvas, rect in
            guard name == "client-story:media" else { return false }
            self?.media?.draw(canvas, rect)
            return true
        }
        chrome.draw { [weak chrome] name, canvas, rect in avatars.draw(name, canvas, rect, on: chrome) || media.draw(name, canvas, rect, on: chrome) }
        screen.emitted = { [weak self] name, arguments in
            self?.happened(name, arguments)
            return true
        }
        chrome.emitted = { [weak self] name, arguments in
            self?.happened(name, arguments)
            return true
        }
        screen.resized = { [weak self] in self?.place($0) }
    }

    deinit { originalWatch.dispose() }

    var key: String? { slice.map { ClientStoryViewer.key($0.mediaId) } }

    func place(_ size: CGSize) {
        guard size.width > 0, size.height > 0, let placed = StoryStagePlacement.content(stage, in: size, frame: size, windowWidth: size.width, scale: CGFloat(Screen.scale), input: "", wide: false, recording: false) else { return }
        let isNew = placed.media.size != box.size
        container = placed.container
        box = placed.media.offsetBy(dx: container.minX, dy: container.minY)
        screen.show(["box": ["x": .double(Double(box.minX)), "y": .double(Double(box.minY)), "w": .double(Double(box.width)), "h": .double(Double(box.height))]])
        guard isNew else { return }
        chrome.send("resizeChrome", [.double(Double(box.width)), .double(Double(box.height)), .double(Screen.scale)])
        widenHeader()
        if slice != nil { showCaption(isAnimated: false) }
    }

    func drag(_ offset: Double, settles: Bool) { screen.show(["drag": .double(offset), "settles": .bool(settles)]) }

    func show(_ slice: StoryContentContextState.FocusedSlice?) {
        let isSame = slice != nil && self.slice?.mediaId == slice?.mediaId
        self.slice = slice
        guard let slice else { return media = nil }
        chrome.send("storyCount", [.int(slice.item.dayCounters?.totalCount ?? slice.totalCount), .bool(isSame)])
        chrome.runtime.set("shade", ["hasPrev": .bool(slice.previousItemId != nil), "hasNext": .bool(slice.nextItemId != nil)])
        showHeader(isAnimated: isSame)
        if isSame { return follow() }
        media?.close()
        media = nil
        let made = ClientStoryMedia(slice, media: library)
        media = made
        isCaptionOpen = false
        made.mute(mode.isMuted)
        made.changed = { [weak self] in self?.follow() }
        chrome.runtime.set("unsupported", .bool(made.isUnsupported))
        followOriginal(slice)
        showCaption(isAnimated: false)
        follow()
        run()
    }

    func set(_ mode: Mode, isAnimated: Bool) {
        let old = self.mode
        self.mode = mode
        if old.isMuted != mode.isMuted { media?.mute(mode.isMuted) }
        run()
        chrome.send("playbackPresentation", [.record([
            "paused": .bool(mode.isPaused), "hasMedia": .bool(media != nil), "currentPeer": .bool(mode.isCurrent), "wideInput": false, "recording": false, "reactions": false,
            "hold": .bool(mode.isHeld), "magnified": false, "animated": .bool(isAnimated),
        ])])
        showSound()
    }

    func openCaption(_ isOpen: Bool, isAnimated: Bool) {
        isCaptionOpen = isOpen
        showCaption(isAnimated: isAnimated)
    }

    func close() { media?.close() }

    private func run() { mode.isPaused || !mode.isCurrent ? media?.pause() : media?.play() }

    private func follow() {
        guard let media, let slice else { return }
        chrome.send("setLoading", [["on": .bool(!media.isLoaded), "animated": true]])
        let isPlaying = media.phase == .playing
        let clock: Value = isPlaying ? LoomPlaybackClock.record(duration: media.duration, begin: ClientPictures.now, offset: media.position, speed: 1, seek: media.seeks) : .null
        chrome.send("playback", [.int(slice.item.dayCounters?.position ?? slice.item.position ?? 0), .bool(media.isVideo), .double(media.duration), media.phase == .waiting ? .null : .double(media.position), false, clock])
        if isPlaying || media.phase == .finished { happened("mediaPhase", [.string(isPlaying ? "playing" : "finished")]) }
        loom_host_redraw()
    }

    private func showHeader(isAnimated: Bool) {
        guard let slice else { return }
        let item = slice.item.storyItem, peer = slice.mediaPeer._asPeer()
        _ = avatars.name(peer)
        if let author = item.author { _ = avatars.name(author._asPeer()) }
        var repost: (name: String, peer: PeerId?)?
        switch item.forwardInfo {
        case let .known(peer, _, _)?:
            _ = avatars.name(peer._asPeer())
            repost = (labels.compact(peer._asPeer()), peer.id)
        case let .unknown(name, _)?: repost = (name, nil)
        case nil: break
        }
        let isExpired = item.expirationTimestamp < Int32(Date().timeIntervalSince1970)
        let facts = StoryHeaderFacts(title: labels.person(peer), date: labels.story(item.timestamp, isExpired: isExpired), ringColor: "#ff3777", repostName: repost?.name, repostPeerId: repost?.peer,
                                     authorName: item.author.map { labels.compact($0._asPeer()) }).record(slice, account: labels.account)
        chrome.send("setHeader", [.record(facts), .double(Double(box.width)), .bool(isAnimated), ["liveW": 1, "liveH": 1]])
        widenHeader()
        showSound()
    }

    private func widenHeader() {
        guard var head = chrome.value("head").fields else { return }
        for name in ["date", "byline"] {
            guard var part = head[name]?.fields, let width = part["w"]?.asDouble, width > 0 else { continue }
            part["w"] = .double(width + Self.textInset)
            head[name] = .record(LoomRecord(part))
        }
        chrome.runtime.set("head", .record(LoomRecord(head)))
    }

    private func showSound() {
        guard let media else { return }
        chrome.runtime.set("mute", ["noSound": .bool(media.isSilent), "silent": .bool(mode.isMuted)])
        loom_host_redraw()
    }

    private func followOriginal(_ slice: StoryContentContextState.FocusedSlice) {
        original = nil
        guard case let .known(peer, id, _)? = slice.item.storyItem.forwardInfo, let promise = slice.forwardInfoStories[StoryId(peerId: peer.id, id: id)] else { return originalWatch.set(nil) }
        originalWatch.set((promise.get() |> deliverOnMainQueue).start(next: { [weak self] story in
            guard let self, let text = story?.text, !text.isEmpty else { return }
            self.original = text
            self.showCaption(isAnimated: false)
        }))
    }

    private func repost(_ source: EngineStoryItem.ForwardInfo?) -> Value {
        guard let source else { return .null }
        var name = "", peer: Peer?
        switch source {
        case let .known(author, _, _): (name, peer) = (labels.compact(author._asPeer()), author._asPeer())
        case let .unknown(title, _): name = title
        }
        let isGroup = labels.isGroup(peer)
        return ["name": .string(name), "channel": .bool(peer is TelegramChannel && !isGroup), "group": .bool(isGroup), "text": .string(original ?? ""), "textVisible": .bool(original != nil)]
    }

    private func showCaption(isAnimated: Bool) {
        guard let story = slice?.item.storyItem else { return }
        let caption = ClientStoryCaption(media?.isUnsupported == true ? "" : story.text, story.entities)
        let repost = repost(story.forwardInfo)
        var fields = caption.record(box.width, isRevealed: isCaptionOpen, isAnimated: isAnimated, more: labels.text("StoryItem.Text.ShowMore"), measure: ClientStoryCaption.measure(on: chrome))
        fields["on"] = .bool(!caption.runs.isEmpty || repost != .null)
        fields["repost"] = repost
        chrome.send("setCaption", [.record(fields), .double(Double(box.width))])
        loom_host_redraw()
    }
}

extension ClientLabels {
    func compact(_ peer: Peer) -> String {
        let user = peer as? TelegramUser
        return [user?.firstName, user?.lastName, user?.phone].compactMap { $0 }.first { !$0.isEmpty } ?? person(peer)
    }

    func story(_ timestamp: Int32, isExpired: Bool, now: Date = Date()) -> String {
        let at = Date(timeIntervalSince1970: Double(timestamp)), calendar = Calendar.current, days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: now)).day ?? 0
        if isExpired {
            let parts = calendar.dateComponents([.day, .month, .year], from: at)
            return text("Time.PreciseDate_m\(parts.month ?? 1)", String(parts.day ?? 1), String(parts.year ?? 0), clock(timestamp))
        }
        if days == 1 { return [text("Time.yesterday"), text("Time.at"), clock(timestamp)].joined(separator: " ") }
        guard days == 0 else { return brief(timestamp) }
        let minutes = max(0, Int(now.timeIntervalSince(at))) / 60
        if minutes < 1 { return text("Time.justnow") }
        let (count, unit) = minutes < 60 ? (minutes, "Minute") : (minutes / 60, "Hour")
        return text("Time.ago" + unit + (count == 1 ? "" : "s")).replacingOccurrences(of: "{date}", with: String(count))
    }
}
