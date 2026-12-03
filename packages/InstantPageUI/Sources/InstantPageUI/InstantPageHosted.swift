import Cocoa
import LoomCore
import LoomUI

struct InstantPageHostedEmbed {
    let embedIndex: Int
    let url: String?
    let html: String?
    let enableScrolling: Bool
    let size: CGSize
}

final class InstantPageEmbedContainerView: NSView {
    override var isFlipped: Bool { true }
}

final class InstantPageHostedControl: LoomNativeControl {
    let view: NSView
    let wrapper: InstantPageEmbedContainerView
    weak var session: InstantPageSession?
    let changed: (Value) -> Void
    var hostedView: NSView?
    var webEmbed: InstantPageWebEmbed?
    private var currentKey: String = ""

    init(session: InstantPageSession, changed: @escaping (Value) -> Void) {
        self.session = session
        self.changed = changed
        self.wrapper = InstantPageEmbedContainerView(frame: .zero)
        self.view = wrapper
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let session, let key = InstantPageSession.itemKey(from: element.style.image),
              let embed = session.hostedEmbed(for: key) else { return }
        if key != currentKey {
            currentKey = key
            hostedView?.removeFromSuperview()
            hostedView = nil
            webEmbed = nil
            buildWebEmbed(embedIndex: embed.embedIndex, url: embed.url, html: embed.html, enableScrolling: embed.enableScrolling, size: embed.size)
        }
        let targetFrame = NSRect(origin: .zero, size: element.frame.size)
        if let hostedView, hostedView.frame != targetFrame {
            hostedView.frame = targetFrame
            hostedView.needsLayout = true
            hostedView.needsDisplay = true
        }
    }
}
