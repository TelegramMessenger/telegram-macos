import LoomUI; import PlatformServices; import Foundation
import ChatCore
import LoomCore
import TelegramCore
import TelegramTheme
import Colors
import InputView
import ChatModeTypes

extension ChatCompactChrome {
    struct Paid {
        let count: ChatHostSelectableText
        let icon: LoomPixelImage
    }

    private static let paidIcons = MemoryCache<UInt32, LoomPixelImage>(maximumCount: 32)

    static func paidIcon(_ color: PlatformColor) -> LoomPixelImage {
        paidIcons.value(color.argb) { themeImage(.iconPaidMessageStatus).precomposed(color) }
    }

    static func paid(_ stars: PaidStarsMessageAttribute?, count messages: Int, peerId: EnginePeer.Id?, look: ChatHistoryStatus.Look) -> Paid? {
        guard let stars, let peerId, let plan = ChatCompactPaidPresentation.plan("stamp", [
            .int(Int(stars.stars.value)), .int(messages), .bool(peerId.namespace == Namespaces.Peer.CloudUser)
        ]), let color = look.ink("paidInk"), let font = look.font("paidFont"), let icon = look.ink("paidTint").map(paidIcon) ?? look.icon("paidIcon"),
            let title = plan["text"]?.asString, let count = line(ChatTextSpans(title, color: color, font: font), interactions: TextViewInteractions()) else { return nil }
        return Paid(count: count, icon: icon)
    }
}

enum ChatCompactPaidPresentation {
    private static let document = ChatPresentationDocument("chat.paid.presentation", bundle: .module)

    static func plan(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        guard case let .record(plan)? = document.value(name, arguments, slot: "output") else { return nil }
        return plan
    }

    static func label(amount: Int64, preview: Bool, admin: Bool, symbol: String) -> (kind: String, text: String)? {
        guard let result = plan("media", [.int(Int(amount)), .bool(preview), .bool(admin), .string(symbol)]),
              let kind = result["kind"]?.asString, let text = result["text"]?.asString else { return nil }
        return (kind, text)
    }

    static func overlay(_ content: CGRect, text: CGSize, unlock: Bool) -> (frame: CGRect, textOrigin: CGPoint, radius: CGFloat)? {
        guard let result = plan("mediaOverlay", [
            .list([content.minX, content.minY, content.width, content.height].map { .double($0) }), ChatHistoryStatus.size(text), .bool(unlock)
        ]), let frame = ChatHistoryStatus.rect(result["plate"]), let textFrame = ChatHistoryStatus.rect(result["text"]), let radius = result["radius"]?.asFiniteDouble else { return nil }
        return (frame, textFrame.origin, CGFloat(radius))
    }
}
