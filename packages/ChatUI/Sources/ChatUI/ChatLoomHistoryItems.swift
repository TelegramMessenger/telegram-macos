import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import ChatHistoryModel
import TelegramTheme

enum ChatLoomHistoryItems {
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
        #if DEBUG || LOOM_BENCH
        ChatHistoryLegacyProbe.noteLegacy(entry, interaction: interaction)
        #endif
        if let content = ChatHistoryContentFallbackItem.make(size, entry: entry, interaction: interaction, presentation: presentation,
                                                             channelCommentButton: channelCommentButton, lastResort: true) {
            return content
        }
        return HostedRowItem(size, stableId: entry.stableId)
    }

    static func compact(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, channelCommentButton: Bool?) -> HostedRowItem? {
        if let card = ChatCompactEmbeddedCardItem.make(size, entry: entry, interaction: interaction) { return card }
        if let widget = ChatCompactAssistantWidgetItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return widget }
        if let widget = ChatCompactLoomWidgetItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return widget }
        if let activity = ChatCompactActivityItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return activity }
        if let widget = ChatCompactWidgetMediaItem.makeWidget(size, entry: entry, interaction: interaction, presentation: presentation) { return widget }
        if let audio = ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return audio }
        if let audio = ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return audio }
        if let sticker = ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return sticker }
        if let location = ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return location }
        if let media = ChatCompactMediaItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return media }
        if let attachment = ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return attachment }
        if let story = ChatCompactStoryMentionItem.makeMention(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) { return story }
        if let action = ChatCompactActionCardItem.makeAction(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) { return action }
        if ChatLoomHistoryServiceItem.handles(entry),
           let service = ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) {
            return service
        }
        if let card = ChatCompactServiceCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) {
            return card
        }
        if let text = ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton) { return text }
        return ChatCompactCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: channelCommentButton)
    }

    static func structural(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem? {
        if case .UnreadEntry = entry, let text = ChatLoomUnreadRowItem.prepare(ChatLoomUnreadRowItem.text(presentation: presentation)) {
            return ChatLoomUnreadRowItem(size, entry: entry, presentation: presentation, text: text)
        }
        if let separator = ChatLoomHistorySeparatorItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return separator }
        if let spacer = ChatLoomHistorySpacerItem(size, entry: entry, interaction: interaction) { return spacer }
        if let content = ChatLoomHistoryHeaderItem.Content(entry: entry, topic: interaction.mode.isTopicMode, presentation: presentation) {
            return ChatLoomHistoryHeaderItem(size, entry: entry, prepared: .init(content: content, rowWidth: size.width), interaction: interaction)
        }
        if case .userInfo = entry, let content = ChatLoomHistoryUserInfoItem.Content(entry: entry, interaction: interaction) {
            let width = ChatHistoryMetrics.current.userInfoCardWidth
            let layout = ChatLoomHistoryUserInfoItem.Layout(content: content.card, width: width)
            return ChatLoomHistoryUserInfoItem(size, entry: entry, content: content, layout: layout, preparedWidth: width, interaction: interaction)
        }
        return nil
    }
}
