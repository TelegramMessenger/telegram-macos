import ChatMessageContent
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices

final class ChatHistoryPinSources: LoomRoutedImages {
    static let photoPrefix = "pin:"
    weak var pins: ChatHistoryPins?
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    static func claims(_ element: any LoomMediaSlot) -> Bool { element.image.hasPrefix(ChatLoomAvatarVideo.prefix) || ChatLoomDrawnService.topicEmojiKey(element.image) != nil || ChatEmptyPeerItem.claims(element) }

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
    private(set) weak var view: LoomView?
    private var holds = 0
    private(set) var animatesChange = false
    private(set) lazy var headers = ChatHistoryHeaders(self)
    private(set) lazy var photos = ChatHistoryPhotos(self)
    private(set) lazy var empty = ChatHistoryEmpty(self)
    private var batchDepth = 0
    private var needsUpdate = false
    private var published: [String: [Value]] = ["historyHeaders": [.null, .list([])], "historyPhotos": [.null, .list([])]]

    init(list: ChatLoomHistoryList) { self.list = list }

    func attach(to view: LoomView, sources: ChatHistoryPinSources) {
        guard let list else { return }
        sources.pins = self
        self.view = view
        view.pinRows(to: list.root)
        view.onUnconsumedScrollWheel = { [weak list] event in
            guard let list, let scroll = list.scrollElement, list.view.bounds.contains(list.view.convert(event.locationInWindow, from: nil)) else { return false }
            event.platformEvent.map { list.root.scroll($0, in: scroll) }
            return true
        }
        update()
    }

    func update() { batch { photos.update(); headers.update() } }

    func batch(_ body: () -> Void) {
        batchDepth += 1; body(); batchDepth -= 1
        guard batchDepth == 0, needsUpdate else { return }
        needsUpdate = false
        if let view, !view.isUpdating { view.updateNow() }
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
        if batchDepth > 0 { needsUpdate = true } else if !view.isUpdating { view.updateNow() }
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool {
        headers.perform(name, arguments) || photos.perform(name, arguments) || empty.perform(name, arguments)
    }

    func owns(_ host: PlatformHost) -> Bool {
        guard let view, host === view, let event = Platform.current.input.currentEvent,
              let element = view.interactiveElement(at: view.convert(event.locationInWindow, from: nil)) else { return false }
        return sequence(first: element, next: \.parent).contains { $0.style.id == "screen.pins" }
    }

    func protect(_ enabled: Bool) {
        if let view { for id in ["screen.pins", "screen.empty"] { Hosts.current.protectFromCapture(view, element: id, enabled) } }
    }
}
