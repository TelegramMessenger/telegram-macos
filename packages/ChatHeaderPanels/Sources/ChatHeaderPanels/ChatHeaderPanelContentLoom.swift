import Cocoa
import InputDataUI
import InlineStickerLayer
import LoomTelegram
import Strings
import ChatCore
import ChatHistoryModel
import InputView
import LoomCore
import LoomUI
import TelegramMedia
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors

final class ChatHeaderPanelContentImages: LoomImageSource {
    let named = ChatHeaderClusterImages()
    let media: LoomMediaImages
    var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
    weak var context: (any AccountContextProtocol)?

    init(fallback: LoomImageSource?, context: (any AccountContextProtocol)? = nil) {
        media = LoomMediaImages(fallback: fallback)
        self.context = context
    }

    func handles(_ name: String) -> Bool {
        named.handles(name) || media.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !named.handles(name) && media.appliesTransforms(name)
    }

    private func source(for name: String) -> LoomImageSource {
        named.handles(name) ? named : media
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name).loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name).loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    var inline: [String: (CGSize, CGColor) -> LoomInlineMedia?] = [:]

    func topic(id: Int64, file: TelegramMediaFile?, icon: Int64 = 0, context: any AccountContextProtocol) -> String {
        let key = file.map { "monoforum.topic.\(id).\($0.fileId.id)" } ?? "monoforum.emoji.\(icon)"
        inline[key] = { [weak context] size, tint in
            guard let context else { return nil }
            if let file { return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), tint: tint)) }
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: icon, file: nil, emoji: clown), size: size, playPolicy: .framesCount(1), tint: tint))
        }
        return key
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if let make = inline[id] { return make(size, tint) }
        if let emoji = emojis[id], let context {
            return ChatHeaderPanelsHooks.shared.makeAccessoryEmoji(emoji, size, NSColor(cgColor: tint) ?? theme.colors.text, context)
        }
        return media.inlineMedia(id, size: size, tint: tint)
    }
}

class ChatMediaPanel: ChatHeaderLoomPanelView {
    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        let context = chatInteraction.interactionContext
        return ChatHeaderPanelContentImages(fallback: (context as? LoomUIContextProviding)?.loomImages, context: context)
    }

}

final class ChatPinnedLoomView: ChatMediaPanel {
    override class var screenId: String { "chat.header.pinned" }
    private var current: ChatPinnedMessage?
    private var translation: ChatLiveTranslateContext.State.Result?
    private var motion = LoomRecord()
    private var replies: [ReplyLayerBinding] = []
    private var protected = false
    private var tasks: Bool { chatInteraction.mode.customChatContents != nil }

    private var call: TelegramMediaWebpageLoadedContent? {
        guard let page = current?.message?.media.first as? TelegramMediaWebpage, case let .Loaded(content) = page.content,
              content.type == "telegram_call" else { return nil }
        return content
    }

    private var button: ReplyMarkupButton? {
        guard let markup = current?.message?.replyMarkup, markup.hasButtons, markup.rows.count == 1,
              markup.rows[0].buttons.count == 1 else { return nil }
        return markup.rows[0].buttons.first
    }

    private var actions: LoomRecord {
        ["telegramCall": .bool(call != nil), "markupTitle": button.map { .string($0.title) } ?? .null]
    }

    override func prepare(_ state: ChatHeaderState, animated: Bool) {
        guard case let .pinned(message, language, _)? = state.pinnedValue else { return }
        let old = current, sameLanguage = translation == language
        current = message
        translation = language
        guard let next = document?.request("pinnedChange", actions.merging([
            "previous": .record(motion), "tasks": .bool(tasks), "total": .int(message.totalCount), "index": .int(message.index),
            "latest": .bool(message.isLatest), "previousLatest": old.map { .bool($0.isLatest) } ?? .null,
            "animated": .bool(animated), "changedMessage": .bool(old?.messageId != message.messageId), "sameTranslation": .bool(sameLanguage),
            "newer": .bool(old.map { message.messageId > $0.messageId } ?? false), "now": .double(CACurrentMediaTime()),
            "capture": animated && button == nil && call == nil ? capture("button", relativeTo: "open") : .null
        ])), let key = next["key"]?.asInt else { return }
        motion = next
        let previous = replies.last?.slot
        if old?.messageId != message.messageId || old?.message?.stableVersion != message.message?.stableVersion || !sameLanguage || previous == nil {
            bindReply(key)
        }
        if let previous, previous != key {
            Queue.mainQueue().after(0.2) { [weak self] in
                guard let self, let settled = self.document?.request("pinnedSettled", ["motion": .record(self.motion), "key": .int(key)]) else { return }
                self.motion = settled
                self.replies.removeAll { $0.slot == previous }
                self.push(self.stateRecord())
            }
        }
    }

    private func bindReply(_ key: Int) {
        guard let current, let images = images as? ChatHeaderPanelContentImages else { return }
        let ink = theme.colors.text
        let node = ReplyModel(message: nil, replyMessageId: current.messageId, context: chatInteraction.interactionContext,
            replyMessage: current.message, isPinned: true, presentation: .init(background: .clear, colors: .init(main: ink),
                enabledText: ink, disabledText: theme.colors.grayText, quoteIcon: theme.icons[.message_quote_accent], pattern: nil, giftEmojiFileId: nil, app: theme),
            headerAsName: chatInteraction.chatLocation.threadMsgId != nil, customHeader: motion["header"]?.asString, drawLine: false, translate: translation)
        if replies.last?.slot != key { replies.append(ReplyLayerBinding(key, node: node, images: images)) }
        replies.last?.bind(node) { [weak self] in
            guard let self else { return }
            self.push(self.stateRecord())
        }
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value { stateRecord() }
    override func stateRecord() -> Value { sizeRecord(layoutSize) ?? .record(["items": .list([])]) }

    override func sizeRecord(_ size: NSSize) -> Value? {
        guard let current, let images = images as? ChatHeaderPanelContentImages,
              let layout = document?.request("pinnedLayout", actions.merging(["width": .double(size.width)])),
              let width = layout["previewWidth"]?.asFiniteDouble else { return nil }
        images.emojis.removeAll(keepingCapacity: true)
        let rows = replies.map { $0.measure(width, images: images) }
        guard let content = document?.request("pinnedRows", ["motion": .record(motion), "layout": .record(layout), "rows": .list(rows)]) else { return nil }
        let icon = current.totalCount <= 1 ? theme.icons[.chat_header_dismiss] : theme.icons[.chat_header_pinned_list]
        return .record(content.merging(actions).merging([
            "totalCount": .int(current.totalCount), "pinIndex": .int(current.index), "scale": .double(System.backingScale),
            "dismiss": .string(images.named.name("dismiss", image: icon)), "dismissWidth": .double(icon.backingSize.width), "dismissHeight": .double(icon.backingSize.height),
            "tasks": .bool(tasks), "protect": .bool(protected)
        ]))
    }

    override func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        if tasks && element.style.image == "pinned:tasks" { return ActivitySurfaceHost(loomScreen?.view, ancestor: documentKey + "|open") }
        let route = element.style.image.split(separator: ":")
        guard route.count == 4, route[0] == "pinned", route[1] == "layer", let key = Int(route[3]),
              let reply = replies.first(where: { $0.slot == key }) else { return nil }
        switch route[2] {
        case "header", "message": return ChatPinnedGlyphLayer(item: reply, header: route[2] == "header")
        case "thumb": return ChatPinnedReplyThumbnailLayer(item: reply)
        default: return nil
        }
    }

    func updateCopyProtection(_ enabled: Bool) {
        guard protected != enabled else { return }
        protected = enabled
        push(stateRecord())
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        prepare(headerState, animated: false)
        if let key = replies.last?.slot { bindReply(key) }
        push(stateRecord())
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let current else { return }
        switch action {
        case .openPinned where chatInteraction.chatLocation.threadMsgId == current.messageId: chatInteraction.scrollToTheFirst()
        case .openPinned: chatInteraction.focusPinnedMessageId(current.messageId)
        case .dismissPinned where current.totalCount > 1: chatInteraction.openPinnedMessages(current.messageId)
        case .dismissPinned, .hidePinned:
            guard !isPending else { return }
            LoomSpinnerBinding.during(progress("dismiss")) { [chatInteraction] in chatInteraction.updatePinned(current.messageId, true, false, false) }
        case .activatePinnedButton:
            if let call {
                AppActions.perform(.chatExecuteInAppLink, chatInteraction.interactionContext, (call.url.nsstring, chatInteraction.openInfo))
            } else if let message = current.message, let button {
                chatInteraction.processBotKeyboard(with: message).proccess(button, { _ in })
            }
        default: break
        }
    }
}

final class ChatTopicTabs: ChatMediaPanel {
    override class var screenId: String { "chat.header.monoforum" }
    override func initialRecord(_ state: ChatHeaderState) -> Value { stateRecord() }

    override func stateRecord() -> Value {
        guard let data = headerState.monoforumHorizontal, let images = images as? ChatHeaderPanelContentImages else { return .record(["items": .list([])]) }
        document?.view.runtime.set("pinnedOrder", .null)
        let context = chatInteraction.interactionContext
        images.inline.removeAll(keepingCapacity: true)
        return .record(data.records(chatInteraction) { item, id in
            if let info = item.threadData?.info {
                let icon = info.icon ?? 0
                let file = icon == 0 ? TelegramUtilsHooks.shared.topicFile?(info.title, info.iconColor, id == 1) : nil
                return images.topic(id: id, file: file, icon: icon, context: context)
            }
            guard let peer = item.renderedPeer.chatMainPeer else { return nil }
            let key = "monoforum.avatar.\(peer.id.toInt64())"
            images.inline[key] = { [account = context.account] size, _ in LoomPeerAvatars.inline(account: account, peer: peer._asPeer(), side: max(1, size.width - 3)) }
            return key
        })
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        if action == .toggleMonoforum { chatInteraction.toggleMonoforumState(); return }
        guard let items = headerState.monoforumHorizontal?.items, let index = arguments.first?.asInt, (0 ... items.count).contains(index) else { return }
        let item = index == 0 ? nil : items[index - 1]
        let id = item.map(ChatHeaderState.MonoforumData.threadId) ?? 0
        if action == .selectMonoforum, id >= 0 {
            chatInteraction.updateChatLocationThread(id == 0 ? nil : id)
        } else if action == .monoforumMenu, id > 0, let event = menuEvent(), let anchor = menuAnchor {
            let menu = chatInteraction.monoforumMenuItems(item)
            if !menu.isEmpty { LoomMenuHost.present(menu, event: event, for: anchor) }
        }
    }
}

final class ChatBotAdContent: ChatMediaPanel {
    override class var screenId: String { "chat.header.botad" }
    private let menuDisposable = MetaDisposable()

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["height": .double(0), "drawn": .bool(false)])
    }

    override func prepare(_ state: ChatHeaderState, animated: Bool) {
        guard let message = state.botAd?.message else { return }
        let source = images as? ChatHeaderPanelContentImages
        source?.emojis = Self.emojis(message)
        update(message: message, images: source, context: chatInteraction.interactionContext)
        if let ad = message.adAttribute { chatInteraction.markAdAsSeen(ad.opaqueId) }
    }

    override func measure(_ width: CGFloat) {
        headerState.botAd?.measure(width)
        update(with: headerState, animated: false)
    }

    override func sizeRecord(_ size: NSSize) -> Value? { stateRecord() }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if headerState.botAd != nil { push(stateRecord()) }
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let message = headerState.botAd?.message else { return }
        let context = chatInteraction.interactionContext
        switch action {
        case .openBotAd:
            guard let ad = message.adAttribute else { return }
            AppActions.perform(.chatExecuteInAppLink, context, (ad.url.nsstring, chatInteraction.openInfo))
            chatInteraction.markAdAction(ad.opaqueId, ad.hasContentMedia)
        case .botAdMenu:
            guard let event = menuEvent() else { return }
            menuDisposable.set((ChatHeaderPanelsHooks.shared.chatMenuItems(message, chatInteraction) |> deliverOnMainQueue).startStandalone(next: { [weak self] items in
                if let anchor = self?.menuAnchor { LoomMenuHost.present(items, event: event, for: anchor) }
            }))
        case .dismissBotAd:
            if let ad = message.adAttribute { chatInteraction.removeAd(ad.opaqueId) }
        default: break
        }
    }

    static let photoSize = NSMakeSize(40, 40)

    private var mediaKey: String?
    private(set) var media: Media?
    private(set) var hidden = false
    private var transfers: (key: String, close: () -> Void) = ("", {})
    private let fetchDisposable = MetaDisposable()

    deinit {
        menuDisposable.dispose()
        transfers.close()
        fetchDisposable.dispose()
    }

    static func drawnMedia(_ message: Message) -> Media? {
        switch message.media.first {
        case let image as TelegramMediaImage:
            return image
        case let file as TelegramMediaFile:
            return file
        default:
            return nil
        }
    }

    static func hidesMedia(_ message: Message) -> Bool {
        message.isMediaSpoilered || message.containsSecretMedia
    }

    static func showsPlay(_ media: Media?) -> Bool {
        guard let file = media as? TelegramMediaFile else { return false }
        return file.isVideo && !file.isAnimated
    }

    static func mediaDimensions(_ media: Media) -> CGSize {
        if let image = media as? TelegramMediaImage {
            return image.representationForDisplayAtSize(PixelDimensions(photoSize))?.dimensions.size ?? photoSize
        }
        if let file = media as? TelegramMediaFile {
            return file.dimensions?.size ?? file.previewRepresentations.last?.dimensions.size ?? photoSize
        }
        return photoSize
    }

    static func mediaKey(_ message: Message, media: Media, hidden: Bool) -> String {
        let id = media.id.map { "\($0.namespace)_\($0.id)" } ?? "0"
        return "botad.\(LoomMediaImages.key(message.id)).\(id)\(hidden ? ".hidden" : "")"
    }

    func update(message: Message, images: ChatHeaderPanelContentImages?, context: any AccountContextProtocol) {
        guard let media = ChatBotAdContent.drawnMedia(message) else {
            self.media = nil
            mediaKey = nil
            hidden = false
            transfers.close()
            transfers = ("", {})
            fetchDisposable.set(nil)
            return
        }
        let hidden = ChatBotAdContent.hidesMedia(message)
        let key = ChatBotAdContent.mediaKey(message, media: media, hidden: hidden)
        guard key != mediaKey else { return }
        mediaKey = key
        self.media = media
        self.hidden = hidden
        let account = context.account
        let messageReference = MessageReference(message)
        let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
        let resource: MediaResource?
        if let image = media as? TelegramMediaImage {
            let reference = ImageMediaReference.message(message: messageReference, media: image)
            signal = { scale in
                hidden ? chatSecretPhoto(account: account, imageReference: reference, scale: scale)
                    : chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
            }
            resource = image.representationForDisplayAtSize(PixelDimensions(width: 1280, height: 1280))?.resource
        } else if let file = media as? TelegramMediaFile {
            let reference = FileMediaReference.message(message: messageReference, media: file)
            signal = { scale in
                hidden ? chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
                    : chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
            resource = file.resource
        } else {
            return
        }
        images?.media.update([key: LoomMediaImages.Item(media: media, dimensions: ChatBotAdContent.mediaDimensions(media), usesSharedCache: !hidden, signal: signal)])
        fetchDisposable.set(fetchSignal(message: message, context: context, userInitiated: false)?.start())
        transfers.close()
        transfers = ChatHeaderPanelsHooks.bindTransfers(context, { $0 == "photo" ? resource : nil }) { [weak self, weak context] _, cancel in
            guard let self, let context else { return }
            if !cancel {
                self.fetchDisposable.set(self.fetchSignal(message: message, context: context, userInitiated: true)?.start())
                return
            }
            self.fetchDisposable.set(nil)
            if let image = media as? TelegramMediaImage {
                chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
            } else if let file = media as? TelegramMediaFile {
                messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
            }
        }
    }

    private func fetchSignal(message: Message, context: any AccountContextProtocol, userInitiated: Bool) -> Signal<Void, NoError>? {
        let messageReference = MessageReference(message)
        if let image = media as? TelegramMediaImage {
            return chatMessagePhotoInteractiveFetched(account: context.account, imageReference: ImageMediaReference.message(message: messageReference, media: image))
        }
        if let file = media as? TelegramMediaFile {
            return messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: messageReference, file: file, userInitiated: userInitiated)
        }
        return nil
    }

    static func emojis(_ message: Message) -> [String: TextInputTextCustomEmojiAttribute] {
        var result: [String: TextInputTextCustomEmojiAttribute] = [:]
        for entity in message.entities {
            guard case let .CustomEmoji(_, id) = entity.type, let range = Range(NSRange(entity.range), in: message.text) else { continue }
            let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: id)] as? TelegramMediaFile
            result[String(id)] = TextInputTextCustomEmojiAttribute(fileId: id, file: file, emoji: String(message.text[range]))
        }
        return result
    }

    override func stateRecord() -> Value {
        guard let ad = headerState.botAd else { return Self.record(headerState, chatInteraction: chatInteraction) }
        let icon = theme.icons[.chat_header_story_close]
        let name = (images as? ChatHeaderPanelContentImages)?.named.name("dismiss", image: icon)
        return .record(ad.panel.merging([
            "mediaCount": .int(ad.message.media.count), "dismiss": .string(name ?? ""),
            "dismissWidth": .double(icon.backingSize.width), "dismissHeight": .double(icon.backingSize.height),
            "hasAdId": .bool(ad.message.adAttribute != nil), "premium": .bool(chatInteraction.interactionContext.isPremium),
            "drawn": .bool(true),
            "photo": .string(mediaKey.map(LoomMediaImages.name) ?? ""),
            "transferSession": .string(transfers.key),
            "photoPlay": .bool(ChatBotAdContent.showsPlay(media)),
            "photoHidden": .bool(hidden),
        ]))
    }
}
