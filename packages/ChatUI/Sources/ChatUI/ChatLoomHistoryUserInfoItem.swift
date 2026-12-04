import AppKit
import ChatHistoryModel
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import HostedRows
import TGUIKit

final class ChatLoomHistoryUserInfoItem: HostedRowItem {
    struct Layout {
        let title: LoomHostTextLayout?
        let footer: LoomHostTextLayout?
        let attributes: [(name: LoomHostTextLayout?, value: LoomHostTextLayout?)]

        init(content: ChatUserInfoCardContent, width: CGFloat) {
            title = TextSystem.prepareSingleLine(content.title, maxWidth: max(1, width), centered: false)
            footer = TextSystem.prepareParagraph(content.footer, maxWidth: max(1, width), centered: false)
            let columnWidth = max(1, width / 2)
            attributes = content.attributes.map { attribute in
                (TextSystem.prepareParagraph(attribute.name, maxWidth: columnWidth, centered: false),
                 TextSystem.prepareParagraph(attribute.value, maxWidth: columnWidth, centered: false))
            }
        }
    }

    struct Content {
        let card: ChatUserInfoCardContent
        let theme: TelegramPresentationTheme

        init?(entry: ChatHistoryEntry, interaction: ChatInteraction) {
            guard case let .userInfo(settings, peer, groups, _, _, theme) = entry else { return nil }
            card = ChatUserInfoCardContent(settings: settings, peer: peer, commonGroups: groups, presentation: theme, context: interaction.interactionContext)
            self.theme = theme
        }
    }

    private let content: Content
    private weak var interaction: ChatInteraction?
    private var preparedWidth: CGFloat
    private var pendingWidth: CGFloat?
    private(set) var layout: Layout

    var presentationTheme: TelegramPresentationTheme { content.theme }
    var groupsCount: Int { content.card.groupsCount }

    init(_ size: NSSize, entry: ChatHistoryEntry, content: Content, layout: Layout, preparedWidth: CGFloat, interaction: ChatInteraction) {
        self.content = content
        self.layout = layout
        self.preparedWidth = preparedWidth
        self.interaction = interaction
        super.init(size, stableId: entry.stableId)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let cardWidth = ChatHistoryMetrics.current.userInfoCardWidth
        if cardWidth == preparedWidth {
            pendingWidth = nil
            return true
        }
        guard cardWidth != pendingWidth else { return true }
        if !Thread.isMainThread {
            layout = Layout(content: content.card, width: cardWidth)
            preparedWidth = cardWidth
            return true
        }
        pendingWidth = cardWidth
        let content = self.content.card
        ChatLoomUnreadRowItem.preparationQueue.async { [weak self] in
            let layout = Layout(content: content, width: cardWidth)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingWidth == cardWidth else { return }
                self.pendingWidth = nil
                let previousHeight = self.height
                self.layout = layout
                self.preparedWidth = cardWidth
                if self.height != previousHeight { self.noteHeightOfRow() }
                self.redraw()
            }
        }
        return true
    }

    var attributesHeight: CGFloat {
        let metrics = ChatHistoryMetrics.current
        return layout.attributes.reduce(metrics.userInfoSectionInset * 3 + (layout.title?.size.height ?? 0)) { height, attribute in
            height + (attribute.value?.size.height ?? 0) + metrics.userInfoAttributeSpacing
        }
    }

    override var height: CGFloat {
        attributesHeight + (layout.footer?.size.height ?? 0) + ChatHistoryMetrics.current.userInfoRowFooterSpace
    }

    override var accessibilityLabel: String? { TGUIKitAccessibility.spokenText(content.card.title) }
    override var backdorColor: NSColor { .clear }

    var shouldBlurService: Bool {
        interaction?.interactionContext.isLite(.blur) != true && presentationTheme.shouldBlurService
    }

    func openCommonGroups() {
        if let interaction { content.card.openCommonGroups(interaction) }
    }
}
