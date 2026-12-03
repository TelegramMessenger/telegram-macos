import Cocoa
import TGUIKit
import LoomCore
import LoomUI

final class LoomBarButtons {
    weak var bar: StackedBarView?
    var buttons: [ImageButton] = []
    var applied: [LoomBarButtonSpec] = []

    init(bar: StackedBarView) {
        self.bar = bar
    }
}

extension LoomScreenController {
    var barButtonsSlot: String? { meta["barButtons"]?.asString }

    func makeBarButtons() -> BarView? {
        guard let slot = barButtonsSlot else { return nil }
        let bar = StackedBarView(controller: self)
        barButtons = LoomBarButtons(bar: bar)
        let value = loomView?.runtime.value(of: slot) ?? document.state.first { $0.name == slot }?.initial
        applyBarButtons(LoomBarButtonSpec.parse(value), force: true, building: true)
        return bar
    }

    func syncBarButtons(force: Bool = false) {
        guard let slot = barButtonsSlot, barButtons != nil, let value = loomView?.runtime.value(of: slot) else { return }
        applyBarButtons(LoomBarButtonSpec.parse(value), force: force)
    }

    private func applyBarButtons(_ specs: [LoomBarButtonSpec], force: Bool, building: Bool = false) {
        guard let state = barButtons, let bar = state.bar else { return }
        if !force, specs == state.applied { return }
        var previous = state.applied
        if !LoomBarButtonSpec.sameButtons(specs, previous) || state.buttons.count != specs.count {
            for button in state.buttons { bar.removeButton(button) }
            state.buttons = specs.map { spec in
                let button: ImageButton
                switch spec.kind {
                case let .text(key):
                    let caption = LoomAttributedText(frame: NSMakeRect(0, 0, 16, 14), alignment: .center, usesNativeFontSmoothing: true)
                    let titleButton = TextButton(titleView: caption, updateTitle: { text in
                        caption.update(text, width: .greatestFiniteMagnitude, lineLimit: 1)
                    })
                    button = bar.addButton(text: localize(key), titleButton: titleButton)
                    if meta["barButtonsTextStyle"]?.asString == "navigation" {
                        titleButton.set(font: navigationButtonStyle.font, for: .Normal)
                    }
                case let .image(name):
                    button = bar.addButton(image: environment.context.theme.images?(name))
                }
                let id = spec.id
                button.set(handler: { [weak self, weak button] _ in
                    self?.handleAnchored("barButton", [.string(id)], to: button)
                }, for: spec.menu ? .Down : .Click)
                return button
            }
            previous = []
        }
        for (index, spec) in specs.enumerated() {
            let button = state.buttons[index]
            let old = index < previous.count ? previous[index] : nil
            if force || old?.kind != spec.kind {
                switch spec.kind {
                case let .text(key):
                    (button as? TextButton)?.set(text: localize(key), for: .Normal)
                case let .image(name):
                    if let image = environment.context.theme.images?(name) { button.set(image: image, for: .Normal) }
                }
            }
            if force || old?.label != spec.label || old?.kind != spec.kind {
                button.setAccessibilityLabel(accessibilityLabel(spec))
            }
            if button.isEnabled != spec.enabled { button.isEnabled = spec.enabled }
            bar.set(hidden: spec.hidden, for: button)
        }
        state.applied = specs
        guard !building else { return }
        bar.superview?.needsLayout = true
        requestUpdateRightBar()
    }

    private func accessibilityLabel(_ spec: LoomBarButtonSpec) -> String? {
        if let key = spec.label { return localize(key) }
        if case let .text(key) = spec.kind { return localize(key) }
        return nil
    }

    public var barButtonViews: [String: NSView] {
        guard let state = barButtons else { return [:] }
        var views: [String: NSView] = [:]
        for (spec, button) in zip(state.applied, state.buttons) { views[spec.id] = button }
        return views
    }
}
