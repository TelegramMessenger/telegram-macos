import Cocoa
import AvatarUI
import ChatHistoryModel
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaPlayer
import TelegramMediaUtils
import TelegramTheme
import HostedRows
import TGUIKit

protocol ChatLoomDrawnCardMediaContent: AnyObject {
    var view: NSView { get }
    func apply(_ item: HostedRowItem, size: NSSize)
    func setPlaying(_ playing: Bool)
}

extension ChatLoomDrawnCardMediaContent {
    func setPlaying(_ playing: Bool) {}
}

private final class ChatLoomDrawnCardMediaView: View {
    var windowChanged: (() -> Void)?
    var moved: (() -> Void)?

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        let changed = frame.origin != newOrigin
        super.setFrameOrigin(newOrigin)
        if changed { moved?() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { moved?() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowChanged?()
    }
}

final class ChatLoomDrawnCardMediaControl: LoomNativeControl {
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int
    private let container: ChatLoomDrawnCardMediaView
    private let content: ChatLoomDrawnCardMediaContent
    private var shown: ObjectIdentifier?
    private var shownSize: NSSize = .zero
    private var windowObservers: [NSObjectProtocol] = []
    private weak var observedWindow: NSWindow?
    private var lastPlaying: Bool?
    private static let live = NSHashTable<AnyObject>.weakObjects()

    static func make(owner: ChatLoomDrawnRows, source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(ChatLoomDrawnCard.sourcePrefix) else { return nil }
        let rest = source.dropFirst(ChatLoomDrawnCard.sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]),
              let families = owner.registration(for: key)?.families, !families.isDisjoint(with: .cards),
              let item = owner.rowItem?(key) else { return nil }
        let token = String(rest[rest.index(after: colon)...])
        guard let content = ChatLoomDrawnCard.mediaContent(token: token, item: item, size: size) else { return nil }
        return ChatLoomDrawnCardMediaControl(owner: owner, key: key, content: content, item: item, size: size)
    }

    private init(owner: ChatLoomDrawnRows, key: Int, content: ChatLoomDrawnCardMediaContent, item: HostedRowItem, size: NSSize) {
        self.owner = owner
        self.key = key
        self.content = content
        self.container = ChatLoomDrawnCardMediaView(frame: NSRect(origin: .zero, size: size))
        container.backgroundColor = .clear
        container.layer?.masksToBounds = false
        container.isEventLess = true
        content.view.frame = container.bounds
        container.addSubview(content.view)
        container.windowChanged = { [weak self] in self?.updatePlayback() }
        container.moved = { [weak self] in self?.updatePlayback() }
        Self.live.add(self)
        apply(item, size: size)
    }

    deinit {
        content.setPlaying(false)
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var view: NSView { container }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if container.frame.size != element.frame.size { container.setFrameSize(element.frame.size) }
        guard let item = owner?.rowItem?(key) else { return }
        apply(item, size: element.frame.size)
        updatePlayback()
    }

    private func apply(_ item: HostedRowItem, size: NSSize) {
        content.view.frame = container.bounds
        guard shown != ObjectIdentifier(item) || shownSize != size else { return }
        shown = ObjectIdentifier(item)
        shownSize = size
        content.apply(item, size: size)
        updatePlayback()
    }

    private var isVisibleInList: Bool {
        guard let root = owner?.visual.displayView, container.window != nil, container.isDescendant(of: root) else { return container.window != nil }
        return container.convert(container.bounds, to: root).intersects(root.bounds)
    }

    static func refreshPlayback() {
        for control in live.allObjects {
            (control as? ChatLoomDrawnCardMediaControl)?.updatePlayback()
        }
    }

    private func updatePlayback() {
        let window = container.window
        if observedWindow !== window {
            windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
            windowObservers = []
            observedWindow = window
            if let window {
                for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                    windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        self?.updatePlayback()
                    })
                }
            }
        }
        let active = window.map { !$0.canBecomeKey || $0.isKeyWindow } ?? false
        let playing = active && isVisibleInList
        guard lastPlaying != playing else { return }
        lastPlaying = playing
        content.setPlaying(playing)
    }
}

extension ChatLoomDrawnCard {
    static func mediaContent(token: String, item: HostedRowItem, size: NSSize) -> ChatLoomDrawnCardMediaContent? {
        let parts = token.split(separator: ".", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "empty": return ChatLoomDrawnEmptyPeerMedia.content(argument: argument, item: item, size: size)
        case "activity": return ChatLoomDrawnActivityMedia.content(argument: argument, item: item, size: size)
        case "gift": return ChatLoomDrawnGiftMedia.content(argument: argument, item: item, size: size)
        case "action": return ChatLoomDrawnActionMedia.content(argument: argument, item: item, size: size)
        default: return nil
        }
    }
}
