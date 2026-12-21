import Cocoa
import LoomAppKit
import InputTextView
import LoomCore
import LoomUI

final class ChatInputDocumentImages: LoomImageSource {
    var sources: [LoomImageSource] = []

    private func source(for name: String) -> LoomImageSource? { sources.first { $0.handles(name) } }

    func handles(_ name: String) -> Bool { source(for: name) != nil }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name)?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(for: name)?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool { source(for: name)?.appliesTransforms(name) ?? false }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        for source in sources { if let media = source.inlineMedia(id, size: size, tint: tint) { return media } }
        return nil
    }
}

private final class ChatInputDocumentScrollControl: ChatInputHostedView, LoomHostFramedControl {
    override var followsAncestorOpacity: Bool { true }
}

final class ChatInputDocumentTextControl: LoomNativeTextInput {
    let editor: InputEditingSession
    let surface: LoomView
    var onSubmit: ((String) -> Void)?
    private var restoresFocus = false

    init?(editor: InputEditingSession) {
        let scrollControl = ChatInputDocumentScrollControl(editor.scrollView)
        guard let surface = editor.makeLoomSurface(nativeControl: scrollControl) else { return nil }
        self.editor = editor
        self.surface = surface
        surface.passesThroughUnpainted = true
        surface.keepsLayoutOnResize = true
        surface.layer?.masksToBounds = true
        surface.onWindowWillChange = { [weak self] _ in
            guard let self, let window = self.surface.window, let responder = window.firstResponder as? NSView,
                  responder.isDescendant(of: self.surface) else { return }
            self.restoresFocus = true
        }
        surface.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window?) = change, self.restoresFocus else { return }
            self.restoresFocus = false
            window.makeFirstResponder(self.editor.responder)
        }
    }

    var view: NSView { surface }
    var responder: NSResponder? { editor.responder }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func frame(for rect: CGRect) -> CGRect { surface.frame.isEmpty ? rect : surface.frame }

    func updateEditor(frame: NSRect, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        editor.updateLayout(frame: frame, textHeight: textHeight, transition: transition)
        set("editorSize", [loomD(frame.width), loomD(frame.height)])
    }

    func fade(_ plan: LoomRecord) {
        var fade = plan
        for key in ["o", "from", "d"] { fade[key] = plan[key]?.asDouble.map(Value.double) ?? .null }
        set("fade", .record(fade))
    }

    private func set(_ name: String, _ value: Value) {
        guard surface.runtime.value(of: name) != value else { return }
        surface.runtime.set(name, value)
        surface.updateNow()
    }

    func shake() {}
}
