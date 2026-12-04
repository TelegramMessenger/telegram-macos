import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import LoomCore
import LoomUI

final class ChatInputDocumentImages: LoomImageSource {
    var sources: () -> [LoomImageSource] = { [] }

    private func source(for name: String) -> LoomImageSource? {
        sources().first { $0.handles(name) }
    }

    func handles(_ name: String) -> Bool {
        source(for: name) != nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name)?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name)?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        source(for: name)?.appliesTransforms(name) ?? false
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        for source in sources() {
            if let media = source.inlineMedia(id, size: size, tint: tint) {
                return media
            }
        }
        return nil
    }

    static func unique(_ sources: [LoomImageSource?]) -> [LoomImageSource] {
        ChatInputDocumentUnique.objects(sources)
    }
}

final class ChatInputDocumentMedia {
    var sources: () -> [LoomNativeControlFactory] = { [] }

    func control(_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        for media in sources() {
            if let control = media(element, changed) {
                return control
            }
        }
        return nil
    }
}

final class ChatInputDocumentFieldHost: View {
    weak var textView: UITextView?
    private var restoresFocus = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, let responder = window.firstResponder as? NSView, responder.isDescendant(of: self) {
            restoresFocus = true
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard restoresFocus, let window, let textView else { return }
        restoresFocus = false
        window.makeFirstResponder(textView.inputView)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

final class ChatInputDocumentTextControl: LoomNativeTextInput {
    let host: ChatInputDocumentFieldHost
    var onSubmit: ((String) -> Void)?

    init(host: ChatInputDocumentFieldHost) {
        self.host = host
    }

    var view: NSView {
        host
    }

    var responder: NSResponder? {
        host.textView?.inputView
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func frame(for rect: CGRect) -> CGRect {
        host.frame.isEmpty ? rect : host.frame
    }

    func shake() {
    }
}

final class ChatInputDocumentMenuAnchor: NSView {
    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}

final class ChatInputDocumentAnchors {
    private var anchors: [String: ChatInputDocumentMenuAnchor] = [:]

    func anchor(_ key: String, in view: NSView, frame: NSRect) -> NSView {
        let anchor = anchors[key] ?? ChatInputDocumentMenuAnchor()
        anchors[key] = anchor
        if anchor.superview !== view {
            view.addSubview(anchor)
        }
        anchor.frame = frame
        return anchor
    }

    func sync(role: (String) -> NSRect?, row: (String) -> NSRect?) {
        for (key, anchor) in anchors {
            if key.hasPrefix("role.") {
                if let frame = role(String(key.dropFirst("role.".count))) {
                    anchor.frame = frame
                }
                continue
            }
            if let frame = row(key) {
                anchor.frame = frame
            } else {
                anchor.removeFromSuperview()
                anchors[key] = nil
            }
        }
    }
}
