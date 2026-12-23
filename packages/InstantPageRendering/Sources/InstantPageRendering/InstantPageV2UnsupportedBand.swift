import LoomCore; import Foundation
import LoomUI

public protocol InstantPageV2UnsupportedBandLayout: AnyObject {
    var size: CGSize { get }
    var titleLayout: LoomCoreTextBackend.LabelLayout? { get }
    var subtitleLayout: LoomCoreTextBackend.LabelLayout? { get }
    var actionLayout: LoomCoreTextBackend.LabelLayout? { get }
    var labelGap: CGFloat { get }
    var lineGap: CGFloat { get }
    var isFlat: Bool { get }
    var flatIcon: LoomPixelImage? { get }
    var pillColor: String { get }
    var iconColor: String { get }
    var actionColor: String { get }
    var titleColor: String { get }
    var subtitleColor: String { get }
    func measure(width: CGFloat)
    func rowRect(in rect: CGRect) -> CGRect
    func iconRect(in rect: CGRect) -> CGRect
    func pillRect(in rect: CGRect) -> CGRect
    func cleanTearRect(in rect: CGRect) -> CGRect
}

public protocol InstantPageV2UnsupportedBandStyle {
    func makeBandLayout(title: String, subtitle: String, action: String) -> any InstantPageV2UnsupportedBandLayout
}
