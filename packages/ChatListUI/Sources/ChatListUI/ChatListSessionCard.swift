import AppKit
import LoomCore
import LoomUI
import TGUIKit
import TelegramTheme

final class ChatListSessionCard {
    private static let registrations = ["session-title", "session-info", "session-accept", "session-revoke"]
    private let registry: LoomHostText
    private var publication: (item: SuspiciousAuthRowItem, width: CGFloat, scale: CGFloat, appearance: Appearance)?

    init(registry: LoomHostText) {
        self.registry = registry
    }

    static func isInsideAccessibilityRowWindow(id: String, order: [String], in view: LoomView, includes: (String) -> Bool) -> Bool {
        guard let index = order.firstIndex(of: id) else { return false }
        let nativeRowWindow = 100
        let nearbyRows = order.prefix(index + nativeRowWindow + 1)
        guard nearbyRows.count < order.count, let scroll = view.firstScroll(), scroll.scrollOffset.y > 0 else { return true }
        let viewport = view.rect(of: scroll).intersection(view.bounds)
        guard !viewport.isEmpty else { return false }
        let point = CGPoint(x: viewport.midX, y: viewport.minY.nextUp)
        guard let row = view.deepestElement(at: point, where: { includes($0.style.id) }) else { return false }
        return nearbyRows.contains(row.style.id)
    }

    func update(item: ChatListRow?, viewport: CGFloat, scale: CGFloat, appearance: Appearance) -> Value? {
        guard let item = item as? SuspiciousAuthRowItem else {
            guard publication != nil else { return nil }
            publication = nil
            for key in Self.registrations { registry.unregister(key) }
            return .null
        }
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        guard width.isFinite, width > 40 else { return nil }
        if let publication, publication.item === item, publication.width == width,
           publication.scale == scale, publication.appearance == appearance { return nil }

        let captions = item.measureCaptions(width: width)
        let cardWidth = width - 10
        let center: (CGFloat) -> CGFloat = { round((cardWidth - $0) / 2) }
        let half = cardWidth / 2
        let left = floorToScreenPixels(scale, (half - captions.accept.size.width) / 2)
        let right = floorToScreenPixels(scale, half + (half - captions.revoke.size.width) / 2)
        publication = (item, width, scale, appearance)
        return .record([
            "height": .double(captions.height), "cardWidth": .double(cardWidth),
            "title": value(captions.title, key: Self.registrations[0], x: center(captions.title.size.width)),
            "info": value(captions.info, key: Self.registrations[1], x: center(captions.info.size.width)),
            "accept": value(captions.accept, key: Self.registrations[2], x: left),
            "revoke": value(captions.revoke, key: Self.registrations[3], x: right),
            "buttonsY": .double(24 + captions.title.size.height + captions.info.size.height)
        ])
    }

    private func value(_ caption: SuspiciousAuthRowItem.Caption, key: String, x: CGFloat) -> Value {
        var span: [String: Value] = ["text": .string(caption.text)]
        if let layout = caption.layout {
            span["host"] = .string(key)
            span["gen"] = .int(Int(registry.register(key, layout.withFixedColors())))
        } else {
            registry.unregister(key)
        }
        return .record([
            "text": .string(caption.text), "spans": .list([.record(span)]),
            "spoken": .string(TGUIKitAccessibility.spokenText(NSAttributedString(string: caption.text))),
            "x": .double(x), "width": .double(caption.size.width), "height": .double(caption.size.height)
        ])
    }
}
