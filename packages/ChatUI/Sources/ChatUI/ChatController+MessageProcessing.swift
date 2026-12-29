import ChatCore
import ChatHistoryModel
import Foundation
import LoomCore; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages

enum ChatMessageNeed: CaseIterable {
    case views, reactions, supportedMedia, secretMedia, stories, factCheck, liveLocation, extendedMedia, seenMention, seenReaction

    static func managers(_ process: @escaping (Self, Set<EngineMessage.Id>) -> Void) -> [Self: ChatMessageThrottledProcessingManager] {
        Dictionary(uniqueKeysWithValues: allCases.map { need in
            let manager: ChatMessageThrottledProcessingManager
            switch need {
            case .reactions: manager = .init(submitInterval: 4)
            case .factCheck: manager = .init(submitInterval: 1)
            case .extendedMedia: manager = .init(submitInterval: 0)
            case .seenMention, .seenReaction: manager = .init(delay: 0.2, submitInterval: 0)
            default: manager = .init()
            }
            manager.process = { process(need, $0) }
            return (need, manager)
        })
    }
}

extension EngineRawMessage {
    var needsNearby: Set<ChatMessageNeed> {
        var needs = Set<ChatMessageNeed>()
        if attributes.contains(where: { $0 is ViewCountMessageAttribute }) { needs.insert(.views) }
        if anyMedia is TelegramMediaUnsupported { needs.insert(.supportedMedia) }
        if id.peerId.namespace == Namespaces.Peer.CloudChannel || id.peerId.namespace == Namespaces.Peer.CloudGroup { needs.insert(.reactions) }
        return needs
    }

    func needsWhenVisible(at now: Int32) -> Set<ChatMessageNeed> {
        var needs = Set<ChatMessageNeed>()
        for attribute in attributes {
            switch attribute {
            case is ContentRequiresValidationMessageAttribute:
                needs.insert(.supportedMedia)
            case is ReplyStoryAttribute:
                needs.insert(.stories)
            case let check as FactCheckMessageAttribute:
                if case .Pending = check.content { needs.insert(.factCheck) }
            case let mention as ConsumablePersonalMentionMessageAttribute where !mention.consumed && !mention.pending:
                if !attributes.contains(where: { ($0 as? ConsumableContentMessageAttribute)?.consumed == false }) { needs.insert(.seenMention) }
            case let reactions as ReactionsMessageAttribute where reactions.hasUnseen:
                needs.insert(.seenReaction)
            default:
                break
            }
        }
        for item in media {
            switch item {
            case is TelegramMediaUnsupported:
                needs.insert(.supportedMedia)
            case is TelegramMediaStory:
                needs.insert(.stories)
            case let page as TelegramMediaWebpage:
                if case let .Loaded(content) = page.content, content.story != nil { needs.insert(.stories) }
            case let map as TelegramMediaMap:
                if flags.contains(.Incoming), let period = map.liveBroadcastingTimeout, Int64(timestamp) + Int64(period) > now { needs.insert(.liveLocation) }
            case let file as TelegramMediaFile:
                if id.peerId.namespace == Namespaces.Peer.SecretChat, file.isAnimatedSticker, file.fileId.namespace == Namespaces.Media.CloudFile,
                   let size = file.size, (1 ... 128 * 1024).contains(size), !file.attributes.contains(.hintIsValidated) {
                    needs.insert(.secretMedia)
                }
            case let invoice as TelegramMediaInvoice:
                guard case .preview? = invoice.extendedMedia else { break }
                needs.insert(.extendedMedia)
                if invoice.version != TelegramMediaInvoice.lastVersion { needs.insert(.supportedMedia) }
            case let paid as TelegramMediaPaidContent:
                if case .preview? = paid.extendedMedia.first { needs.insert(.extendedMedia) }
            case let poll as TelegramMediaPoll:
                if poll.results.hasUnseenVotes == true, media.first === poll { needs.insert(.seenReaction) }
            default:
                break
            }
        }
        return needs
    }
}

extension ChatController {
    func process(_ need: ChatMessageNeed, _ ids: Set<EngineMessage.Id>) {
        let tracker: AccountViewTracker = context.account.viewTracker
        let cloud = ids.filter { $0.namespace == Namespaces.Message.Cloud }
        switch need {
        case .views: tracker.updateViewCountForMessageIds(messageIds: cloud, clientId: viewCountClientId)
        case .reactions: tracker.updateReactionsForMessageIds(messageIds: cloud)
        case .supportedMedia: tracker.updateUnsupportedMediaForMessageIds(messageIds: Set(cloud.map { EngineMessageAndThreadId(messageId: $0, threadId: chatLocation.threadId) }))
        case .secretMedia: tracker.refreshSecretMediaMediaForMessageIds(messageIds: ids)
        case .stories: tracker.refreshStoriesForMessageIds(messageIds: ids)
        case .factCheck: _ = context.engine.messages.getMessagesFactCheck(messageIds: Array(ids)).startStandalone()
        case .liveLocation: tracker.updateSeenLiveLocationForMessageIds(messageIds: ids)
        case .extendedMedia: tracker.updatedExtendedMediaForMessageIds(messageIds: ids)
        case .seenMention, .seenReaction:
            let read = visibleMessageIdsForReading(ids)
            guard !read.isEmpty else { return }
            if need == .seenMention {
                tracker.updateMarkMentionsSeenForMessageIds(messageIds: read)
            } else {
                playUnseenReactions(read, checkUnseen: true)
                tracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: read)
            }
        }
    }

    func handleVisibleMessages() {
        let history = genericView.history, viewport = history.frame.height
        if let row = history.topVisibleRow, let id = (history.item(at: row) as? ChatHistoryMessageRow)?.message?.id {
            historyState = historyState.withRemovingReplies(max: id)
        }
        guard context.window.isKeyWindow else { return }

        let rows = historyMessages().map { (row: $0, rect: history.visibleRect(of: $0)) }
        let messages = rows.flatMap(\.row.messages), nearby = historyMessages(inset: viewport).flatMap(\.messages)
        if let newest = messages.first { newestVisibleMessage.set(newest.id) }

        var needs: [ChatMessageNeed: [EngineMessage.Id]] = [:]
        for message in nearby { for need in message.needsNearby { needs[need, default: []].append(message.id) } }
        for message in messages { for need in message.needsWhenVisible(at: context.timestamp) { needs[need, default: []].append(message.id) } }
        for (need, manager) in messageManagers { manager.add(needs[need] ?? []) }

        let inputHeight = chatInteraction.bottomInset.with { $0 }
        let shown = rows.filter { $0.rect.height >= $0.row.height - 10 }.compactMap(\.row.lastMessage)
        let partlyShown = rows.first { $0.rect.height > 0 && history.rectOf(item: $0.row).maxY - history.clipBounds.minY > inputHeight }
        if let newest = shown.first ?? partlyShown?.row.lastMessage {
            let local = newest.id.namespace == Namespaces.Message.Local ? shown.filter { $0.id.namespace == newest.id.namespace } : []
            advanceReadMark(to: EngineMessage.Index(local.max { $0.id < $1.id } ?? newest))
        }

        translate(nearby.filter { $0.id.namespace == Namespaces.Message.Cloud })

        for case let ad? in rows.filter({ $0.rect.height == $0.row.height }).flatMap(\.row.messages).map(\.adAttribute) {
            adSeen(ad.opaqueId)
        }
        placeAds()

        readMetricsManager?.surface = feedEventSurface
        readMetricsManager?.updateVisibleMessages(rows.filter { $0.row.view != nil || $0.rect.height > 0 }.flatMap { row, rect in
            row.messages.filter { $0.id.namespace == Namespaces.Message.Cloud }.map { .init(messageId: $0.id, itemHeight: row.height, visibleRect: rect, viewportHeight: viewport) }
        })
        readMetricsManager?.recordUserActivity()
    }

    private func translate(_ messages: [EngineRawMessage]) {
        guard let liveTranslate else { return }
        var written = messages.filter { message in
            !message.text.isEmpty || message.media.first is TelegramMediaPoll || message.attributes.contains { $0 is RichTextMessageAttribute }
        }
        if let pinned = chatInteraction.presentation.pinnedMessageId?.message, !pinned.text.isEmpty { written.append(pinned) }
        let replies = messages.compactMap { message in message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] } }.filter { !$0.text.isEmpty }
        let spoken = messages.filter { message in
            guard let file = message.media.first as? TelegramMediaFile, file.isVoice || file.isInstantVideo, case .revealed(true) = uiState.transribe[message.id] else { return false }
            return true
        }
        if !written.isEmpty || !replies.isEmpty { liveTranslate.translate(written, replies: replies) }
        if !spoken.isEmpty { liveTranslate.translateTranscription(spoken.sorted { $0.id < $1.id }) }
    }
}
