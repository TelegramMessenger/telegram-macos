import Foundation
import HostedRows
import TelegramCore
import ChatHistoryModel
import TelegramTheme
import InputDataUI
import LoomCore

enum ChatLoomHistoryItems {
    enum Surface {
        case history(assistant: Bool)
        case preview
    }

    enum Candidate: String {
        case embeddedCard, assistantWidget, loomWidget, activity, widget, audio, sticker, media, attachment, service
        case gift, action, photoUpdate, serviceCard, location, storyMention, text, card, groupedAudio
    }

    private static let document = try? LoomScreenSource.bundled(id: "chat.history.row-routing", bundle: .module).bundledDocument()

    private static let plans: [String: [String: [Candidate]]] = {
        guard let document else { return [:] }
        var plans: [String: [String: [Candidate]]] = [:]
        for slot in document.state {
            var routes: [String: [Candidate]] = [:]
            for case let .record(route) in slot.initial.asList ?? [] {
                guard let kind = route["kind"]?.asString, let values = route["candidates"]?.asList else { continue }
                let candidates = values.compactMap { $0.asString.flatMap(Candidate.init(rawValue:)) }
                if candidates.count == values.count { routes[kind] = candidates }
            }
            plans[slot.name] = routes
        }
        return plans
    }()

    private static let initialEmbeddedCardLayout = embeddedCardLayout(document?.state.first { $0.name == "embeddedCard" }?.initial)

    private static func embeddedCardLayout(_ value: Value?) -> ChatCompactEmbeddedCardItem.Layout? {
        guard case let .record(layout)? = value, let x = layout["x"]?.asFiniteDouble, let width = layout["width"]?.asFiniteDouble,
              let padding = layout["padding"]?.asFiniteDouble else { return nil }
        return ChatCompactEmbeddedCardItem.Layout(x: x, width: width, padding: padding)
    }

    private static func embeddedCardLayout(_ width: CGFloat, bubbled: Bool, assistant: Bool) -> ChatCompactEmbeddedCardItem.Layout? {
        let storage = Thread.current.threadDictionary
        let key = "ChatUI.EmbeddedCardLayout"
        let runtime: LoomRuntime
        if let existing = storage[key] as? LoomRuntime {
            runtime = existing
        } else {
            guard let document else { return nil }
            runtime = LoomRuntime(document: document, trust: .app)
            storage[key] = runtime
        }
        guard runtime.handle("embeddedCardLayout", [
            .double(width), .bool(bubbled), .bool(assistant),
            .double(ChatCompactRowGeometry.leftInset), .double(ChatCompactRowGeometry.listAvatarColumn)
        ]) else { return nil }
        return embeddedCardLayout(runtime.value(of: "embeddedCard"))
    }

    static func message(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem {
        item(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil)
    }

    static func item(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, channelCommentButton: Bool?) -> HostedRowItem {
        if let item = compact(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            ?? structural(size, entry: entry, interaction: interaction, presentation: presentation) {
            return item
        }
        return fallback(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
    }

    static func fallback(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, channelCommentButton: Bool?) -> HostedRowItem {
        if let story = ChatCompactStoryMentionItem.makeMention(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) {
            return story
        }
        if ChatLoomHistoryServiceItem.handles(entry),
           let service = ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton, anyAction: true) {
            return service
        }
        if let unsupported = ChatCompactUnsupportedItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) {
            return unsupported
        }
        if let content = ChatHistoryContentFallbackItem.make(size, entry: entry, interaction: interaction, presentation: presentation,
                                                             channelCommentButton: channelCommentButton, lastResort: true) {
            return content
        }
        return HostedRowItem(size, stableId: entry.stableId)
    }

    private static func routeKind(_ entry: ChatHistoryEntry) -> String? {
        switch entry {
        case let .MessageEntry(message, _, _, _, _, _, _):
            guard let first = message.media.first else {
                if message.adAttribute != nil { return message.text.isEmpty ? "sponsored" : "sponsoredText" }
                return message.text.isEmpty ? "empty" : "text"
            }
            switch first {
            case is TelegramMediaWidget: return "widget"
            case is TelegramMediaFile: return "file"
            case is TelegramMediaImage: return "image"
            case is TelegramMediaAction: return "action"
            case is TelegramMediaMap: return "map"
            case is TelegramMediaDice: return "dice"
            case is TelegramMediaStory: return "story"
            case is TelegramMediaPaidContent: return "paid"
            case is TelegramMediaExpiredContent: return "expired"
            default: return "other"
            }
        case .groupedPhotos: return "grouped"
        default: return nil
        }
    }

    static func compact(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                        channelCommentButton: Bool?, surface: Surface = .preview, prepared: (Candidate) -> HostedRowItem? = { _ in nil }) -> HostedRowItem? {
        guard let kind = routeKind(entry) else { return nil }
        let slot = switch surface {
        case let .history(assistant): assistant ? "assistantHistoryPlans" : "historyPlans"
        case .preview: interaction.mode.customChatContents?.kind.isAIAssistant == true ? "assistantPreviewPlans" : "previewPlans"
        }
        guard let candidates = plans[slot]?[kind] else { return nil }

        func make(_ candidate: Candidate) -> HostedRowItem? {
            switch candidate {
            case .embeddedCard:
                guard let initial = initialEmbeddedCardLayout else { return nil }
                return ChatCompactEmbeddedCardItem.make(size, entry: entry, interaction: interaction, initial: initial) { width in
                    embeddedCardLayout(width, bubbled: entry.renderType == .bubble, assistant: interaction.assistantLayout)
                }
            case .assistantWidget: return ChatCompactAssistantWidgetItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .loomWidget: return ChatCompactLoomWidgetItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .activity: return ChatCompactActivityItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .widget: return ChatCompactWidgetMediaItem.makeWidget(size, entry: entry, interaction: interaction, presentation: presentation)
            case .audio: return ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .sticker: return ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .media:
                return prepared(.media) ?? ChatCompactMediaItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .attachment:
                return prepared(.attachment) ?? ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .service:
                guard ChatLoomHistoryServiceItem.handles(entry) else { return nil }
                return prepared(.service) ?? ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .gift: return ChatCompactGiftCardItem.makeGift(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .action: return ChatCompactActionCardItem.makeAction(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .photoUpdate: return ChatCompactPhotoUpdateItem.makePhotoUpdate(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .serviceCard: return ChatCompactServiceCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .location: return ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            case .storyMention: return ChatCompactStoryMentionItem.makeMention(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .text: return ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .card: return ChatCompactCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
            case .groupedAudio: return ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            }
        }
        for candidate in candidates {
            if let item = make(candidate) { return item }
        }
        return nil
    }

    static func structural(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem? {
        if let unread = ChatLoomUnreadRowItem(size, entry: entry, presentation: presentation) { return unread }
        if let separator = ChatLoomHistorySeparatorItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return separator }
        if let spacer = ChatLoomHistorySpacerItem(size, entry: entry, interaction: interaction) { return spacer }
        if let content = ChatLoomHistoryHeaderItem.Content(entry: entry, topic: interaction.mode.isTopicMode, presentation: presentation) {
            return ChatLoomHistoryHeaderItem(size, entry: entry, prepared: .init(content: content, rowWidth: size.width), interaction: interaction)
        }
        if case .userInfo = entry { return ChatLoomHistoryUserInfoItem(size, entry: entry, interaction: interaction) }
        return nil
    }
}
