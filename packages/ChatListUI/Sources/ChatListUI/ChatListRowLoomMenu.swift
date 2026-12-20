import Cocoa
import TGUIKit
import TelegramTheme
import LocalAnimations
import InlineStickerLayer
import LoomCore
import LoomUI
import InputDataUI
import ShortPeerRow
import TelegramContext
import PremiumStatusViews

public final class ChatListRowLoomMenu {
    private let bridge = LoomContextMenuRecords(icon: ChatListRowLoomMenu.icon, spans: ChatListRowLoomMenu.rowSpans, custom: { item in
        if item is ChatListFolderMenuItem { return ChatListRowLoomMenu.folderRecord(item) }
        guard let birthday = item as? ChatListBirthdayMenuItem else { return nil }
        var fields: [String: Value] = ["title": .string(birthday.title), "image": .string(LoomPeerAvatars.name(birthday.peer.id))]
        if let size = birthday.nameMarkSize {
            fields["nameMark"] = .record([
                "source": .string(LoomEmojiStatusLayer.prefix + String(birthday.peer.id.toInt64())),
                "width": .double(size.width),
                "height": .double(size.height),
                "label": .string(PremiumStatusControl.accessibilityLabel(birthday.peer, left: false) ?? ""),
            ])
        }
        return fields
    })
    private var presentationRevision = 0

    public init() {}

    public func records(_ items: [ContextMenuItem]) -> Value? {
        bridge.records(items)
    }

    public var rejection: String? {
        bridge.rejection
    }

    func present(_ items: [ContextMenuItem], in view: LoomView, options: LoomMenuOptions, show: (Value) -> Void) {
        guard !items.isEmpty, view.window != nil, !contextMenuOnScreen(), let records = records(items) else { return }
        presentationRevision &+= 1
        let revision = presentationRevision
        var options = options
        let onClose = options.onClose
        options.onClose = { [weak self] in
            onClose?()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentationRevision == revision else { return }
                _ = self.bridge.records([])
            }
        }
        view.withMenu(options) { show(records) }
        if !LoomMenuPresenter.isShown { _ = bridge.records([]) }
    }

    public func pick(_ id: Value) {
        bridge.pick(id)
    }

    public func hover(_ id: Value) {
        _ = bridge.hover(id)
    }

    public static func icon(_ item: ContextMenuItem) -> String? {
        (item.itemImage?(theme.colors.text, item) as? AppMenuAnimatedImage)?.localSticker.rawValue
    }

    public static func spans(_ attributed: NSAttributedString) -> Value {
        LoomContextMenuRecords.spans(attributed, emoji: InlineStickerItem.loomEmojiId)
    }

    private static func rowSpans(_ attributed: NSAttributedString) -> Value {
        LoomContextMenuRecords.spans(attributed, emoji: menuEmojiId)
    }

    private static func menuEmojiId(_ value: Any) -> String? {
        guard let id = InlineStickerItem.loomEmojiId(value) else { return nil }
        if case .framesCount(1)? = (value as? InlineStickerItem)?.playPolicy { return id + ":still" }
        return id
    }

    static func folderRecord(_ item: ContextMenuItem) -> [String: Value]? {
        var record: [String: Value] = [
            "title": .string(item.richTitle?.string ?? item.title),
            "destructive": .bool(item.itemMode == .destruct),
            "checked": .bool(item.state == .on),
        ]
        if item.itemImage != nil {
            guard let name = icon(item) else { return nil }
            record["icon"] = .string(name)
        }
        if let attributed = item.richTitle {
            record["spans"] = rowSpans(attributed)
        }
        if !item.isEnabled {
            record["enabled"] = .bool(false)
        }
        return record
    }

    static func folderCaption(_ attributed: NSAttributedString, context: any AccountContextProtocol) -> NSView {
        var attachments: [(range: NSRange, id: String)] = []
        let range = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttribute(TextInputAttributes.embedded, in: range) { value, range, _ in
            if let value, let id = menuEmojiId(value) {
                attachments.append((range, id))
            }
        }
        let view = ChatListPassiveTextView(frame: .zero)
        if !attachments.isEmpty {
            let color = attributed.attribute(.foregroundColor, at: attributed.length - 1, effectiveRange: nil) as? NSColor
            view.images = emojiImages(context: context, tint: color?.cgColor)
        }
        let layout = ChatListPassiveTextLayout(attributed, width: .greatestFiniteMagnitude, attachments: attachments)
        view.update(layout.host)
        return view
    }

    public static func emojiImages(context: any AccountContextProtocol, tint: CGColor? = nil) -> LoomImagePipeline {
        let images = LoomImagePipeline()
        images.inlineMediaFactory = { [weak context] id, size, defaultTint in
            guard let context else { return nil }
            let animated = !id.hasSuffix(":still")
            let fileId = animated ? id : String(id.dropLast(":still".count))
            return LoomAnimatedEmoji.make(fileId, size: size, tint: tint ?? defaultTint, context: context, animated: animated)
        }
        return images
    }

    static func configureMedia(in options: inout LoomMenuOptions, for items: [ContextMenuItem], context: any AccountContextProtocol) {
        let images = emojiImages(context: context)
        options.images = images
        let peers = items.compactMap { ($0 as? ChatListBirthdayMenuItem)?.peer }
        guard !peers.isEmpty else { return }
        let avatars = LoomPeerAvatars(account: context.account, fallback: images)
        avatars.replacePeers(peers)
        options.images = avatars
        options.layers = { [weak context, weak avatars] element in
            guard let context else { return nil }
            return LoomEmojiStatusLayer.make(element, avatars: avatars, context: context)
        }
    }
}

final class ChatListFolderMenuItem: ContextMenuItem {
    override var rowFields: [String: Any] {
        ["spansTop": 0]
    }
}
