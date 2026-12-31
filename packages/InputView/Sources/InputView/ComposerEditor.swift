import PlatformServices

public extension PlatformTextEditor {
    var textColor: PlatformColor? {
        get { PlatformColor.attribute(typingAttributes[.foregroundColor]) }
        set { (typingAttributes[.foregroundColor], defaultAttributes[.foregroundColor]) = (newValue?.ink, newValue?.ink) }
    }
}
