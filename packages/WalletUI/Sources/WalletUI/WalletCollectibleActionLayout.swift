import Cocoa
import LoomCore
import LoomUI
import TGUIKit

struct WalletCollectibleActionLayout {
    let title: String
    let width: CGFloat
    let iconSize: CGSize
    let textLayout: LoomHostTextLayout?

    init(title: String, width: CGFloat, iconSize: CGSize, gift: Bool, foreground: NSColor) {
        self.title = title
        self.width = width
        self.iconSize = iconSize
        let color = gift ? foreground.withAlphaComponent(0.8) : foreground
        let text = NSAttributedString.initialize(string: title, color: color, font: .normal(.text))
        textLayout = TextSystem.shapeAttributedText(text, maxWidth: max(1, width - 16), alignment: .center, lineLimit: gift ? nil : 2)
    }

    static func width(for count: Int, at contentWidth: CGFloat, gift: Bool) -> CGFloat {
        let inset: CGFloat = gift ? 10 : 20
        let available = max(0, contentWidth - 2 * inset - CGFloat(max(0, count - 1)) * 10)
        let width = available / CGFloat(max(count, 1))
        return gift ? width : floor(width)
    }

    var preferredGiftHeight: CGFloat {
        19 + iconSize.height + (textLayout?.size.height ?? 0)
    }

    static func registrationKey(id: String) -> String {
        "collectible-action-" + id
    }

    func record(index: Int, id: String, icon: String, restricted: Bool, gift: Bool, height: CGFloat, scale: CGFloat, registry: LoomHostText) -> Value {
        let size = textLayout?.size ?? .zero
        let iconTop = gift ? 5 : floor((height - iconSize.height - 4 - size.height) / 2)
        let textTop = gift ? height - size.height - 10 : iconTop + iconSize.height + 4
        let left = (gift ? 10.0 : 20.0) + CGFloat(index) * (width + 10)
        let offset = left - (left * scale).rounded() / scale
        let key = Self.registrationKey(id: id)
        let spans: Value
        if let textLayout {
            spans = registry.registerWalletSpans(textLayout, id: key)
        } else {
            registry.unregister(key)
            spans = .list([])
        }
        return .record([
            "id": .string(id), "icon": .string(icon), "restricted": .bool(restricted), "title": .string(title), "titleSpans": spans,
            "width": .double(width), "offset": .double(offset),
            "iconWidth": .double(iconSize.width), "iconHeight": .double(iconSize.height),
            "iconLeft": .double(CGFloat(roundf(Float((width - iconSize.width) / 2)))), "iconTop": .double(iconTop),
            "textWidth": .double(size.width), "textHeight": .double(size.height),
            "textLeft": .double(CGFloat(roundf(Float((width - size.width) / 2)))), "textTop": .double(textTop),
        ])
    }
}
