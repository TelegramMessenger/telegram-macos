import LoomApp
import InstantPageRendering
import PlatformServices

private extension PlatformColor {
    var articleColorString: String { String(format: "#%06x", rgb) + "@\(alphaComponent)" }
}

extension ChatUnsupportedPapercutLayout: InstantPageV2UnsupportedBandLayout {
    public var isFlat: Bool { style.isFlat }
    public var flatIcon: LoomPixelImage? { style.flatIcon }
    public var pillColor: String { style.pillColor.articleColorString }
    public var iconColor: String { style.iconColor.articleColorString }
    public var actionColor: String { style.actionColor.articleColorString }
    public var titleColor: String { style.titleColor.articleColorString }
    public var subtitleColor: String { style.subtitleColor.articleColorString }
}

extension ChatUnsupportedPapercutStyle: InstantPageV2UnsupportedBandStyle {
    public func makeBandLayout(title: String, subtitle: String, action: String) -> any InstantPageV2UnsupportedBandLayout {
        return ChatUnsupportedPapercutLayout(title: title, subtitle: subtitle, action: action, style: self)
    }
}
