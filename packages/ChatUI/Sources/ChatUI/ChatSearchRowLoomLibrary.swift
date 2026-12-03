import AppAnalytics
import Cocoa
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatSearchRowButton {
    let id: String
    let image: CGImage?
    let enabled: Bool
    let label: String
}

enum ChatSearchCountAnimation {
    case none
    case appearance
    case text

    init(animated: Bool, previousTotal: Int, total: Int) {
        guard animated, total > 0 else {
            self = .none
            return
        }
        self = previousTotal == 0 ? .appearance : .text
    }
}

final class ChatSearchRowLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.search" }
    override class var childControlIds: Set<String> { ["prev", "next", "from", "calendar", "cancel"] }

    static let tagTokenCaps = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 17)
    static let tagEmojiSize = NSMakeSize(14, 14)
    static let textSlack: CGFloat = 4

    private var visibleCountMotion: (text: String, fadesIn: Bool, fadesText: Bool)?
    private var tokenEmoji: (fileId: Int64, image: CGImage?)?
    private let tokenEmojiDisposable = MetaDisposable()
    private var repush: (() -> Void)?
    private var tagBackground: (theme: ObjectIdentifier, size: NSSize, image: CGImage)?

    let fieldSlot = View()
    var handlers: [LoomChatHeaderAction: () -> Void] = [:]

    deinit {
        tokenEmojiDisposable.dispose()
    }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderClusterImages()
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["searchWidth": .double(0), "buttons": .list([]), "count": .string(""), "countShown": .bool(false), "tokens": .list([])])
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        element.style.image == "search:field" ? ChatPinnedNativeView(fieldSlot) : nil
    }

    private func emojiImage(_ tag: EmojiTag, context: any AccountContextProtocol) -> CGImage? {
        let fileId = tag.file.fileId.id
        if tokenEmoji?.fileId != fileId {
            tokenEmoji = (fileId, nil)
            let signal = ChatLoomDrawnWebpageMedia.emojiImage(tag.file, account: context.account, size: ChatSearchRowLoomView.tagEmojiSize, scale: System.backingScale, textColor: theme.colors.accent)
            tokenEmojiDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] image in
                guard let self, self.tokenEmoji?.fileId == fileId, let image else { return }
                self.tokenEmoji = (fileId, image)
                self.repush?()
            }))
        }
        return tokenEmoji?.image
    }

    private func tagTokenBackground(size: NSSize) -> CGImage? {
        let identity = ObjectIdentifier(theme)
        if let tagBackground, tagBackground.theme == identity, tagBackground.size == size {
            return tagBackground.image
        }
        let image = ChatSearchTagsLoom.background(base: TelegramThemeHooks.shared.image(.iconSearchInputTag), fill: theme.colors.accent, size: size, caps: ChatSearchRowLoomView.tagTokenCaps)
        tagBackground = image.map { (identity, size, $0) }
        return image
    }

    private func tokenRecords(_ tokens: [ChatSearchFieldToken], context: (any AccountContextProtocol)?) -> (records: [[String: Value]], buttons: [ChatHeaderClusterButton]) {
        var records: [[String: Value]] = []
        var buttons: [ChatHeaderClusterButton] = []
        var emojiLive = false
        for token in tokens {
            var record: [String: Value] = [
                "x": .double(Double(token.frame.minX)), "y": .double(Double(token.frame.minY)),
                "w": .double(Double(token.frame.width)), "h": .double(Double(token.frame.height)),
                "text": .string(token.text.trimmingCharacters(in: .whitespaces)), "bg": .string(""), "emoji": .string(""), "ex": .double(0), "ey": .double(0),
                "tw": .double(Double(token.kind == .peer ? ChatSearchView.peerTokenMaxWidth : token.frame.width + ChatSearchRowLoomView.textSlack)),
            ]
            switch token.kind {
            case .from:
                record["key"] = .string("from")
                record["kind"] = .string("from")
            case .peer:
                record["key"] = .string("peer")
                record["kind"] = .string("peer")
            case let .tag(tag):
                record["key"] = .string("tag")
                record["kind"] = .string("tag")
                buttons.append(ChatHeaderClusterButton(id: "token.tag.bg", image: tagTokenBackground(size: token.frame.size), label: "", value: ""))
                record["bg"] = .string("token.tag.bg")
                if let context {
                    emojiLive = true
                    if let image = emojiImage(tag, context: context) {
                        buttons.append(ChatHeaderClusterButton(id: "token.tag.emoji", image: image, label: "", value: ""))
                        record["emoji"] = .string("token.tag.emoji")
                    }
                }
                let scale = System.backingScale
                record["ex"] = .double(5)
                record["ey"] = .double(Double(floorToScreenPixels(scale, (token.frame.height - ChatSearchRowLoomView.tagEmojiSize.height) / 2)))
            }
            records.append(record)
        }
        if !emojiLive, tokenEmoji != nil {
            tokenEmoji = nil
            tokenEmojiDisposable.set(nil)
        }
        return (records, buttons)
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        handlers[action]?()
    }

    func update(searchWidth: CGFloat, leading: [ChatSearchRowButton], count: (text: String, width: CGFloat, textSize: NSSize, shown: Bool)?, trailing: [ChatSearchRowButton], tokens: [ChatSearchFieldToken] = [], context: (any AccountContextProtocol)? = nil, countAnimation: ChatSearchCountAnimation = .none) {
        if let count, count.width > 0 {
            if visibleCountMotion?.text != count.text {
                visibleCountMotion = (count.text,
                                      visibleCountMotion?.fadesIn ?? (countAnimation == .appearance),
                                      visibleCountMotion != nil && countAnimation == .text)
            }
        } else {
            visibleCountMotion = nil
        }
        let all = leading + trailing
        let token = tokenRecords(tokens, context: context)
        let allNames = (images as? ChatHeaderClusterImages)?.names(all.map { ChatHeaderClusterButton(id: $0.id, image: $0.image, label: $0.label, value: "") } + token.buttons) ?? []
        let names = Array(allNames.prefix(all.count))
        let tokenNames = Dictionary(zip(token.buttons.map(\.id), allNames.dropFirst(all.count)), uniquingKeysWith: { _, new in new })
        let tokenList: [Value] = token.records.map { record in
            var record = record
            for key in ["bg", "emoji"] {
                if case let .string(id)? = record[key], !id.isEmpty {
                    record[key] = .string(tokenNames[id] ?? "")
                }
            }
            return .record(record)
        }
        repush = tokens.isEmpty ? nil : { [weak self] in
            self?.update(searchWidth: searchWidth, leading: leading, count: count, trailing: trailing, tokens: tokens, context: context)
        }
        var list: [Value] = []
        let scale = System.backingScale
        for (button, name) in zip(all, names) {
            let size = button.image?.backingSize ?? .zero
            list.append(.record(["id": .string(button.id), "icon": .string(name), "w": .double(Double(size.width)), "h": .double(Double(size.height)),
                                 "y": .double(Double(floorToScreenPixels(scale, (40 - size.height) / 2))), "enabled": .bool(button.enabled), "label": .string(button.label)]))
            if button.id == leading.last?.id, let count, count.width > 0 {
                list.append(.record(["id": .string("count"), "w": .double(Double(count.width)), "h": .double(20), "fadeIn": .bool(visibleCountMotion?.fadesIn == true)]))
            }
        }
        push(.record([
            "searchWidth": .double(Double(searchWidth)),
            "buttons": .list(list),
            "count": .string(count?.text ?? ""),
            "countX": .double(Double(floorToScreenPixels(scale, ((count?.width ?? 0) - (count?.textSize.width ?? 0)) / 2))),
            "countY": .double(Double(floorToScreenPixels(scale, (20 - (count?.textSize.height ?? 0)) / 2))),
            "countShown": .bool(count?.shown ?? false),
            "countTextFade": .bool(visibleCountMotion?.fadesText == true),
            "tokens": .list(tokenList),
        ]))
    }
}

enum ChatSearchTagsLoom {
    static let chipHeight: CGFloat = 26
    static let stripHeight: CGFloat = 40
    static let emojiSize: CGFloat = 16
    static let tagCaps = NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 15)
    static let unlockCaps = NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 10)

    static func make(_ chatInteraction: ChatInteraction, frame: NSRect, document: ChatHeaderDocumentView? = nil) -> ChatSearchTagsLoomView? {
        guard let environment = ChatHeaderLoomPanels.environment(chatInteraction) else { return nil }
        return ChatSearchTagsLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: frame, document: document)
    }

    static func centerY(_ height: CGFloat, in container: CGFloat) -> CGFloat {
        round((container - height) / 2)
    }

    static func measure(_ string: String, color: NSColor) -> NSSize {
        let layout = TextViewLayout(.initialize(string: string, color: color, font: .normal(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize
    }

    static func background(base: NSImage = TelegramThemeHooks.shared.image(.iconSavedMessagesPremiumTag), fill: NSColor, size: NSSize, caps: NSEdgeInsets) -> CGImage? {
        guard let tinted = generateTintedImage(image: base._cgImage, color: fill) else { return nil }
        let image = NSImage(cgImage: tinted, size: base.size)
        return generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.drawInRect(rect: CGRect(origin: .zero, size: size), withCapInsets: caps)
            NSGraphicsContext.restoreGraphicsState()
        })
    }

    static func label(_ tag: EmojiTag) -> String {
        if let title = tag.tag.title, !title.isEmpty {
            return title
        }
        if !tag.emoji.isEmpty {
            return tag.emoji
        }
        if let alt = tag.file.customEmojiText, !alt.isEmpty {
            return alt
        }
        return L.voiceOver.messageSelectionButtonTag
    }

    static func value(_ tag: EmojiTag, selected: Bool) -> String {
        [selected ? L.voiceOver.commonSelected : nil, tag.tag.count > 0 ? "\(tag.tag.count)" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

final class ChatSearchTagsLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.searchtags" }

    private var tags: [EmojiTag] = []
    private var selected: [EmojiTag] = []
    private var context: (any AccountContextProtocol)?
    private var analyticsContext: AnalyticsContext?
    private var callback: ((EmojiTag?) -> Void)?
    private var emojis: [Int64: AnimationLayerContainer] = [:]
    private var backgrounds: [String: CGImage] = [:]
    private var backgroundTheme: ObjectIdentifier?

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderClusterImages()
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["chips": .list([]), "premium": .bool(false)])
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        let name = element.style.image
        guard name.hasPrefix("searchtag:"), let fileId = Int64(name.dropFirst("searchtag:".count)), let view = emojis[fileId] else { return nil }
        return ChatPinnedNativeView(view)
    }

    private func background(_ key: String, fill: NSColor, size: NSSize, caps: NSEdgeInsets) -> CGImage? {
        let identity = ObjectIdentifier(theme)
        if backgroundTheme != identity {
            backgroundTheme = identity
            backgrounds.removeAll()
        }
        let cacheKey = "\(key)|\(size.width)x\(size.height)"
        if let image = backgrounds[cacheKey] {
            return image
        }
        let image = ChatSearchTagsLoom.background(fill: fill, size: size, caps: caps)
        backgrounds[cacheKey] = image
        return image
    }

    private func emoji(_ tag: EmojiTag, enabled: Bool, context: any AccountContextProtocol) {
        let fileId = tag.file.fileId.id
        let view: AnimationLayerContainer
        if let current = emojis[fileId] {
            view = current
        } else {
            view = AnimationLayerContainer(frame: NSMakeRect(0, 0, ChatSearchTagsLoom.emojiSize, ChatSearchTagsLoom.emojiSize))
            let layer = InlineStickerItemLayer(account: context.account, file: tag.file, size: SearchEmojiTagBadge.emojiSize, playPolicy: .framesCount(1))
            view.updateLayer(layer, isLite: TelegramUtilsHooks.shared.isLite(.emoji), animated: false)
            emojis[fileId] = view
        }
        view.alphaValue = enabled ? 1 : 0.8
    }

    func update(tags: [EmojiTag], selected: [EmojiTag], context: any AccountContextProtocol, analyticsContext: AnalyticsContext, callback: @escaping (EmojiTag?) -> Void) {
        if analyticsContext.isExcluded {
            self.analyticsContext?.scope?.exclude()
        }
        self.tags = tags
        self.selected = selected
        self.context = context
        self.analyticsContext = analyticsContext
        self.callback = callback
        rebuild()
    }

    private func rebuild() {
        guard let context, let icons = images as? ChatHeaderClusterImages else { return }
        let enabled = context.isPremium
        var buttons: [ChatHeaderClusterButton] = []
        var chips: [[String: Value]] = []
        let textHeight = ChatSearchTagsLoom.measure("A", color: theme.colors.text).height
        let textY = Double(ChatSearchTagsLoom.centerY(textHeight, in: ChatSearchTagsLoom.chipHeight))

        if !enabled {
            let unlock = L.savedMessages.tagsUnlock
            let size = ChatSearchTagsLoom.measure(unlock, color: theme.colors.accent)
            let lock = theme.icons.chat_search_premium_lock
            let width = size.width + 45
            let bg = background("unlock", fill: theme.colors.accent.withAlphaComponent(0.2), size: NSMakeSize(width, ChatSearchTagsLoom.chipHeight), caps: ChatSearchTagsLoom.unlockCaps)
            buttons.append(ChatHeaderClusterButton(id: "unlock.bg", image: bg, label: "", value: ""))
            buttons.append(ChatHeaderClusterButton(id: "unlock.lock", image: lock, label: "", value: ""))
            chips.append([
                "key": .string("unlock"),
                "kind": .string("unlock"),
                "w": .double(Double(width)),
                "bg": .string("unlock.bg"),
                "lock": .string("unlock.lock"),
                "lockW": .double(Double(lock.backingSize.width)),
                "lockH": .double(Double(lock.backingSize.height)),
                "lockY": .double(Double(ChatSearchTagsLoom.centerY(lock.backingSize.height, in: ChatSearchTagsLoom.chipHeight))),
                "title": .string(unlock),
                "titleX": .double(Double(4 + lock.backingSize.width + 4)),
                "textY": .double(Double(ChatSearchTagsLoom.centerY(size.height, in: ChatSearchTagsLoom.chipHeight))),
                "count": .string(""),
                "countX": .double(0),
                "emoji": .string(""),
                "emojiY": .double(0),
                "selected": .bool(false),
                "enabled": .bool(true),
                "label": .string(unlock),
                "value": .string(""),
            ])
        }

        var live: Set<Int64> = []
        for (index, tag) in tags.enumerated() {
            let isSelected = selected.contains(tag)
            let color = isSelected ? theme.colors.underSelectedColor : theme.colors.grayText
            let title = tag.tag.title
            let titleSize = title.map { ChatSearchTagsLoom.measure($0, color: color) }
            let count = tag.tag.count > 0 ? "\(tag.tag.count)" : nil
            let countSize = count.map { ChatSearchTagsLoom.measure($0, color: color) }
            let width = 30 + (titleSize.map { $0.width + 5 } ?? 0) + (countSize.map { $0.width + 10 } ?? 0)
            let emojiMaxX: CGFloat = 5 + ChatSearchTagsLoom.emojiSize
            let titleX = emojiMaxX + 5
            let countX = (titleSize.map { titleX + $0.width } ?? emojiMaxX) + 5
            let fill = isSelected ? theme.colors.accent.withAlphaComponent(0.6) : theme.colors.listBackground.withAlphaComponent(0.25)
            let bgId = "tag.bg.\(index)"
            buttons.append(ChatHeaderClusterButton(id: bgId, image: background(isSelected ? "selected" : "normal", fill: fill, size: NSMakeSize(width, ChatSearchTagsLoom.chipHeight), caps: ChatSearchTagsLoom.tagCaps), label: "", value: ""))
            emoji(tag, enabled: enabled, context: context)
            live.insert(tag.file.fileId.id)
            chips.append([
                "key": .string(String(tag.file.fileId.id)),
                "kind": .string("tag"),
                "w": .double(Double(width)),
                "bg": .string(bgId),
                "lock": .string(""),
                "lockW": .double(0),
                "lockH": .double(0),
                "lockY": .double(0),
                "title": .string(title ?? ""),
                "titleX": .double(Double(titleX)),
                "textY": .double(textY),
                "count": .string(count ?? ""),
                "countX": .double(Double(countX)),
                "emoji": .string("searchtag:\(tag.file.fileId.id)"),
                "emojiY": .double(Double(ChatSearchTagsLoom.centerY(ChatSearchTagsLoom.emojiSize, in: ChatSearchTagsLoom.chipHeight))),
                "selected": .bool(isSelected),
                "enabled": .bool(enabled),
                "label": .string(ChatSearchTagsLoom.label(tag)),
                "value": .string(ChatSearchTagsLoom.value(tag, selected: isSelected)),
            ])
        }
        emojis = emojis.filter { live.contains($0.key) }

        var premium: [String: Value] = ["shown": .bool(false)]
        if chips.isEmpty {
            let first = L.chatHeader.searchAddTags
            let second = L.chatHeader.searchAddTagsSecond
            let firstSize = ChatSearchTagsLoom.measure(first, color: theme.colors.accent)
            let secondSize = ChatSearchTagsLoom.measure(second, color: theme.colors.grayText)
            let chevron = theme.icons.chat_search_chevron
            let tagSize = NSMakeSize(firstSize.width + 6, 22)
            buttons.append(ChatHeaderClusterButton(id: "premium.bg", image: background("premium", fill: theme.colors.accent.withAlphaComponent(0.2), size: tagSize, caps: ChatSearchTagsLoom.unlockCaps), label: "", value: ""))
            buttons.append(ChatHeaderClusterButton(id: "premium.chevron", image: chevron, label: "", value: ""))
            let secondX = 30 + firstSize.width + 16
            premium = [
                "shown": .bool(true),
                "title": .string(first),
                "titleY": .double(Double(ChatSearchTagsLoom.centerY(firstSize.height, in: ChatSearchTagsLoom.stripHeight))),
                "bg": .string("premium.bg"),
                "bgW": .double(Double(tagSize.width)),
                "bgY": .double(Double(ChatSearchTagsLoom.centerY(tagSize.height, in: ChatSearchTagsLoom.stripHeight))),
                "second": .string(second),
                "secondX": .double(Double(secondX)),
                "secondY": .double(Double(ChatSearchTagsLoom.centerY(secondSize.height, in: ChatSearchTagsLoom.stripHeight))),
                "chevron": .string("premium.chevron"),
                "chevronX": .double(Double(secondX + secondSize.width + 5)),
                "chevronY": .double(Double(ChatSearchTagsLoom.centerY(chevron.backingSize.height, in: ChatSearchTagsLoom.stripHeight) + 1)),
                "chevronW": .double(Double(chevron.backingSize.width)),
                "chevronH": .double(Double(chevron.backingSize.height)),
                "label": .string(first + " " + second),
            ]
        }

        let names = icons.names(buttons)
        let byId = Dictionary(zip(buttons.map(\.id), names), uniquingKeysWith: { _, new in new })
        func resolve(_ record: [String: Value], _ keys: [String]) -> Value {
            var record = record
            for key in keys {
                if case let .string(id)? = record[key], !id.isEmpty {
                    record[key] = .string(byId[id] ?? "")
                }
            }
            return .record(record)
        }
        push(.record([
            "chips": .list(chips.map { resolve($0, ["bg", "lock"]) }),
            "premium": resolve(premium, ["bg", "chevron"]),
        ]))
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        rebuild()
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let context else { return }
        if action == .unlockSearchTags {
            callback?(nil)
            return
        }
        if action == .searchTagsPremium {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            AppActions.perform(.featureShowSavedTagsPremiumBoarding, context, (origin, { [weak self] in self }))
            return
        }
        guard let key = arguments.first?.text, let fileId = Int64(key),
              let tag = tags.first(where: { $0.file.fileId.id == fileId }) else { return }
        switch action {
        case .selectSearchTag:
            guard context.isPremium else { return }
            callback?(tag)
        case .searchTagMenu:
            guard let event = menuEvent() else { return }
            let analytics = analyticsContext ?? Analytics.shared.unresolvedContext()
            let menu = ContextMenu()
            menu.addItem(ContextMenuItem(tag.tag.title != nil ? L.chat.reactionContextEditTag : L.chat.reactionContextAddLabel, handler: {
                ChatNavigationHooks.shared.showEditTagLabelObserved(context, tag.tag.reaction, tag.tag.title, context.window, analyticsContext: analytics, entry: .searchTagMenu)
            }, itemImage: MenuAnimation.menu_tag_rename.value))
            AppMenu.show(menu: menu, event: event, for: menuAnchor)
        default:
            break
        }
    }
}
