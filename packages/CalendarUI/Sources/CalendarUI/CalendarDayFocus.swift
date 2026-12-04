import Cocoa
import InputDataUI
import LoomCore
import LoomUI

func installCalendarDayFocus(_ controller: LoomScreenController) {
    var generation = 0
    var pendingNumber: Int?
    var pendingOrigin: Element?
    let previousEvent = controller.onEvent
    controller.onEvent = { [weak controller] name, args in
        guard ["readKeyboardFocus", "activateKeyboardFocus", "focusDay"].contains(name) else {
            previousEvent?(name, args)
            return
        }
        guard let view = controller?.loomView else { return }
        if name == "readKeyboardFocus" {
            let focused = view.focused
            let number: Int?
            if let pendingNumber, focused === pendingOrigin {
                number = pendingNumber
            } else if focused?.style.disabled == false, let id = focused?.style.id, id.hasPrefix("day.") {
                number = Int(id.dropFirst(4))
            } else {
                number = nil
            }
            let value: Value = number.map { ["number": .int($0)] } ?? (focused == nil ? .null : ["control": .bool(true), "id": .string(focused?.style.id ?? "")])
            view.runtime.set("keyboardFocus", value)
            return
        }
        if name == "activateKeyboardFocus" {
            guard let focused = view.focused, ["previous", "next", "year", "month", "close", "done"].contains(focused.style.id), !focused.style.disabled, let action = focused.style.onTap else { return }
            view.runtime.perform(action: action, on: focused, directInput: true)
            return
        }
        guard name == "focusDay", let text = args.first?.asString, let number = Int(text) else { return }
        generation &+= 1
        let current = generation
        pendingNumber = number
        pendingOrigin = view.focused
        DispatchQueue.main.async { [weak controller] in
            guard current == generation else { return }
            defer { pendingNumber = nil; pendingOrigin = nil }
            guard let view = controller?.loomView, view.window != nil, view.focused === pendingOrigin else { return }
            view.updateNow()
            var target: Element?
            view.runtime.root.forEachDescendant { element in
                if element.style.id == "day." + text { target = element }
            }
            guard let target, !target.style.disabled else { return }
            view.focus(target)
            _ = view.accessibilityChildren()
            if let focused = view.accessibilityFocusedUIElement {
                NSAccessibility.post(element: focused, notification: .focusedUIElementChanged)
            }
        }
    }
}
