import ChatCore
import Foundation
import Postbox
import TelegramCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import InputDataUI
import LocalAnimations
import LoomCore
import ChatHistoryModel


final class ChatInputAccessoryPreview: ChatAccessoryModel {
    enum Content {
        case edit(Message)
        case link(TelegramMediaWebpage, String)
        case suggest(ChatInterfaceState.ChannelSuggestPost)
        case forward([Message], Bool, captionsHidden: Bool = false, another: Bool = false)
    }

    let edit: Message?
    private(set) var menu: Value = .null
    override var modelType: ModelType { .classic }
    override var mediaInset: CGFloat { updatedMedia == nil ? 0 : plate.mediaInset }
    override var updatedMedia: Media? {
        guard let edit, !edit.containsSecretMedia else { return nil }
        return edit.media.first { $0 is TelegramMediaImage || ($0 as? TelegramMediaFile)?.isVideo == true }
    }

    init(_ content: Content, context: any AccountContextProtocol) {
        let kind: String
        let facts: Value
        var source: Message?
        switch content {
        case let .edit(message):
            kind = "edit"
            source = message
            facts = [:]
        case let .link(page, url):
            kind = "link"
            if case let .Loaded(web) = page.content {
                facts = ["pending": false, "website": web.websiteName.map(Value.string) ?? .null, "displayUrl": .string(web.displayUrl),
                         "text": web.text.map(Value.string) ?? .null, "pageTitle": web.title.map(Value.string) ?? .null]
            } else {
                facts = ["pending": true, "url": .string(url)]
            }
        case let .suggest(data):
            kind = "suggest"
            let mode: String
            switch data.mode {
            case .edit: mode = "edit"
            case .new: mode = "new"
            case .suggest: mode = "suggest"
            }
            facts = ["mode": .string(mode), "amount": data.amount.map { .string($0.fullyFormatted) } ?? .null,
                     "positive": .bool((data.amount?.amount.value ?? 0) > 0), "currency": .string(data.amount?.currency == .ton ? "ton" : "stars"),
                     "date": data.date.map { .int(Int($0)) } ?? .null]
        case let .forward(messages, hidden, captionsHidden, another):
            kind = "forward"
            source = messages.first
            facts = ["hidden": .bool(hidden), "captionsHidden": .bool(captionsHidden), "another": .bool(another), "messages": .list(messages.map { message -> Value in
                let author = message.forwardInfo?.author ?? message.effectiveAuthor
                return ["group": message.groupingKey.map { .string(String($0)) } ?? .null,
                        "senderId": message.author.map { .string(String($0.id.toInt64())) } ?? .null,
                        "caption": .bool(!message.text.isEmpty && message.anyMedia != nil),
                        "authorId": author.map { .string(String($0.id.toInt64())) } ?? .null,
                        "author": .string(author?.displayTitle ?? ""), "compactAuthor": .string(author?.compactDisplayTitle ?? ""),
                        "you": .bool(author?.id == context.peerId), "text": .bool(!message.text.isEmpty), "media": .bool(!message.media.isEmpty)]
            })]
        }
        edit = kind == "edit" ? source : nil
        super.init(context: context)
        let plan = ChatInputRootPlanner.shared.resolve("accessoryText", [.string(kind), facts], document: nil, cache: false)
        menu = plan["menu"] ?? .null
        let header = ChatTextSpans(plan["title"]?.asString ?? "", color: theme.colors.accent, font: .medium(.text))
        let label = ChatTextSpans(plan["label"]?.asString ?? "", color: plan["secondary"]?.isTruthy == true ? theme.colors.grayText : theme.colors.text, font: .normal(.text))
        let body: ChatTextSpans
        if plan["single"]?.isTruthy == true, let source {
            let preview = chatListPreviewText(context: context, for: source, isReplied: true)
            let text = ChatTextSpans(preview: preview, keepsFaces: edit == nil)
            body = plan["label"]?.asString == "" ? text : label.appending(text)
        } else if let glyph = plan["glyph"]?.asString {
            let ton = glyph == "ton"
            let file = ton ? LocalAnimatedSticker.ton_logo.file : LocalAnimatedSticker.star_currency_new.file
            body = ChatTextSpans.embedded(file, color: theme.colors.text, font: .normal(.text), tint: ton ? theme.colors.accent : nil).appending(label)
        } else {
            body = label
        }
        setReplyText(header: header, message: body, messageCutout: edit == nil ? nil : cutout)
        nodeReady.set(.single(true))
    }
}

final class ChatInputAccessoryResolution {
    var model: ChatAccessoryModel?
    var tap: (() -> Void)?
    var dismiss: (() -> Void)?
    var menu: Value = .null
    var pick: ((String) -> Void)?
    var editLoading: EditStateLoading?
    var ready = false
    var measuredWidth: CGFloat?

    init(panel: String?, state: ChatPresentationInterfaceState, context: any AccountContextProtocol, chatInteraction: ChatInteraction) {
        let interface = state.interfaceState
        let update: ((ChatInterfaceState) -> ChatInterfaceState) -> Void = { [weak chatInteraction] change in
            chatInteraction?.update { $0.updatedInterfaceState(change) }
        }
        func allowsAnotherChat() -> Bool {
            guard let peer = state.peer, !peer.isCopyProtected(cachedData: state.cachedData) else { return false }
            if panel == "reply", let replied = state.interfaceState.replyMessage {
                let replyCachedData = replied.id.peerId == peer.id ? state.cachedData : nil
                if replied.isCopyProtected(cachedData: replyCachedData) {
                    return false
                }
            }
            return true
        }
        if panel == "suggestPost", let data = interface.suggestPost {
            model = ChatInputAccessoryPreview(.suggest(data), context: context)
            dismiss = { update { $0.withUpdatedSuggestPost(nil).withoutEditMessage() } }
            tap = { [weak chatInteraction] in chatInteraction?.editPostSuggestion(data) }
        } else if panel == "urlPreview", let (url, page) = state.urlPreview {
            model = ChatInputAccessoryPreview(.link(page, url), context: context)
            let remove = { update { $0.withUpdatedEffectiveComposeDisableUrlPreview(url) } }
            dismiss = remove
            let defaultLarge: Bool?
            if case let .Loaded(content) = page.content { defaultLarge = content.isMediaLargeByDefault }
            else { defaultLarge = nil }
            menu = ["kind": "link", "below": .bool(interface.effectiveLinkBelowMessage),
                    "sizeOverride": interface.effectiveLargeMedia.map(Value.bool) ?? .null, "defaultLarge": defaultLarge.map(Value.bool) ?? .null]
            pick = { id in
                switch id {
                case "link.above", "link.below": update { $0.withUpdatedLinkBelowMessage(id == "link.below") }
                case "link.large", "link.small":
                    if defaultLarge != nil { update { $0.withUpdatedLargeMedia(id == "link.large") } }
                case "link.remove": remove()
                default: break
                }
            }
        } else if panel == "edit", let edit = interface.editState {
            model = ChatInputAccessoryPreview(.edit(edit.message), context: context)
            editLoading = edit.loadingState
            dismiss = { [weak chatInteraction] in chatInteraction?.cancelEditing(userInitiated: true) }
            let hasMedia = !edit.message.media.isEmpty
            menu = ["kind": "edit", "media": .bool(hasMedia), "inverted": .bool(edit.invertMedia), "added": .bool(edit.addedMedia)]
            pick = { id in
                guard hasMedia else { return }
                switch id {
                case "edit.invert": update { $0.updatedEditState { $0?.withUpdatedInvertMedia(!edit.invertMedia) } }
                case "edit.removeMedia" where edit.addedMedia:
                    update { $0.updatedEditState { value in
                        value.map { .init(message: $0.message.withUpdatedMedia([]), disableUrlPreview: $0.disableUrlPreview, linkBelowMessage: $0.linkBelowMessage, largeMedia: $0.largeMedia) }
                    } }
                default: break
                }
            }
        } else if panel == "forward" {
            let locked = !context.isPremium && interface.forwardMessages.contains { message in
                message.attributes.contains { $0 is RichTextMessageAttribute }
            }
            if locked && interface.hideSendersName {
                Queue.mainQueue().justDispatch { update { $0.withUpdatedHideSendersName(false, saveTempValue: false) } }
            }
            let another = allowsAnotherChat()
            let preview = ChatInputAccessoryPreview(.forward(interface.forwardMessages, !locked && interface.hideSendersName, captionsHidden: interface.hideCaptions, another: another), context: context)
            model = preview
            menu = preview.menu
            let clear = { update { $0.withoutForwardMessages() } }
            dismiss = clear
            pick = { [weak chatInteraction] id in
                guard let chatInteraction else { return }
                switch id {
                case "forward.hideNames" where locked:
                    LoomAppUI.toast(L.chatInputAccessory.hideSenderPremium, for: context.window, callback: { _ in
                        context.showPremium(.ai_compose, features: true)
                    })
                case "forward.showNames", "forward.hideNames":
                    update { $0.withUpdatedHideSendersName(id == "forward.hideNames", saveTempValue: true) }
                case "forward.hideCaptions", "forward.showCaptions":
                    guard case let .record(facts) = preview.menu, (facts["captions"]?.asInt ?? 0) > 0 else { return }
                    let hide = id == "forward.hideCaptions"
                    update {
                        let current = $0.withUpdatedHideCaption(hide)
                        return current.tempSenderName == nil ? current.withUpdatedHideSendersName(hide, saveTempValue: false) : current
                    }
                case "forward.another" where another:
                    let context = chatInteraction.interactionContext
                    LoomScreens.present("share.modal", context: context, state: ["emptyOnClose": true], native: ["forward": interface.forwardMessages])
                    delay(0.15, closure: clear)
                default: break
                }
            }
        } else if panel == "reply", let replyMessageId = interface.replyMessageId {
            dismiss = { update { $0.withUpdatedReplyMessageId(nil).withUpdatedDismissedForceReplyId($0.replyMessageId?.messageId) } }
            model = ReplyModel(message: nil, replyMessageId: replyMessageId.messageId, context: chatInteraction.interactionContext, replyMessage: state.interfaceState.replyMessage, quote: replyMessageId.quote, innerSubject: replyMessageId.innerSubject, dismissReply: chatInteraction.mode.customChatContents == nil ? nil : dismiss, forceClassic: true)

            tap = { [weak chatInteraction] in
                chatInteraction?.focusMessageId(nil, .init(messageId: replyMessageId.messageId, quote: replyMessageId.quote), .CenterEmpty)
            }

            let another = allowsAnotherChat()
            menu = ["kind": "reply", "another": .bool(another)]
            pick = { [weak chatInteraction] id in
                if id == "reply.another", another { chatInteraction?.replyToAnother(replyMessageId, true) }
            }
        }
        model?.backgroundColor = .clear
        ready = model == nil
        let matches = { [weak chatInteraction] in
            guard let current = chatInteraction?.presentation else { return false }
            let lhs = current.interfaceState, rhs = state.interfaceState
            switch panel {
            case "suggestPost": return lhs.suggestPost == rhs.suggestPost
            case "urlPreview": return current.urlPreview?.0 == state.urlPreview?.0 && lhs.editState?.message.id == rhs.editState?.message.id
            case "edit": return lhs.editState == rhs.editState
            case "forward": return lhs.forwardMessageIds == rhs.forwardMessageIds
            case "reply": return lhs.replyMessageId == rhs.replyMessageId
            default: return false
            }
        }
        if let pick, panel != "reply" { self.pick = { if matches() { pick($0) } } }
        if let dismiss { self.dismiss = { if matches() { dismiss() } } }
    }
}
