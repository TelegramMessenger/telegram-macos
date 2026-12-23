import LoomUI; import PlatformServices; import Foundation
import ChatCore
import ChatDrawnRows
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import Colors
import InputView
import ChatModeTypes

extension ChatCompactChrome {
    public struct Paid {
        public let count: ChatHostSelectableText
        public let icon: CGImage
        public let iconFrame: CGRect
        public let countFrame: CGRect
        public let lead: CGFloat
    }

    private static let paidIconLock = NSLock()
    private static var paidIcons: [String: CGImage] = [:]

    public static func paidIcon(_ color: PlatformColor) -> CGImage {
        let key = "\(color.argb)"
        paidIconLock.lock()
        defer { paidIconLock.unlock() }
        if let cached = paidIcons[key] { return cached }
        let icon = TelegramThemeHooks.shared.image(.iconPaidMessageStatus).precomposed(color)
        if paidIcons.count >= 32 { paidIcons.removeAll(keepingCapacity: true) }
        paidIcons[key] = icon
        return icon
    }

    public static func paid(_ message: Message, presentation: TelegramPresentationTheme, isIncoming: Bool, lead: CGFloat, count messageCount: Int = 1,
                     overlay: Bool = false, interactiveMedia: Bool = false, isList: Bool = false) -> Paid?? {
        guard let stars = message.paidStarsAttribute else { return .some(nil) }
        guard let plan = ChatCompactPaidPresentation.plan("stamp", [
            .int(Int(stars.stars.value)), .int(messageCount), .bool(message.id.peerId.namespace == Namespaces.Peer.CloudUser)
        ]) else { return .some(nil) }
        let surface = ChatHistoryStatus.Surface(list: isList, incoming: isIncoming, overlay: overlay, media: interactiveMedia)
        guard let look = ChatHistoryStatus.look(surface, presentation: presentation), let color = look.ink("paidInk"), let font = look.font("paidFont"),
              let icon = look.ink("paidTint").map(paidIcon) ?? look.icon("paidIcon"), let title = plan["text"]?.asString,
              let count = line(ChatTextSpans(title, color: color, font: font), interactions: TextViewInteractions()) else { return nil }
        let iconSize = icon.backingSize
        let textSize = count.layoutSize
        guard let frames = ChatCompactPaidPresentation.plan("stampFrames", [
            .double(Double(lead)), .double(Double(ChatCompactRowGeometry.rightHeight)),
            ChatCompactPaidPresentation.geometry([iconSize.width, iconSize.height]),
            ChatCompactPaidPresentation.geometry([textSize.width, textSize.height])
        ]), let iconFrame = ChatCompactPaidPresentation.rect(frames["icon"]),
            let countFrame = ChatCompactPaidPresentation.rect(frames["text"]) else { return nil }
        return Paid(count: count, icon: icon, iconFrame: iconFrame, countFrame: countFrame, lead: countFrame.maxX)
    }

    public static func addPaid(_ paid: Paid, stamp: CGRect, families: inout ChatLoomBubbleFamilies, to extras: inout ChatLoomTextBubble.Extras) -> Bool {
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

public enum ChatCompactPaidPresentation {
    private static let document = ChatPresentationDocument("chat.paid.presentation", bundle: .module)

    static func plan(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        guard case let .record(plan)? = document.value(name, arguments, slot: "output") else { return nil }
        return plan
    }

    static func geometry(_ values: [CGFloat]) -> Value {
        .list(values.map { .double(Double($0)) })
    }

    static func rect(_ value: Value?) -> CGRect? {
        guard let values = value?.asList, values.count == 4,
              let x = values[0].asFiniteDouble, let y = values[1].asFiniteDouble,
              let width = values[2].asFiniteDouble, let height = values[3].asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public static func label(amount: Int64, preview: Bool, admin: Bool, symbol: String) -> (kind: String, text: String)? {
        guard let result = plan("media", [.int(Int(amount)), .bool(preview), .bool(admin), .string(symbol)]),
              let kind = result["kind"]?.asString, let text = result["text"]?.asString else { return nil }
        return (kind, text)
    }

    public static func overlay(_ content: CGRect, text: CGSize, unlock: Bool) -> (frame: CGRect, textOrigin: CGPoint, radius: CGFloat)? {
        guard let result = plan("mediaOverlay", [
            geometry([content.minX, content.minY, content.width, content.height]), geometry([text.width, text.height]), .bool(unlock)
        ]), let frame = rect(result["plate"]), let textFrame = rect(result["text"]), let radius = result["radius"]?.asFiniteDouble else { return nil }
        return (frame, textFrame.origin, CGFloat(radius))
    }
}
