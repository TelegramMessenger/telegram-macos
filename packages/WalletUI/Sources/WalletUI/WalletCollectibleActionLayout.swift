import Cocoa
import LoomCore
import LoomUI
import TGUIKit

enum WalletCollectibleActionLayout {
    static func implementMetrics(_ libraries: LoomLibraries, registry: LoomHostText) {
        var lastArguments: [Value] = []
        var lastMetrics = Value.list([])
        var registered = Set<String>()
        libraries.implement("walletCollectible.actionMetrics") { args in
            guard args.count >= 4, let buttons = args[0].asList, let width = args[1].asDouble else { return .list([]) }
            if args == lastArguments, registered.allSatisfy({ registry.layout($0) != nil }) { return lastMetrics }
            let gift = args[2].isTruthy
            let foreground: NSColor = gift ? (args[3].isTruthy ? .black : .white) : walletClassicAccent
            let color = gift ? foreground.withAlphaComponent(0.8) : foreground
            var current = Set<String>()
            let metrics = buttons.map { button -> Value in
                guard case let .record(fields) = button, let id = fields["id"]?.asString,
                      let action = WalletCollectibleActionRowItem.Action(rawValue: id) else { return .null }
                let icon = action.image?.size ?? .zero
                let text = NSAttributedString.initialize(string: fields["title"]?.text ?? "", color: color, font: .normal(.text))
                let layout = TextSystem.shapeAttributedText(text, maxWidth: max(1, width - 16), alignment: .center, lineLimit: gift ? nil : 2)
                let size = layout?.size ?? .zero
                let key = "collectible-action-" + id
                let spans = layout.map { layout in
                    current.insert(key)
                    return registry.registerWalletSpans(layout, id: key)
                }
                return .record(["titleSpans": spans ?? .list([]),
                                "iconWidth": .double(icon.width), "iconHeight": .double(icon.height),
                                "iconLeft": .double(Double(roundf(Float((width - icon.width) / 2)))),
                                "textWidth": .double(size.width), "textHeight": .double(size.height),
                                "textLeft": .double(Double(roundf(Float((width - size.width) / 2))))])
            }
            for key in registered.subtracting(current) { registry.unregister(key) }
            registered = current
            lastArguments = args
            lastMetrics = .list(metrics)
            return lastMetrics
        }
    }
}
