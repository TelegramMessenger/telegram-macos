import LoomCore
import LoomUI
import PlatformServices

public extension LoomUIContext {
    mutating func hostTextFields() {
        nativeControls = [.textField]
        makeNativeControl = { element, changed in
            guard element.kind == .textField else { return nil }
            if LoomRichInputControl.isRich(element) { return LoomRichInputControl(element, changed: changed) }
            return Platform.inputFields == nil ? nil : LoomInputControl(element, changed: changed)
        }
        measureNativeControl = { element, width in
            guard element.kind == .textField else { return nil }
            if LoomRichInputControl.isRich(element) { return LoomRichInputControl.measure(element, maxWidth: width) }
            return Platform.inputFields == nil ? nil : LoomInputControl.measure(element, maxWidth: width)
        }
    }
}
