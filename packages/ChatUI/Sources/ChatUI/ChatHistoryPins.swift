import ChatMessageContent
import Foundation
import InputDataUI
import LoomApp
import LoomUI
import PlatformServices

final class ChatHistoryPinSources: LoomRoutedImages {
    static let photoPrefix = "pin:"
    weak var pins: ChatHistoryPins?
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    override func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { fallback?.inlineMedia(id, size: size, tint: tint) }

    override func route(_ name: String) -> (source: LoomImageSource, name: String)? {
        if name.hasPrefix(Self.photoPrefix) { return pins?.photos.images.map { ($0, String(name.dropFirst(Self.photoPrefix.count))) } }
        if let assets = pins?.headers.assets, assets.handles(name) { return (assets, name) }
        if let images = pins?.empty.card?.images, name.hasPrefix(ChatEmptyPeerItem.assetPrefix) { return (images, name) }
        return fallback.map { ($0, name) }
    }
}

final class ChatHistoryPins {
    private(set) weak var list: ChatLoomHistoryList?
    private(set) weak var view: (any LoomPageView)?
    private var holds = 0
    private(set) var animatesChange = false
    var isUpdating: Bool { view?.isUpdating == true }
    private(set) lazy var headers = ChatHistoryHeaders(self)
    private(set) lazy var photos = ChatHistoryPhotos(self)
    private(set) lazy var empty = ChatHistoryEmpty(self)
    private var batchDepth = 0
    private var passesScroll = false
    private var needsUpdate = false
    private var published: [String: [Value]] = ["historyHeaders": [.null, .list([])], "historyPhotos": [.null, .list([])]]

    init(list: ChatLoomHistoryList) { self.list = list }

    func attach(to view: any LoomPageView, sources: ChatHistoryPinSources) {
        guard let list else { return }
        sources.pins = self
        self.view = view
        view.pinRows(to: list.root)
        view.onUnconsumedScrollWheel = { [weak self, weak list] event in
            guard let self, !passesScroll, let list, list.root.bounds.contains(list.root.convert(event.locationInWindow, from: nil)) else { return false }
            passesScroll = true
            defer { passesScroll = false }
            event.platformEvent.map { list.root.scrollPage(with: $0) }
            return true
        }
        update()
    }

    func update() { batch { photos.update(); headers.update() } }

    func batch(_ body: () -> Void) {
        batchDepth += 1; body(); batchDepth -= 1
        guard batchDepth == 0, needsUpdate else { return }
        needsUpdate = false
        if let view, !isUpdating { view.updateNow() }
    }

    func hold(animated: Bool = true) {
        holds += 1
        guard holds == 1 else { return }
        animatesChange = animated
        view?.holdRowPins()
    }

    func release(_ policy: LoomRowMotionPolicy?) {
        holds -= 1
        guard holds == 0 else { return }
        animatesChange = false
        view?.releaseRowPins(policy)
    }

    func move(animated: Bool, _ change: () -> Void) {
        hold(animated: animated)
        change()
        release(animated ? .chatHistory : nil)
    }

    func send(_ name: String, _ facts: [Value], _ extra: Value..., always: Bool = false) {
        guard let view, always || published[name] != facts else { return }
        if !always { published[name] = facts }
        view.dispatch(name, facts + extra)
        if batchDepth > 0 { needsUpdate = true } else if !isUpdating { view.updateNow() }
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool {
        headers.perform(name, arguments) || photos.perform(name, arguments) || empty.perform(name, arguments)
    }

    func owns(_ host: PlatformHost, at windowPoint: CGPoint) -> Bool {
        guard let view, host === view else { return false }
        let pressed = view.interactiveRegion(at: view.convert(windowPoint, from: nil))?.id
        return ["topic-press", "date:", "photo:"].contains { pressed?.hasPrefix($0) == true }
    }

    func protect(_ enabled: Bool) {
        view?.set("protected", .bool(enabled))
    }
}
