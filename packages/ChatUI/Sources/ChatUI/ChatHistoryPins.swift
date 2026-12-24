import ChatDrawnRows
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

    static func claims(_ element: Element) -> Bool { ChatLoomDrawnService.topicEmojiKey(element.style.image) != nil || ChatEmptyPeerItem.claims(element) }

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
    private(set) var isHeld = false
    private(set) var animatesChange = false
    private(set) lazy var headers = ChatHistoryHeaders(self)
    private(set) lazy var photos = ChatHistoryPhotos(self)
    private(set) lazy var empty = ChatHistoryEmpty(self)
    private var published: [String: [Value]] = [:]

    init(list: ChatLoomHistoryList) { self.list = list }

    func attach(to view: LoomView, sources: ChatHistoryPinSources) {
        guard let list else { return }
        sources.pins = self
        self.view = view
        view.pinRows(to: list.root)
        view.onUnconsumedScrollWheel = { [weak list] event in
            guard let list, let scroll = list.scrollElement, list.view.bounds.contains(list.view.convert(event.locationInWindow, from: nil)) else { return false }
            list.root.scrollWheel(with: event, scrolling: scroll)
            return true
        }
        update()
    }

    func update() {
        photos.update()
        headers.update()
    }

    func hold(animated: Bool = true) {
        isHeld = true
        animatesChange = animated
        view?.holdRowPins()
    }

    func release(_ policy: LoomRowMotion.Policy?) {
        isHeld = false
        animatesChange = false
        view?.releaseRowPins(duration: policy?.duration ?? 0, timing: (policy ?? .chatHistory).timing)
    }

    func move(animated: Bool, _ change: () -> Void) {
        guard !isHeld else { return change() }
        hold(animated: animated)
        change()
        release(animated ? .chatHistory : nil)
    }

    func send(_ name: String, _ facts: [Value], _ extra: Value...) {
        guard let view, published[name] != facts else { return }
        published[name] = facts
        view.runtime.handle(name, facts + extra)
        if !view.isUpdating { view.updateNow() }
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool {
        headers.perform(name, arguments) || photos.perform(name, arguments) || empty.perform(name, arguments)
    }

    func owns(_ host: PlatformHost) -> Bool {
        if photos.shows(host) { return true }
        guard let view, host === view, let event = Platform.current.input.currentEvent,
              let element = view.interactiveElement(at: view.convert(event.locationInWindow, from: nil)) else { return false }
        return sequence(first: element, next: \.parent).contains { $0.style.id == "screen.pins" }
    }

    func protect(_ enabled: Bool) {
        if let view { for id in ["screen.pins", "screen.empty"] { Hosts.current.protectFromCapture(view, element: id, enabled) } }
        photos.protect(enabled)
    }
}
