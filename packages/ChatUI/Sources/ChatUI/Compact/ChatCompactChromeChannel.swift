import Foundation
import LoomUI; import PlatformServices
import ChatCore
import ChatModeTypes
import Strings
import TelegramCore
import TelegramTheme
import LoomCore
import InputView

extension ChatCompactChrome {
    struct Channel {
        let views: ChatHostSelectableText
        let viewsIcon: LoomPixelImage
        let signature: ChatHostSelectableText?
        var share: Bool
        let signatureName: String?
        let viewsTooltip: String
    }

    private static let nonprintingSignatureCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    static func hasProfiles(_ message: EngineRawMessage) -> Bool {
        guard let channel = message.peers[message.id.peerId] as? TelegramChannel, case let .broadcast(info) = channel.info else { return false }
        return info.flags.contains(.messagesShouldHaveProfiles)
    }

    static func namesPosts(_ message: EngineRawMessage) -> Bool {
        guard ChatHistoryMetrics.current.channelPostName, let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info else { return false }
        return !hasProfiles(message)
    }

    static func views(_ message: EngineRawMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool) -> Channel?? {
        guard message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) else { return .some(nil) }
        guard var channel = channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: isList) else { return nil }
        channel.share = false
        return channel
    }

    static func isChannelMetadata(_ attribute: EngineMessage.Attribute) -> Bool {
        attribute is ViewCountMessageAttribute || attribute is AuthorSignatureMessageAttribute || attribute is ForwardCountMessageAttribute
    }

    static func channel(_ message: EngineRawMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, overlay: Bool = false, interactiveMedia: Bool = false, isList: Bool = false, profiles: Bool = false, showsAuthor: Bool = false) -> Channel? {
        guard let viewCount = message.attributes.compactMap({ $0 as? ViewCountMessageAttribute }).first?.count else { return nil }
        let signed = message.attributes.compactMap { $0 as? AuthorSignatureMessageAttribute }.first?.signature
        let name = signed.flatMap { $0.trimmingCharacters(in: nonprintingSignatureCharacters).isEmpty ? nil : $0 }
        let surface = ChatHistoryStatus.Surface(list: isList, incoming: isIncoming, overlay: overlay, media: interactiveMedia)
        guard let plan = ChatHistoryStatus.plan("channelLabels", surface.facts(["count": .int(max(0, viewCount)), "signature": name.map(Value.string) ?? .null])),
            let look = ChatHistoryStatus.Look(plan, presentation: presentation), let count = plan["count"]?.asString,
            let views = line(ChatTextSpans(count, color: look.ink, font: look.font), interactions: TextViewInteractions()),
            let icon = look.icon("viewsIcon") else { return nil }
        let author = name.flatMap { name -> (name: String, layout: ChatHostSelectableText)? in
            guard let text = plan["signature"]?.asString,
                  let layout = line(ChatTextSpans(text, color: look.ink, font: look.font), interactions: TextViewInteractions()),
                  ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: layout.layoutSize)) else {
                return nil
            }
            return (name, layout)
        }
        let signature = showsAuthor ? nil : author?.layout
        let share = !profiles && isIncoming && !message.isScheduledMessage && !interaction.assistantLayout && !interaction.isLogInteraction
            && !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        return Channel(views: views, viewsIcon: icon, signature: signature, share: share, signatureName: author?.name,
                       viewsTooltip: viewsTooltip(max(0, viewCount), forwardCount: message.attributes.compactMap { $0 as? ForwardCountMessageAttribute }.last?.count))
    }

    static func viewsTooltip(_ viewCount: Int, forwardCount: Int?) -> String {
        var views = L.channelStats.viewsCount(viewCount)
        if viewCount == 1, views == "1 views" {
            views = L.chat.rowItemViewsCount(viewCount)
        }
        var counts = [views.replacingOccurrences(of: "\(viewCount)", with: viewCount.formattedWithSeparator)]
        if let forwardCount, forwardCount >= 0 {
            var shares = L.channelStats.sharesCount(forwardCount)
            if forwardCount == 1, shares == "1 shares" {
                shares = L.chat.rowItemSharesCount(forwardCount)
            }
            counts.append(shares.replacingOccurrences(of: "\(forwardCount)", with: forwardCount.formattedWithSeparator))
        }
        return counts.joined(separator: "\n")
    }

    static func shareButton(bubble: CGRect, stamp: CGRect, presentation: TelegramPresentationTheme, scale: CGFloat, listWidth: CGFloat? = nil,
                                   shares: Bool, source: Bool = false, pinned: Bool = false, incoming: Bool = true) -> ChatLoomDrawnRowChrome.Button? {
        let wallpaper = presentation.backgroundMode.hasWallpaper
        guard let plan = ChatHistoryStatus.plan("shareButton", [
            "bubble": ChatLoomDrawnRecord.rect(bubble), "stamp": ChatLoomDrawnRecord.rect(stamp), "scale": .double(scale),
            "list": listWidth.map { .double($0) } ?? .null, "shares": .bool(shares), "source": .bool(source), "pinned": .bool(pinned), "incoming": .bool(incoming)
        ]), let frame = ChatHistoryStatus.rect(plan["frame"]), listWidth != nil || ChatLoomDrawnChrome.valid(frame) else { return nil }
        let goes = plan["goes"]?.isTruthy == true
        let icon = wallpaper ? presentation.chat.serviceIcon(goes ? .gotoMessage : .share, theme: presentation)
            : presentation.icons[goes ? .chat_goto_message : .chat_share_message]
        return (frame, icon, wallpaper && listWidth != nil ? presentation.chatServiceItemColor : nil,
                wallpaper && listWidth == nil ? presentation.blurServiceColor : nil, frame.height / 2)
    }
}
