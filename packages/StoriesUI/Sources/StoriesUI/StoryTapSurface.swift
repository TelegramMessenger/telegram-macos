import Cocoa
import Localization
import TGUIKit

final class StoryTapSurface: Control {
    override var accessibilityDefaultLabel: String? {
        return L.voiceOver.commonStory
    }
}
