import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import Localization
import TelegramTheme
import PeerAvatarHooks
import FeatureNavigation
import InputDataUI
import InputView
import InlineStickerLayer
import LoomCore
import LoomTelegram

public enum BusinessQuickReplyLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = QuickRepliesStore(context)
        libraries.implementSource("quickReplies.list") { _, _, update in
            store.subscribe(update)
        }
        libraries.implementAction("quickReplies.open") { args, _ in
            guard args.count == 1 else { return }
            store.open(args[0].text)
        }
        libraries.implementAction("quickReplies.add") { _, _ in
            store.name(nil)
        }
        libraries.implementAction("quickReplies.editName") { args, _ in
            guard args.count == 1 else { return }
            store.name(args[0].text)
        }
        libraries.implementAction("quickReplies.remove") { args, _ in
            guard args.count == 1 else { return }
            store.remove(args[0].text)
        }
        libraries.implementAction("quickReplies.reorder") { args, _ in
            guard args.count == 1 else { return }
            store.reorder((args[0].asList ?? []).map(\.text))
        }
        implementCleanName(libraries)
        return libraries
    }

    public static func images(context: any AccountContextProtocol) -> any FeaturePeerAvatarSource {
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(10) })
        if let peer = context.myPeer {
            avatars.update([peer])
        }
        return avatars
    }

    static func implementCleanName(_ libraries: LoomLibraries) {
        libraries.implement("quickReplies.cleanName") { args in
            .string((args.first?.text ?? "").trimmingCharacters(in: CharacterSet.alphanumerics.inverted))
        }
    }

    public static func limit(_ items: [String], configured: Int32) -> Int {
        var limit = Int(configured) - 2
        if items.contains(where: { $0 == "greeting" || $0 == "_greeting" }) { limit += 1 }
        if items.contains(where: { $0 == "away" || $0 == "_away" }) { limit += 1 }
        return limit
    }

    public static func spans(shortcut: String, text: NSAttributedString) -> Value {
        let prefix: Value = .record(["text": .string("/\(shortcut) "), "color": .string("text")])
        return .list(Array(([prefix] + previewSpans(text)).prefix(LoomSpans.maxSpans)))
    }

    public static func previewSpans(_ text: NSAttributedString) -> [Value] {
        let string = text.string as NSString
        let base = LoomContextMenuRecords.hex(theme.chatList.grayTextColor)
        var out: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attrs, range, _ in
            var record: [String: Value] = ["text": .string(string.substring(with: range))]
            if let item = attrs[TextInputAttributes.embedded] as? InlineStickerItem, case let .attribute(emoji) = item.source {
                record["emoji"] = .string("\(emoji.fileId)")
            }
            if let color = attrs[.foregroundColor] as? NSColor {
                let value = LoomContextMenuRecords.hex(color)
                if value != base { record["color"] = .string(value) }
            }
            if let font = attrs[.font] as? NSFont {
                if let weight = LoomContextMenuRecords.weight(font) { record["weight"] = .string(weight) }
                if font.fontDescriptor.symbolicTraits.contains(.italic) { record["italic"] = .bool(true) }
                if font.isFixedPitch { record["mono"] = .bool(true) }
            }
            if ((attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0) != 0 { record["strike"] = .bool(true) }
            if attrs[TextInputAttributes.spoiler] != nil { record["spoiler"] = .bool(true) }
            out.append(.record(LoomRecord(record)))
        }
        return out
    }
}

private final class QuickRepliesStore {
    private let context: any AccountContextProtocol
    private let disposable = DisposableSet()
    private var items: [ShortcutMessageList.Item] = []
    private var ready = false
    private var value: Value = .null
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    init(_ context: any AccountContextProtocol) {
        self.context = context
        disposable.add(context.engine.accountData.keepShortcutMessageListUpdated().startStrict())
        disposable.add((context.engine.accountData.shortcutMessageList(onlyRemote: false) |> deliverOnMainQueue).startStrict(next: { [weak self] list in
            guard let self else { return }
            self.items = list.items
            self.ready = true
            self.value = self.record()
            for subscriber in self.subscribers.values { subscriber(self.value) }
        }))
    }

    deinit {
        disposable.dispose()
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        if ready { update(value) }
        return { [weak self] in self?.subscribers[id] = nil }
    }

    private func record() -> Value {
        let configured = context.appConfiguration.getGeneralValue("quick_replies_limit", orElse: 20)
        let limit = BusinessQuickReplyLoomLibrary.limit(items.map(\.shortcut), configured: configured)
        let rows: [Value] = items.map { item in
            let topMessage = item.topMessage._asMessage()
            let text = AppActions.perform(.featureChatListMessagePreview, context, topMessage) ?? NSAttributedString(string: topMessage.text)
            return .record([
                "id": .string(item.shortcut),
                "spans": BusinessQuickReplyLoomLibrary.spans(shortcut: item.shortcut, text: text),
                "more": .int(max(0, item.totalCount - 1)),
            ])
        }
        return .record([
            "ready": .bool(true),
            "limit": .int(limit),
            "avatar": .string(FeaturePeerAvatars.name(context.peerId)),
            "items": .list(rows),
        ])
    }

    func open(_ shortcut: String) {
        let id = items.first(where: { $0.shortcut == shortcut })?.id
        let messages = AutomaticBusinessMessageSetupChatContents(context: context, kind: .quickReplyMessageInput(shortcut: shortcut), shortcutId: id)
        AppActions.perform(.businessOpenCustomChat, context, (.customChatContents(contents: messages), nil))
    }

    func name(_ shortcut: String?) {
        let names = items.map { Value.string($0.shortcut) }
        guard let modal = LoomScreens.controller(
            "business.quickreplyname",
            context: context,
            state: ["name": .string(shortcut ?? ""), "initial": .string(shortcut ?? ""), "names": .list(names)],
            onResult: { [weak self] value in
                guard let self else { return }
                let name = value.text
                guard !name.isEmpty else { return }
                if let shortcut {
                    if name != shortcut, let id = self.items.first(where: { $0.shortcut == shortcut })?.id {
                        self.context.engine.accountData.editMessageShortcut(id: id, shortcut: name)
                    }
                } else {
                    self.open(name)
                }
            }
        ) as? LoomModalController else { return }
        modal.screen.titleText = shortcut == nil ? L.business.quickReplyAddInfo : L.business.quickReplyEditInfo
        showModal(with: modal, for: context.window)
    }

    func remove(_ shortcut: String) {
        guard let id = items.first(where: { $0.shortcut == shortcut })?.id else { return }
        context.engine.accountData.deleteMessageShortcuts(ids: [id])
    }

    func reorder(_ shortcuts: [String]) {
        let ids = shortcuts.compactMap { name in items.first(where: { $0.shortcut == name })?.id }
        context.engine.accountData.reorderMessageShortcuts(ids: ids, completion: {})
    }
}

enum QuickReplyNameLibrary {
    static func make() -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        BusinessQuickReplyLoomLibrary.implementCleanName(libraries)
        return libraries
    }
}
