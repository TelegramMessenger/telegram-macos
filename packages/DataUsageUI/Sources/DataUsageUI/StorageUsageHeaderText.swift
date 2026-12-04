import AppKit
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

final class StorageUsageHeaderText {
    private struct Request: Equatable {
        var title: String
        var subtitle: String
        var width: CGFloat
        var palette: Int
        var appearance: ObjectIdentifier
    }

    let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
    weak var view: LoomView?
    private var previous: (Request, Value)?

    func layout(title: String, subtitle: String, width: CGFloat) -> Value {
        guard Thread.isMainThread, let view else { return .null }
        let presentation = theme
        let palette = view.theme.identity
        let request = Request(title: title, subtitle: subtitle, width: width, palette: palette, appearance: ObjectIdentifier(presentation))
        if let previous, previous.0 == request { return previous.1 }
        let heading = NSAttributedString(string: title, attributes: [
            .font: presentation.fonts.medium(.header), .foregroundColor: presentation.colors.text
        ])
        let body = NSMutableAttributedString(string: subtitle, attributes: [
            .font: presentation.fonts.normal(.text), .foregroundColor: presentation.colors.listGrayText
        ])
        body.detectBoldColorInString(with: presentation.fonts.medium(.text))
        let titleLayout = TextSystem.shapeAttributedText(heading, maxWidth: width, alignment: .center)
        let subtitleLayout = TextSystem.shapeAttributedText(body, maxWidth: width, alignment: .center)
        let value = Value.record([
            "title": spans(heading, layout: titleLayout, palette: palette, id: "storageUsage:title"),
            "subtitle": spans(body, layout: subtitleLayout, palette: palette, id: "storageUsage:subtitle"),
            "subtitleWidth": .double(Double(subtitleLayout?.size.width ?? 0)),
            "spokenSubtitle": .string(TGUIKitAccessibility.spokenText(body))
        ])
        previous = (request, value)
        return value
    }

    private func spans(_ text: NSAttributedString, layout: LoomHostTextLayout?, palette: Int, id: String) -> Value {
        guard let layout else {
            registry.unregister(id)
            return .list(text.length == 0 ? [] : [.record(["text": .string(text.string)])])
        }
        let generation = registry.register(id, layout.withPaletteIdentity(palette))
        return .list([.record(["text": .string(text.string), "host": .string(id), "gen": .int(Int(generation))])])
    }
}
