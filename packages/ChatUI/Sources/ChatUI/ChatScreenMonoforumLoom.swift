import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

protocol ChatMonoforumColumn: NSView {
    func set(items: [MonoforumItem], selected: Int64?, chatInteraction: ChatInteraction, animated: Bool)
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition)
}

extension MonoforumVerticalView: ChatMonoforumColumn {}

final class ChatScreenMonoforumView: View, ChatMonoforumColumn {
    private var screen: LoomEmbeddedScreen?
    private var images: ChatScreenMonoforumImages?
    private let natives = ChatScreenNatives()
    private let session = ChatScreenMonoforumSession()
    private var record: [String: Value] = [:]

    init?(frame frameRect: NSRect, chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        backgroundColor = .clear
        let images = ChatScreenMonoforumImages(account: context.account)
        let natives = self.natives
        let libraries = ChatScreenMonoforumLoomLibrary.make(session)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.monoforum", bundle: .module), environment: environment, account: context as AnyObject, frame: bounds, state: ["m": ChatScreenMonoforumView.empty(bounds.size)], libraries: libraries, images: images, media: { element, _ in
            natives.controls[element.style.image]
        }) else { return nil }
        self.screen = screen
        self.images = images
        session.view = self
        session.loomView = screen.view
        session.chatInteraction = chatInteraction
        screen.view.frame = bounds
        addSubview(screen.view)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func empty(_ size: NSSize) -> Value {
        .record(LoomRecord([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "toggle": .string(""),
            "toggleW": .double(0),
            "toggleH": .double(0),
            "showToggle": .bool(true),
            "rows": .list([]),
            "movable": .list([.int(0), .int(0)]),
            "fade": .double(Double(fade(size.height))),
        ]))
    }

    static func fade(_ height: CGFloat) -> CGFloat {
        max(0, 1 - ChatScreenMonoforum.fadeHeight / max(1, height))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let screen, !isHidden, frame.contains(point) else { return nil }
        return screen.view
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        if let chatInteraction = session.chatInteraction {
            set(items: session.items, selected: session.selectedId, chatInteraction: chatInteraction, animated: false)
        }
    }

    func set(items: [MonoforumItem], selected: Int64?, chatInteraction: ChatInteraction, animated: Bool) {
        guard let images else { return }
        session.chatInteraction = chatInteraction
        session.items = items
        session.selectedId = selected
        let column = ChatScreenMonoforum.column(items: items, selected: selected, chatInteraction: chatInteraction, size: frame.size, images: images, existing: natives.controls)
        natives.controls = column.controls
        session.pinned = column.range.pinned
        session.lo = column.range.lo
        record = column.record
        push(animated: animated)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let screen else { return }
        transition.updateFrame(view: screen.view, frame: NSRect(origin: .zero, size: size))
        guard !record.isEmpty else { return }
        record["w"] = .double(Double(size.width))
        record["h"] = .double(Double(size.height))
        record["fade"] = .double(Double(ChatScreenMonoforumView.fade(size.height)))
        push(animated: transition.isAnimated)
    }

    private var pushed: Value?

    private func push(animated: Bool) {
        guard let screen else { return }
        let value = Value.record(LoomRecord(record))
        guard value != pushed else { return }
        pushed = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [value])
        screen.view.updateNow()
        CATransaction.commit()
    }
}
