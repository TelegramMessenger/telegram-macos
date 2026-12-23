import Foundation
import LoomUI; import PlatformServices
import ChatCore
import ChatDrawnRows
import ChatModeTypes
import Postbox
import Strings
import TelegramCore
import TelegramTheme
import LoomCore
import InputView

extension ChatCompactChrome {
    public struct Channel {
        public let views: ChatHostSelectableText
        public let viewsIcon: CGImage
        public let signature: ChatHostSelectableText?
        public let viewsImageFrame: CGRect
        public let viewsFrame: CGRect
        public let signatureFrame: CGRect?
        public let rightLead: CGFloat
        public var share: Bool
        public let signatureName: String?
        public let viewsTooltip: String

        func appendListStamp(at stamp: CGRect, to chrome: inout ChatLoomDrawnRowChrome) {
            chrome.marks.append(.init(image: viewsIcon, frame: viewsImageFrame.offsetBy(dx: stamp.minX, dy: stamp.minY)))
            chrome.parts.append(.init(suffix: "lv", text: .init(views, drawingSize: viewsFrame.size,
                                                               origin: viewsFrame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
            if let signature, let frame = signatureFrame {
                chrome.parts.append(.init(suffix: "lp", text: .init(signature, drawingSize: frame.size,
                                                                   origin: frame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
            }
            chrome.families.insert(.status)
        }
    }

    private static let nonprintingSignatureCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    public static func hasProfiles(_ message: Message) -> Bool {
        guard let channel = message.peers[message.id.peerId] as? TelegramChannel, case let .broadcast(info) = channel.info else { return false }
        return info.flags.contains(.messagesShouldHaveProfiles)
    }

    public static func views(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool, lead: CGFloat = 0) -> Channel?? {
        guard message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) else { return .some(nil) }
        guard var channel = channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: isList, lead: lead) else { return nil }
        channel.share = false
        return channel
    }

    public static func isChannelMetadata(_ attribute: MessageAttribute) -> Bool {
        attribute is ViewCountMessageAttribute || attribute is AuthorSignatureMessageAttribute || attribute is ForwardCountMessageAttribute
    }

    public static func channel(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, overlay: Bool = false, interactiveMedia: Bool = false, isList: Bool = false, profiles: Bool = false, lead: CGFloat = 0) -> Channel? {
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
        let signature = profiles ? nil : author?.layout
        let facts: Value = [
            "icon": ChatHistoryStatus.size(icon.backingSize), "views": ChatHistoryStatus.size(views.layoutSize),
            "signature": ChatHistoryStatus.size(signature?.layoutSize), "lead": .double(Double(lead)), "overlay": .bool(overlay),
            "height": .double(Double(ChatCompactRowGeometry.rightHeight)), "m": ChatHistoryMetrics.current.status
        ]
        guard let plan = ChatHistoryStatus.plan("channel", facts), let imageFrame = ChatHistoryStatus.rect(plan["icon"]),
              let viewsFrame = ChatHistoryStatus.rect(plan["views"]), let rightLead = plan["lead"]?.asFiniteDouble else { return nil }
        let signatureFrame = ChatHistoryStatus.rect(plan["signature"])
        let share = !profiles && isIncoming && !message.isScheduledMessage && !interaction.assistantLayout && !interaction.isLogInteraction
            && !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        return Channel(views: views, viewsIcon: icon, signature: signature, viewsImageFrame: imageFrame, viewsFrame: viewsFrame, signatureFrame: signatureFrame,
                       rightLead: rightLead, share: share, signatureName: author?.name,
                       viewsTooltip: viewsTooltip(max(0, viewCount), forwardCount: message.attributes.compactMap { $0 as? ForwardCountMessageAttribute }.last?.count))
    }

    public static func viewsTooltip(_ viewCount: Int, forwardCount: Int?) -> String {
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

    public static func addChannel(_ channel: Channel, stamp: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: stamp.minX, dy: stamp.minY) }
        guard chrome.mark(channel.viewsIcon, frame: place(channel.viewsImageFrame)),
              chrome.add("lv", channel.views, at: place(channel.viewsFrame).origin) != nil else { return false }
        if let signature = channel.signature, let rect = channel.signatureFrame {
            guard chrome.add("lp", signature, at: place(rect).origin) != nil else { return false }
        }
        chrome.families.insert(.status)
        return true
    }

    public static func addChannel(_ channel: Channel, stamp: CGRect, families: inout ChatLoomBubbleFamilies, to extras: inout ChatLoomTextBubble.Extras) -> Bool {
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

    public static func shareButton(bubble: CGRect, stamp: CGRect, presentation: TelegramPresentationTheme, scale: CGFloat, listWidth: CGFloat? = nil,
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
