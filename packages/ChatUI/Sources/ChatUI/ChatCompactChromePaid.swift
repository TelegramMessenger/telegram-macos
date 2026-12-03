import Cocoa
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

extension ChatCompactChrome {
    struct Paid {
        let count: ChatHostSelectableText
        let icon: CGImage
        let iconFrame: CGRect
        let countFrame: CGRect
        let lead: CGFloat
    }

    private static let paidIconLock = NSLock()
    private static var paidIcons: [String: CGImage] = [:]

    static func paidIcon(_ color: NSColor) -> CGImage {
        let key = "\(color.argb)"
        paidIconLock.lock()
        defer { paidIconLock.unlock() }
        if let cached = paidIcons[key] { return cached }
        let icon = TelegramThemeHooks.shared.image(.iconPaidMessageStatus).precomposed(color)
        if paidIcons.count >= 32 { paidIcons.removeAll(keepingCapacity: true) }
        paidIcons[key] = icon
        return icon
    }

    static func paid(_ message: Message, presentation: TelegramPresentationTheme, isIncoming: Bool, lead: CGFloat, count messageCount: Int = 1,
                     overlayColor: NSColor? = nil, isList: Bool = false) -> Paid?? {
        guard let stars = message.paidStarsAttribute, message.id.peerId.namespace != Namespaces.Peer.CloudUser else { return .some(nil) }
        let color: NSColor
        let icon: CGImage
        if let overlayColor {
            color = overlayColor
            icon = paidIcon(overlayColor)
        } else if isList {
            color = presentation.colors.grayText
            icon = paidIcon(presentation.colors.grayIcon)
        } else {
            color = presentation.chat.grayText(isIncoming, true)
            icon = isIncoming ? presentation.icons.chatPaidMessageInBubble_incoming : presentation.icons.chatPaidMessageInBubble_outgoing
        }
        let string = NSAttributedString.initialize(string: "\(Int64(messageCount) * stars.stars.value)", color: color, font: isList ? .normal(.short) : .normal(.small))
        guard let count = line(string, interactions: TextViewInteractions()) else { return nil }
        let size = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight)
        var iconFrame = size.bounds.focus(icon.backingSize)
        iconFrame.origin.x = lead + 2
        iconFrame.origin.y -= 1
        var countFrame = size.bounds.focus(count.layoutSize)
        countFrame.origin.x = iconFrame.maxX + 2
        return Paid(count: count, icon: icon, iconFrame: iconFrame, countFrame: countFrame, lead: countFrame.maxX)
    }

    static func addPaid(_ paid: Paid, stamp: CGRect, families: inout ChatLoomBubbleFamilies, to extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let icon = paid.iconFrame.offsetBy(dx: stamp.minX, dy: stamp.minY)
        let origin = paid.countFrame.offsetBy(dx: stamp.minX, dy: stamp.minY).origin
        guard ChatLoomTextBubble.valid(icon), let used = ChatLoomTextBubble.textFamilies(paid.count),
              ChatLoomTextBubble.valid(CGRect(origin: origin, size: paid.count.layoutSize)) else { return false }
        families.formUnion(used)
        families.insert(.status)
        extras.parts.append(ChatLoomTextBubble.Part(suffix: "$", text: ChatLoomTextBubble.Text(paid.count, drawingSize: paid.count.layoutSize, origin: origin)))
        extras.marks.append(ChatLoomTextBubble.Check(image: paid.icon, frame: icon))
        return true
    }
}
