import Foundation
import LoomCore; import LoomUI

public protocol DesktopWindow: LoomHostWindow {
    var isMainWindow: Bool { get }
    var isVisible: Bool { get }
    var isPutAway: Bool { get }
    var ignoresMouseEvents: Bool { get set }
    var isEditingText: Bool { get }
    var hasTypedText: Bool { get }
    var onToggleFullScreen: ((Bool) -> Void)? { get set }
    func toggleFullScreen(_ sender: Any?)
    func deliver(_ event: LoomInputEvent)
    func orderOut(_ sender: Any?)
    func setAccessibilityTitle(_ title: String?)
    func setFrameOrigin(_ origin: CGPoint)
    func setFrame(_ frame: CGRect, display: Bool, animate: Bool)
    func slide(by offset: CGSize)
    func attach(_ child: DesktopWindow)
    func detach(_ child: DesktopWindow)
    func makeOverlay(_ content: LoomHost?, size: CGSize) -> DesktopWindow
    func makeBrowser(_ frame: CGRect) -> BrowserWindow
}

public protocol BrowserWindow: DesktopWindow {
    var staysHidden: Bool { get set }
    func host(_ content: LoomHost, resized: @escaping (CGSize) -> Void)
}
