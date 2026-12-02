import Cocoa
import TGUIKit

final class EditVideoOriginalPreviewControl: Control {
    var accessibilityPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        if let accessibilityPress {
            accessibilityPress()
            return true
        }
        return super.accessibilityPerformPress()
    }
}
