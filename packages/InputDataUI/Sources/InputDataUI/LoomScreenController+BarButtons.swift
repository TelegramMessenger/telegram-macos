import Foundation
import LoomAppKit; import Colors
import LoomCore
import LoomUI

extension LoomScreenController {
    private var barButtonsSlot: String? { meta["barButtons"]?.asString }
    private var rightButtonSlot: String? { meta["rightButton"]?.asString }

    func loadBarButtons() {
        barButtons = nil
        guard let slot = barButtonsSlot ?? rightButtonSlot else { return }
        let specs = buttonSpecs(loomView?.runtime.value(of: slot) ?? document.state.first { $0.name == slot }?.initial)
        if barButtonsSlot == nil {
            guard case let .image(name)? = specs.first?.kind, environment.context.theme.images?(name) != nil else { return }
        }
        barButtons = specs
    }

    private func buttonSpecs(_ value: Value?) -> [LoomBarButtonSpec] {
        guard barButtonsSlot == nil else { return LoomBarButtonSpec.parse(value) }
        guard case let .record(fields)? = value else { return [] }
        return [LoomBarButtonSpec(id: "rightButton", kind: .image(fields["image"]?.text ?? ""), label: fields["label"]?.text, hidden: fields["hidden"]?.isTruthy ?? false)]
    }

    func syncBarButtons(force: Bool = false) {
        guard barButtons != nil, let slot = barButtonsSlot ?? rightButtonSlot, let value = loomView?.runtime.value(of: slot) else { return }
        let specs = buttonSpecs(value)
        guard force || specs != barButtons else { return }
        barButtons = specs
        navigationBarContentDidChange()
    }

    var barButtonActions: [Value]? {
        barButtons?.enumerated().map { index, spec in
            let title: String, image: String
            switch spec.kind {
            case let .text(key): (title, image) = (localize(key), "")
            case let .image(name): (title, image) = ("", name)
            }
            let label = spec.label.map(localize) ?? title
            return .record(["id": .string("\(index)"), "title": .string(title), "image": .string(image), "label": .string(label),
                            "enabled": .bool(spec.enabled), "hidden": .bool(spec.hidden), "loading": .bool(false), "menu": .bool(spec.menu), "style": .string("plain")])
        }
    }

    func performBarButton(_ id: String) -> Bool {
        guard let barButtons else { return false }
        guard let index = Int(id), barButtons.indices.contains(index) else { return true }
        let spec = barButtons[index]
        guard spec.enabled, !spec.hidden else { return true }
        if barButtonMenu?(spec.id) == true { return true }
        let single = barButtonsSlot == nil
        handleAnchoredAtClickedPoint(single ? "rightButton" : "barButton", single ? [] : [.string(spec.id)])
        return true
    }

    func handleAnchoredAtClickedPoint(_ name: String, _ arguments: [Value]) {
        guard let event = Platform.current.input.nativeEvent, let content = event.window?.contentView else { handle(name, arguments); return }
        handleAnchored(name, arguments, to: content.hitTest(content.convert(event.locationInWindow, from: nil)))
    }
}
