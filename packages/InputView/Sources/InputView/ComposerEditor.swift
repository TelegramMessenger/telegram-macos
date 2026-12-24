import LoomCore
import PlatformServices

public extension PlatformTextEditor {
    var font: LoomFont? {
        get { LoomFont.stored(typingAttributes[.font]) }
        set { (typingAttributes[.font], defaultAttributes[.font]) = (newValue?.stored, newValue?.stored) }
    }

    var textColor: PlatformColor? {
        get { PlatformColor.attribute(typingAttributes[.foregroundColor]) }
        set { (typingAttributes[.foregroundColor], defaultAttributes[.foregroundColor]) = (newValue?.ink, newValue?.ink) }
    }
}
