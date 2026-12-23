import LoomCore
import PlatformServices

public extension PlatformTextEditor {
    var font: LoomFont? {
        get { LoomFont.attribute(typingAttributes[.font]) }
        set { (typingAttributes[.font], defaultAttributes[.font]) = (newValue, newValue) }
    }

    var textColor: PlatformColor? {
        get { PlatformColor.attribute(typingAttributes[.foregroundColor]) }
        set { (typingAttributes[.foregroundColor], defaultAttributes[.foregroundColor]) = (newValue?.ink, newValue?.ink) }
    }
}
