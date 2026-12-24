import Foundation; import InputTextView
import LoomCore
import LoomUI

public struct ChatComposerScene {
    public let view: LoomView
    public let sources: ChatComposerSceneSources
    public let viewport: () -> NSRect

    public init(view: LoomView, sources: ChatComposerSceneSources, viewport: @escaping () -> NSRect) {
        self.view = view
        self.sources = sources
        self.viewport = viewport
    }
}

public final class ChatComposerSceneSources: LoomImageSource {
    private static let prefix = "composer|"
    var images: [LoomImageSource] = []
    var layers: [LoomHostedLayerFactory] = []
    var field: LoomNativeControl?
    let scene: LoomImageSource

    public init(scene: LoomImageSource) { self.scene = scene }

    public static func claims(_ element: Element) -> Bool { element.style.image.hasPrefix("effect:") }

    public func media(_ element: Element) -> LoomNativeControl? { element.style.image == "composer:field" ? field : nil }
    public func layer(_ element: Element) -> LoomHostedLayer? { layers.lazy.compactMap { $0(element) }.first }

    private func source(_ name: String) -> (source: LoomImageSource, name: String)? {
        let routed = name.hasPrefix(Self.prefix), local = routed ? String(name.dropFirst(Self.prefix.count)) : name
        if !routed, scene.handles(name) { return (scene, name) }
        return images.first { $0.handles(local) }.map { ($0, local) }
    }

    public func handles(_ name: String) -> Bool { source(name) != nil }

    public func appliesTransforms(_ name: String) -> Bool { source(name).map { $0.source.appliesTransforms($0.name) } == true }

    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? { source(name).flatMap { $0.source.imageSize($0.name, scale: scale) } }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, update: update) }
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, options: options, update: update) }
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        ([scene] + images).lazy.compactMap { $0.inlineMedia(id, size: size, tint: tint) }.first
    }
}

private final class ChatInputDocumentScrollControl: LoomHostedControl, LoomHostFramedControl {}

final class ChatInputDocumentTextControl: LoomHostedControl, LoomFocusProvider {
    let editor: InputEditingSession
    let surface: LoomView
    var onSubmit: ((String) -> Void)?
    private var restoresFocus = false

    init?(editor: InputEditingSession) {
        let scrollControl = ChatInputDocumentScrollControl(editor.scrollView, opacity: true)
        guard let surface = editor.makeLoomSurface(nativeControl: scrollControl) else { return nil }
        self.editor = editor
        self.surface = surface
        super.init(surface)
        surface.passesThroughUnpainted = true
        surface.keepsLayoutOnResize = true
        surface.bypassesLoomParentResponder = true
        surface.layer?.masksToBounds = true
        surface.onWindowWillChange = { [weak self] _ in
            guard let self, self.surface.window?.hasFocus(in: self.surface) == true else { return }
            self.restoresFocus = true
        }
        surface.onWindowChange = { [weak self] change in
            guard let self, case let .attachment(window?) = change, self.restoresFocus else { return }
            self.restoresFocus = false
            window.makeFirstResponder(self.editor.responder)
        }
    }

    var focusTarget: LoomFocusTarget? { editor.responder }

    override func frame(for rect: CGRect) -> CGRect { surface.frame.isEmpty ? rect : surface.frame }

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
