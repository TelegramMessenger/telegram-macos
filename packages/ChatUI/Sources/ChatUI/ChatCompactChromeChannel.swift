import Cocoa
import Localization
import MessageUtils
import Postbox
import Strings
import TelegramCore
import TelegramTheme
import TGUIKit

extension ChatCompactChrome {
    struct Channel {
        let views: ChatHostSelectableText
        let viewsIcon: CGImage
        let signature: ChatHostSelectableText?
        let viewsImageFrame: CGRect
        let viewsFrame: CGRect
        let signatureFrame: CGRect?
        let rightLead: CGFloat
        var share: Bool
        let fullDatePrefix: String
        let viewsTooltip: String
    }

    static let metadataWidth: CGFloat = 60
    private static let nonprintingSignatureCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    static func hasProfiles(_ message: Message) -> Bool {
        guard let channel = message.peers[message.id.peerId] as? TelegramChannel, case let .broadcast(info) = channel.info else { return false }
        return info.flags.contains(.messagesShouldHaveProfiles)
    }

    static func views(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool, lead: CGFloat = 0) -> Channel?? {
        guard message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) else { return .some(nil) }
        guard var channel = channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: isList, lead: lead) else { return nil }
        channel.share = false
        return channel
    }

    static func isChannelMetadata(_ attribute: MessageAttribute) -> Bool {
        attribute is ViewCountMessageAttribute || attribute is AuthorSignatureMessageAttribute || attribute is ForwardCountMessageAttribute
    }

    static func channel(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, overlay: Bool = false, interactiveMedia: Bool = false, isList: Bool = false, profiles: Bool = false, lead: CGFloat = 0) -> Channel? {
        guard let viewCount = message.attributes.compactMap({ $0 as? ViewCountMessageAttribute }).first?.count else { return nil }
        let gray = isList ? presentation.colors.grayText : overlay ? (interactiveMedia ? NSColor.white : presentation.chatServiceItemTextColor) : presentation.chat.grayText(isIncoming, true)
        let font: NSFont = isList ? .normal(.short) : .normal(.small)
        let viewsString = NSAttributedString.initialize(string: max(1, max(0, viewCount)).prettyNumber, color: gray, font: font)
        guard let views = line(viewsString, interactions: TextViewInteractions()), views.layoutSize.width <= metadataWidth else { return nil }
        let author = message.attributes.compactMap { $0 as? AuthorSignatureMessageAttribute }.first.flatMap { attribute -> (name: String, layout: ChatHostSelectableText)? in
            let name = attribute.signature
            guard !name.trimmingCharacters(in: nonprintingSignatureCharacters).isEmpty,
                  let layout = line(.initialize(string: name.prefixWithDots(13), color: gray, font: font), interactions: TextViewInteractions()),
                  ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: layout.layoutSize)) else {
                return nil
            }
            return (name, layout)
        }
        let signature = profiles ? nil : author?.layout
        let icon: CGImage
        if isList {
            icon = presentation.icons.chatChannelViewsOutBubble
        } else if overlay {
            icon = interactiveMedia ? presentation.icons.chatChannelViewsOverlayBubble : presentation.chatChannelViewsOverlayServiceBubble
        } else {
            icon = isIncoming ? presentation.icons.chatChannelViewsInBubble_incoming : presentation.icons.chatChannelViewsInBubble_outgoing
        }
        let size = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight)
        var x: CGFloat = (overlay ? 4 : 0) + lead
        var imageFrame = size.bounds.focus(icon.backingSize)
        imageFrame.origin.x = x + 2
        x = imageFrame.maxX
        var viewsFrame = size.bounds.focus(views.layoutSize)
        viewsFrame.origin.x = x + 2
        x = viewsFrame.maxX
        var signatureFrame: CGRect?
        if let signature {
            var rect = size.bounds.focus(signature.layoutSize)
            rect.origin.x = x + 2
            x = rect.maxX
            signatureFrame = rect
        }
        let share = !profiles && isIncoming && !message.isScheduledMessage && !interaction.assistantLayout && !interaction.isLogInteraction
            && !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        return Channel(views: views, viewsIcon: icon, signature: signature, viewsImageFrame: imageFrame, viewsFrame: viewsFrame, signatureFrame: signatureFrame,
                       rightLead: x - (overlay ? 4 : 0), share: share, fullDatePrefix: author.map { "\($0.name), " } ?? "",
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

    static func addChannel(_ channel: Channel, stamp: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: stamp.minX, dy: stamp.minY) }
        guard chrome.mark(channel.viewsIcon, frame: place(channel.viewsImageFrame)),
              chrome.add("lv", channel.views, at: place(channel.viewsFrame).origin) != nil else { return false }
        if let signature = channel.signature, let rect = channel.signatureFrame {
            guard chrome.add("lp", signature, at: place(rect).origin) != nil else { return false }
        }
        chrome.families.insert(.status)
        return true
    }

    static func addChannel(_ channel: Channel, stamp: CGRect, families: inout ChatLoomBubbleFamilies, to extras: inout ChatLoomTextBubble.Extras) -> Bool {
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: stamp.minX, dy: stamp.minY) }
        func add(_ suffix: String, _ text: ChatHostSelectableText, _ rect: CGRect) -> Bool {
            let origin = place(rect).origin
            guard let used = ChatLoomTextBubble.textFamilies(text), ChatLoomTextBubble.valid(CGRect(origin: origin, size: text.layoutSize)) else { return false }
            families.formUnion(used)
            extras.parts.append(ChatLoomTextBubble.Part(suffix: suffix, text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
            return true
        }
        let icon = place(channel.viewsImageFrame)
        guard ChatLoomTextBubble.valid(icon), add("v", channel.views, channel.viewsFrame) else { return false }
        extras.marks.append(ChatLoomTextBubble.Check(image: channel.viewsIcon, frame: icon))
        if let signature = channel.signature, let rect = channel.signatureFrame {
            guard add("p", signature, rect) else { return false }
        }
        families.insert(.status)
        return true
    }

    static func shareButton(bubble: CGRect, stamp: CGRect, presentation: TelegramPresentationTheme, scale: CGFloat, listWidth: CGFloat? = nil, source: Bool = false) -> ChatLoomDrawnRowChrome.Button? {
        let size = NSMakeSize((29 + 4) * 1.05, (29 + 4) * 1.05)
        if let width = listWidth {
            let side = floorToScreenPixels(scale, (26 + 4) * 1.05)
            let rect = CGRect(x: width - 20 - size.width, y: stamp.maxY, width: side, height: side)
            let wallpaper = presentation.backgroundMode.hasWallpaper
            let icon = source ? (wallpaper ? presentation.chat.chat_goto_message_bubble(theme: presentation) : presentation.icons.chat_goto_message)
                : (wallpaper ? presentation.chat.chat_share_bubble(theme: presentation) : presentation.icons.chat_share_message)
            return .init(frame: rect, icon: icon,
                         fill: wallpaper ? presentation.chatServiceItemColor : nil, blur: nil, radius: side / 2)
        }
        let point = CGPoint(x: max(bubble.maxX + 10, stamp.maxX + 10), y: bubble.maxY - size.height + 3)
        let side = floorToScreenPixels(scale, (26 + 4) * 1.05)
        let rect = CGRect(origin: point, size: CGSize(width: side, height: side))
        guard ChatLoomDrawnChrome.valid(rect) else { return nil }
        if presentation.backgroundMode.hasWallpaper {
            return ChatLoomDrawnRowChrome.Button(frame: rect, icon: source ? presentation.chat.chat_goto_message_bubble(theme: presentation) : presentation.chat.chat_share_bubble(theme: presentation), fill: nil,
                                                 blur: presentation.blurServiceColor, radius: rect.height / 2)
        }
        return ChatLoomDrawnRowChrome.Button(frame: rect, icon: source ? presentation.icons.chat_goto_message : presentation.icons.chat_share_message, fill: nil, blur: nil, radius: rect.height / 2)
    }
}
