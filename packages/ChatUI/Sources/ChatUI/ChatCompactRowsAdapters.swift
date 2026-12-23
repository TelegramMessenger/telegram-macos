import InputDataUI
import LoomCore; import LoomUI; import PlatformServices; import ChatCompactRows
import ChatCore
import ChatDrawnRows
import Foundation
import SwiftSignalKit
import TelegramTheme

extension ChatServiceContent: ChatCompactServicePayload {}

private let installChatCompactRowsHooksOnce: Void = {
    var hooks = ChatCompactRowsHooks()
    hooks.chatMenuItems = { message, entry, textLayout, interaction in
        chatMenuItems(for: message, entry: entry, textLayout: textLayout, chatInteraction: interaction)
    }
    hooks.showChatGallery = { context, message, delegate, parameters, type, chatMode, chatLocation, contextHolder, cachedPeerData, analyticsContext in
        showChatGallery(context: context, message: message, delegate, parameters, type: type, chatMode: chatMode, chatLocation: chatLocation, contextHolder: contextHolder ?? Atomic(value: nil), cachedPeerData: cachedPeerData, analyticsContext: analyticsContext)
    }
    hooks.openLocationPreview = openLocationPreview(context:map:peer:messageId:)
    hooks.contentSize = { ChatLayoutUtils.contentSize(for: $0, with: $1) }
    hooks.audioMediaKind = { file in
        switch ChatLayoutUtils.contentKind(for: file) {
        case .music: return .music
        case .instantVideo: return .round
        default: return nil
        }
    }
    hooks.activateSticker = { ChatLoomDrawnStickerActions.activate($0) }
    hooks.bigEmojiMessage = bigEmojiMessage(_:message:)
    hooks.restrictCopyingWhen = restrictCopying(_:message:chatInteraction:isBlocked:)
    hooks.isRichShowMoreExpanded = ChatLoomRichShowMore.isExpanded
    hooks.historyListItem = { ($0 as? ChatLoomHistoryList)?.item(for: $1) }
    hooks.serviceAction = ChatLoomHistoryServiceItem.action(in:)
    hooks.makeServiceContent = ChatServiceContent.make
    hooks.applyBoldMarkup = ChatServiceContent.applyBoldMarkup(to:)
    hooks.makeReactionPeerMenuItem = { handler, peer, context, source, time, message, reaction, analyticsContext in
        let artwork: ChatPeerMenuItem.Reaction = switch source {
        case let .builtin(reaction): .builtin(reaction.staticIcon._parse())
        case let .custom(fileId, file): .custom(fileId, file)
        case let .stars(file): .custom(file.fileId.id, file)
        }
        return ChatPeerMenuItem(peer, context: context, artwork: artwork, reaction: reaction, time: time, message: message, analyticsContext: analyticsContext, open: handler)
    }
    hooks.localVoiceTranscription = { message, entry, interaction, theme, grayText, incoming, bubbled in
        .local(message, entry: entry, interaction: interaction, theme: theme, grayText: grayText, incoming: incoming, bubbled: bubbled)
    }
    hooks.localVoiceTranscriptionState = { message, entry in
        let local = ChatMediaVoiceLayoutParameters.TranscribeData.localState(message, entry: entry)
        return (local.state, local.pending)
    }
    hooks.scrambleSymbols = ChatDictationTextEffect.symbols
    hooks.scrambleAllSymbols = ChatDictationTextEffect.allSymbols
    hooks.scrambleDuration = ChatDictationTextEffect.scrambleDuration
    LoomView.focusedEventRoute = ChatCompactLoomWidgetMount.focusedEventRoute
    ChatCompactRowsHooks.shared = hooks
}()

func installChatCompactRowsHooksIfNeeded() {
    _ = installChatCompactRowsHooksOnce
}

extension ChatCompactCardGeometry {
    static func poll(_ card: ChatCompactPollCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }
}

extension ChatCompactThinkingLine {
    static func observe(_ item: ChatCompactTextItem, key: Int, owner: ChatLoomDrawnRows, list: ChatLoomHistoryList) {
        observe(stableId: item.stableId, key: key, owner: owner, listStorage: list) { [weak list] in
            (list?.item(for: key) as? ChatCompactTextItem)?.thinkingTick()
        }
    }
}
