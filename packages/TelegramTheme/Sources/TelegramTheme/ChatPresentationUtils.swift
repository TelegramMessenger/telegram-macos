import LoomGeometry
import Foundation
import Strings
import LoomCore; import LoomUI; import PlatformServices; import Colors; import FoundationUtils
import TelegramCore
import ColorPalette
import SwiftSignalKit
import Postbox
import TelegramIconsTheme
import LoomUI
import ThemeInk

public typealias TelegramThemeInk = ThemeInk

public final class ChatMediaPresentation : ValueEquatable {

    public let isIncoming: Bool
    public let isBubble: Bool

    public let activityBackground: PlatformColor
    public let activityForeground: PlatformColor
    public let waveformBackground: PlatformColor
    public let waveformForeground: PlatformColor
    public let text: PlatformColor
    public let grayText: PlatformColor
    public let link: PlatformColor
    public let presentation: TelegramPresentationTheme
    public init(presentation: TelegramPresentationTheme, isIncoming: Bool, isBubble: Bool, activityBackground: PlatformColor, activityForeground: PlatformColor, text: PlatformColor, grayText: PlatformColor, link: PlatformColor, waveformBackground: PlatformColor, waveformForeground: PlatformColor) {
        self.presentation = presentation
        self.isIncoming = isIncoming
        self.isBubble = isBubble
        self.activityForeground = activityForeground
        self.activityBackground = activityBackground
        self.text = text
        self.grayText = grayText
        self.link = link
        self.waveformBackground = waveformBackground
        self.waveformForeground = waveformForeground
    }

    public var cutsOut: Bool { !isIncoming && isBubble }

    public static func make(for message: Message, account: Account, renderType: ChatItemRenderType, theme: TelegramPresentationTheme) -> ChatMediaPresentation {
        let bubbled = renderType == .bubble
        return make(theme: theme, incoming: message.isIncoming(account, bubbled), bubbled: bubbled)
    }

    public static func make(theme: TelegramPresentationTheme) -> ChatMediaPresentation {
        return make(theme: theme, incoming: false, bubbled: false)
    }

    private static func make(theme: TelegramPresentationTheme, incoming: Bool, bubbled: Bool) -> ChatMediaPresentation {
        let colors = theme.chat.bubble(incoming, bubbled)
        return ChatMediaPresentation(presentation: theme, isIncoming: incoming, isBubble: bubbled, activityBackground: colors.activityBackground, activityForeground: colors.activityForeground,
                                     text: colors.text, grayText: colors.grayText, link: colors.link, waveformBackground: colors.waveformBackground, waveformForeground: colors.waveformForeground)
    }

    public static var empty: ChatMediaPresentation {
        return .init(presentation: theme, isIncoming: true, isBubble: true, activityBackground: .clear, activityForeground: .clear, text: .clear, grayText: .clear, link: .clear, waveformBackground: .clear, waveformForeground: .clear)
    }

    private var variant: BubbleVariant {
        return BubbleVariant(isIncoming, isBubble)
    }

    public var fileThumb: LoomPixelImage {
        let icons = presentation.icons
        return variant.pick(icons[.chatFileThumbBubble_incoming], icons[.chatFileThumbBubble_outgoing], icons[.chatFileThumb])
    }
    public var pauseThumb: LoomPixelImage {
        let icons = presentation.icons
        return variant.pick(icons[.chatMusicPauseBubble_incoming], icons[.chatMusicPauseBubble_outgoing], icons[.chatMusicPause])
    }
    public var playThumb: LoomPixelImage {
        let icons = presentation.icons
        return variant.pick(icons[.chatMusicPlayBubble_incoming], icons[.chatMusicPlayBubble_outgoing], icons[.chatMusicPlay])
    }

    public static var Empty: ChatMediaPresentation {
        return ChatMediaPresentation(presentation: theme, isIncoming: false, isBubble: false, activityBackground: theme.colors.accent, activityForeground: theme.colors.underSelectedColor, text: theme.colors.text, grayText: theme.colors.grayText, link: theme.colors.link, waveformBackground: theme.colors.waveformBackground, waveformForeground: theme.colors.waveformForeground)
    }

    public func isValueEqual(to rhs: ChatMediaPresentation) -> Bool {
        return self === rhs
    }
}

private func generatePollReplyBarIcon(color: PlatformColor) -> LoomPixelImage {
    let x = floorToScreenPixels(System.backingScale, (14 - 10.5) / 2)
    let bars = [(8.0, 0.0), (5.0, 4.0), (11.0, 8.0)].map { height, offset in
        "<rect x=\"\(x + offset)\" y=\"\(13 - height)\" width=\"2.5\" height=\"\(height)\" rx=\"1.25\"/>"
    }
    return renderThemeArtwork(NSMakeSize(14, 14), [.shape(bars.joined(), color)])
}

private func generatePollReplyCheckIcon(backgroundColor: PlatformColor, checkColor: PlatformColor, isMultiple: Bool) -> LoomPixelImage {
    let box = isMultiple ? #"<rect x="1" y="1" width="12" height="12" rx="3"/>"# : #"<circle cx="7" cy="7" r="6"/>"#
    let check = #"<path d="M4.5 7L6.5 9.5L10 5" fill="none" stroke="black" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>"#
    return renderThemeArtwork(NSMakeSize(14, 14), [.shape(box, backgroundColor), .shape(check, checkColor)])
}

enum BubbleVariant: Int {
    case plain
    case incomingBubbled
    case outgoingBubbled

    init(_ incoming: Bool, _ bubbled: Bool) {
        self = bubbled ? incoming ? .incomingBubbled : .outgoingBubbled : .plain
    }

    func pick<T>(_ incoming: @autoclosure () -> T, _ outgoing: @autoclosure () -> T, _ plain: @autoclosure () -> T) -> T {
        switch self {
        case .incomingBubbled: return incoming()
        case .outgoingBubbled: return outgoing()
        case .plain: return plain()
        }
    }
}

public final class BubbleColors {
    public let text: PlatformColor
    public let grayText: PlatformColor
    public let link: PlatformColor
    public let selectText: PlatformColor
    public let redUI: PlatformColor
    public let greenUI: PlatformColor
    public let activity: PlatformColor
    public let activityBackground: PlatformColor
    public let activityForeground: PlatformColor
    public let waveformBackground: PlatformColor
    public let waveformForeground: PlatformColor
    public let monospacedPre: PlatformColor
    public let monospacedCode: PlatformColor
    public let bubbleBackground: PlatformColor
    public let pollOptionBorder: PlatformColor
    public let strokeLinks: Bool
    private let opaqueBackground: PlatformColor
    private let isBubbled: Bool

    init(_ p: ColorPalette, _ variant: BubbleVariant) {
        text = variant.pick(p.textBubble_incoming, p.textBubble_outgoing, p.text)
        grayText = variant.pick(p.grayTextBubble_incoming, p.grayTextBubble_outgoing, p.grayText)
        link = variant.pick(p.linkBubble_incoming, p.linkBubble_outgoing, p.accent)
        selectText = variant.pick(p.selectTextBubble_incoming, p.selectTextBubble_outgoing, p.selectText)
        redUI = variant.pick(p.redBubble_incoming, p.redBubble_outgoing, p.redUI)
        greenUI = variant.pick(p.greenBubble_incoming, p.greenBubble_outgoing, p.greenUI)
        activity = variant.pick(p.webPreviewActivityBubble_incoming, p.webPreviewActivityBubble_outgoing, p.webPreviewActivity)
        activityBackground = variant.pick(p.fileActivityBackgroundBubble_incoming, p.fileActivityBackgroundBubble_outgoing, p.fileActivityBackground)
        activityForeground = variant.pick(p.fileActivityForegroundBubble_incoming, p.fileActivityForegroundBubble_outgoing, p.fileActivityForeground)
        waveformBackground = variant.pick(p.waveformBackgroundBubble_incoming, p.waveformBackgroundBubble_outgoing, p.waveformBackground)
        waveformForeground = variant.pick(p.waveformForegroundBubble_incoming, p.waveformForegroundBubble_outgoing, p.waveformForeground)
        monospacedPre = variant.pick(p.textBubble_incoming, p.textBubble_outgoing, p.monospacedPre)
        monospacedCode = variant.pick(p.textBubble_incoming, p.textBubble_outgoing, p.monospacedCode)
        bubbleBackground = variant.pick(p.bubbleBackground_incoming, p.blendedOutgoingColors, .clear)
        pollOptionBorder = grayText.withAlphaComponent(0.2)
        isBubbled = variant != .plain
        strokeLinks = isBubbled || link == text
        opaqueBackground = isBubbled ? bubbleBackground : p.chatBackground
    }

    public var background: PlatformColor {
        return isBubbled && System.supportsTransparentFontDrawing ? .clear : opaqueBackground
    }
}

public enum ChatServiceIcon: Hashable {
    case gotoMessage
    case share
    case replySwipe
    case actionUrl
    case actionShare
    case actionProfile
    case actionCopy
    case actionWebUrl
    case invoice
}

public final class TelegramChatColors {

    private enum ImageKey: Hashable {
        case premium(LoomColor, CGFloat)
        case service(ChatServiceIcon)
        case percentage(BubbleVariant, Int, Int)
    }

    public let palette: ColorPalette
    @usableFromInline let plainColors: BubbleColors
    @usableFromInline let incomingColors: BubbleColors
    @usableFromInline let outgoingColors: BubbleColors
    private let imagesLock = NSLock()
    private var images: [ImageKey: LoomPixelImage] = [:]
    private(set) var generatedPercentageImageCount: Int = 0

    public init(_ palette: ColorPalette, _: Bool) {
        self.palette = palette
        self.plainColors = BubbleColors(palette, .plain)
        self.incomingColors = BubbleColors(palette, .incomingBubbled)
        self.outgoingColors = BubbleColors(palette, .outgoingBubbled)
    }

    @inlinable public func bubble(_ incoming: Bool, _ bubbled: Bool) -> BubbleColors {
        return bubbled ? incoming ? incomingColors : outgoingColors : plainColors
    }

    private func cachedImage(_ key: ImageKey, make: () -> LoomPixelImage) -> LoomPixelImage {
        imagesLock.lock()
        if let image = images[key] {
            imagesLock.unlock()
            return image
        }
        imagesLock.unlock()
        let image = make()
        imagesLock.lock()
        defer {
            imagesLock.unlock()
        }
        if let existing = images[key] {
            return existing
        }
        images[key] = image
        if case .percentage = key {
            generatedPercentageImageCount += 1
        }
        return image
    }

    public func premiumBadge(_ color: PlatformColor) -> LoomPixelImage {
        cachedImage(.premium(color.cgColor, System.backingScale)) { generatePremium(false, color: color, small: true) }
    }

    func percentageImage(_ variant: BubbleVariant, value: Int) -> LoomPixelImage {
        let value = max(0, min(100, value))
        return cachedImage(.percentage(variant, value, ThemeInk.generation)) {
            var theme = palette.isDark ? LoomTheme.dark : .light
            theme.colors["text"] = palette.text.cgColor
            theme.colors["textBubble_incoming"] = palette.textBubble_incoming.cgColor
            theme.colors["textBubble_outgoing"] = palette.textBubble_outgoing.cgColor
            return ThemeInk.poll.image(state: ["percent": .int(value), "incoming": .bool(variant == .incomingBubbled), "bubbled": .bool(variant != .plain)],
                                       theme: theme, scale: System.backingScale, space: deviceColorSpace)
        }
    }

    public func serviceIcon(_ icon: ChatServiceIcon, theme: TelegramPresentationTheme) -> LoomPixelImage {
        return cachedImage(.service(icon)) {
            let hooks = TelegramThemeHooks.shared
            let image: LoomImage
            switch icon {
            case .gotoMessage: image = hooks.image(.iconGotoBubbleMessage)
            case .share, .replySwipe: image = hooks.image(.iconChannelShare)
            case .actionUrl: image = hooks.image(.iconInlineBotUrl)
            case .actionShare: image = hooks.image(.iconInlineBotShare)
            case .actionProfile: image = hooks.image(.iconInlineBotProfile)
            case .actionCopy: image = hooks.image(.iconInlineBotCopy)
            case .actionWebUrl: image = TelegramVectorIcons.named("Icon_InlineBotWeb")!
            case .invoice: image = hooks.image(.iconChatInvoice)
            }
            return image.precomposed(theme.chatServiceItemTextColor.cgColor, flipHorizontal: icon == .replySwipe)
        }
    }

    public func pollPercentAnimatedIcons(_ incoming: Bool, _ bubbled: Bool, from fromValue: CGFloat, to toValue: CGFloat, duration: Double) -> [LoomPixelImage] {
        let minimumFrameDuration = 1.0 / 60
        let numberOfFrames = max(1, Int(duration / minimumFrameDuration))
        let variant = BubbleVariant(incoming, bubbled)
        return (0 ..< numberOfFrames).map { i in
            let t = CGFloat(i) / CGFloat(numberOfFrames)
            return percentageImage(variant, value: Int(round((1.0 - t) * fromValue + t * toValue)))
        }
    }

    public func pollPercentAnimatedIcon(_ incoming: Bool, _ bubbled: Bool, value: Int) -> LoomPixelImage {
        return percentageImage(BubbleVariant(incoming, bubbled), value: value)
    }

    public func webPreviewActivity(_ colors: PeerNameColors, message: Message, account: Account, bubbled: Bool) -> PeerNameColors.Colors {
        return peerActivity(colors, peer: message.effectiveAuthor, incoming: message.isIncoming(account, bubbled), bubbled: bubbled)
    }

    public func peerActivity(_ colors: PeerNameColors, peer: Peer?, incoming: Bool, bubbled: Bool) -> PeerNameColors.Colors {
        let author = peer?.namePeerColor.map { colors.get($0) }
        if incoming, let author, !palette.parent.isMonochrome {
            return author
        }
        let main = bubble(incoming, bubbled).activity
        let secondary = author?.secondary.map { _ in main.withAlphaComponent(0.2) }
        let tertiary = author?.tertiary.map { _ in main.withAlphaComponent(0.2) }
        return .init(main: main, secondary: secondary, tertiary: tertiary)
    }

    public func pollOptionUnselectedImage(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme? = nil) -> LoomPixelImage {
        let icons = icons ?? theme.icons
        return BubbleVariant(incoming, bubbled).pick(icons[.chatPollVoteUnselectedBubble_incoming], icons[.chatPollVoteUnselectedBubble_outgoing], icons[.chatPollVoteUnselected])
    }
    public func pollSquareUnselected(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_square_unselected_incoming], icons[.poll_square_unselected_outgoing], icons[.poll_square_unselected])
    }
    public func pollSelected(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_selected_incoming], icons[.poll_selected_outgoing], icons[.poll_selected])
    }
    public func pollSelection(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_selection_incoming], icons[.poll_selection_outgoing], icons[.poll_selection])
    }
    public func todoSelected(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.todo_selected_other_incoming], icons[.todo_selected_other_outgoing], icons[.todo_selection])
    }
    public func todoSelection(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.todo_selection_other_incoming], icons[.todo_selection_other_outgoing], icons[.todo_selected])
    }
    public func pollSquareSelected(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_square_selected_incoming], icons[.poll_square_selected_outgoing], icons[.poll_square_selected])
    }
    public func pollSquareSelection(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_square_selection_incoming], icons[.poll_square_selection_outgoing], icons[.poll_square_selection])
    }
    public func pollSelectedCorrect(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_selected_correct_incoming], icons[.poll_selected_correct_outgoing], icons[.poll_selected_correct])
    }
    public func pollSelectedIncorrect(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.poll_selected_incorrect_incoming], icons[.poll_selected_incorrect_outgoing], icons[.poll_selected_incorrect])
    }
    public func channelInfoPromo(_ incoming: Bool, _ bubbled: Bool, icons: TelegramIconsTheme) -> LoomPixelImage {
        return BubbleVariant(incoming, bubbled).pick(icons[.channel_info_promo_bubble_incoming], icons[.channel_info_promo_bubble_outgoing], icons[.channel_info_promo])
    }

    public func pollReplyIcon(_ incoming: Bool, _ bubbled: Bool) -> LoomPixelImage {
        return generatePollReplyBarIcon(color: bubble(incoming, bubbled).text)
    }
    public func pollReplyOptionIcon(_ incoming: Bool, _ bubbled: Bool, isMultiple: Bool) -> LoomPixelImage {
        let variant = BubbleVariant(incoming, bubbled)
        let checkColor = variant.pick(palette.bubbleBackground_incoming, palette.blendedOutgoingColors, palette.background)
        return generatePollReplyCheckIcon(backgroundColor: bubble(incoming, bubbled).text, checkColor: checkColor, isMultiple: isMultiple)
    }
}
