import AppKit
import LoomCore
import LoomUI

class StoryHostedView<Content: NSView>: LoomNativeControl {
    let hostedView: Content
    let followsAncestorOpacity: Bool
    let followsAncestorMotion: Bool
    var view: NSView { hostedView }
    private let onUpdate: ((Element, LoomTheme) -> Void)?

    init(view: Content, followsAncestorOpacity: Bool = false, followsAncestorMotion: Bool = false, onUpdate: ((Element, LoomTheme) -> Void)? = nil) {
        hostedView = view
        self.followsAncestorOpacity = followsAncestorOpacity
        self.followsAncestorMotion = followsAncestorMotion
        self.onUpdate = onUpdate
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        onUpdate?(element, theme)
    }
}
