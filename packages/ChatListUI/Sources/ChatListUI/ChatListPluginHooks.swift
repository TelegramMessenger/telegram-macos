import AppKit
import LoomUI
import Postbox
import TelegramContext
import TGUIKit

public enum ChatListPluginHooks {
    public static var menu: ((any AccountContextProtocol, PeerId) -> [ContextMenuItem])?
    public static var hasBadges: ((any AccountContextProtocol) -> Bool)?
    public static var badge: ((any AccountContextProtocol, PeerId) -> NSView?)?
}

extension ChatListController {
    public func refreshPluginBadges() {
        loomRows?.refreshPluginBadges()
    }
}

final class ChatListPluginBadges {
    private weak var view: LoomView?
    private var observer: Int?
    private var badges: [String: NSView] = [:]
    private let make: (String) -> NSView?

    init(view: LoomView, make: @escaping (String) -> NSView?) {
        self.view = view
        self.make = make
        observer = view.addScrollObserver { [weak self] _ in self?.update() }
        DispatchQueue.main.async { [weak self] in self?.update() }
    }

    deinit {
        if let observer { view?.removeScrollObserver(observer) }
        for badge in badges.values { badge.removeFromSuperview() }
    }

    private func update() {
        guard let view else { return }
        var visible = Set<String>()
        for list in view.runtime.lazyForEaches {
            guard let rows = list.lazyRows else { continue }
            for index in list.renderedRange where rows.indices.contains(index) {
                guard visible.count < 22, let row = rows[index], let key = row.key.asString else { continue }
                let rect = view.renderedFrame(row)
                guard rect.height > 32, rect.width > 185, rect.intersects(view.bounds) else { continue }
                visible.insert(key)
                let overlay: NSView
                if let current = badges[key] {
                    overlay = current
                } else {
                    guard let badge = make(key) else { continue }
                    overlay = ChatListPluginBadgeHitBox(frame: badge.frame)
                    overlay.addSubview(badge)
                    view.addSubview(overlay, positioned: .above, relativeTo: nil)
                    badges[key] = overlay
                }
                overlay.frame.origin = NSPoint(x: rect.maxX - overlay.frame.width - 12, y: rect.minY + 5)
            }
        }
        for key in badges.keys where !visible.contains(key) { badges.removeValue(forKey: key)?.removeFromSuperview() }
    }
}

private final class ChatListPluginBadgeHitBox: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
