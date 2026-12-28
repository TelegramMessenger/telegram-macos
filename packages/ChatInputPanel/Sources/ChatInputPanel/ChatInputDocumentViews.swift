import Foundation; import InputTextView
import InputDataUI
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

public final class ChatComposerSceneSources: LoomRoutedImages {
    private static let prefix = "composer|"
    var images: [LoomImageSource] = []
    var layers: [LoomHostedLayerFactory] = []
    var field: LoomNativeControl?
    let scene: LoomImageSource

    public init(scene: LoomImageSource) { self.scene = scene }

    public static func claims(_ element: any LoomMediaSlot) -> Bool { element.image.hasPrefix("effect:") }

    public func media(_ element: any LoomMediaSlot) -> LoomNativeControl? { element.image == "composer:field" ? field : nil }
    public func layer(_ element: any LoomMediaSlot) -> LoomHostedLayer? { layers.lazy.compactMap { element.hostedLayer(using: $0) }.first }

    override public func route(_ name: String) -> (source: LoomImageSource, name: String)? {
        let routed = name.hasPrefix(Self.prefix), local = routed ? String(name.dropFirst(Self.prefix.count)) : name
        if !routed, scene.handles(name) { return (scene, name) }
        return images.first { $0.handles(local) }.map { ($0, local) }
    }

    override public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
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
        #if os(macOS) && !LOOM_PORTABLE
        surface.bypassesLoomParentResponder = true
        #endif
        surface.layer?.masksToBounds = true
        surface.onWindowWillChange = { [weak self] _ in
            guard let self, self.surface.hostWindow?.hasFocus(in: self.surface) == true else { return }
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

    func updateEditor(frame: NSRect, textHeight: CGFloat, motion: Value) {
        let plan: LoomRecord = if case let .record(plan) = motion { plan } else { [:] }
        let name = plan["curve"]?.asString, kind: LoomCurve.Kind = name == "spring" ? .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5) : .timing(["linear", "easeInOut"].first { $0 == name } ?? "easeOut")
        editor.updateLayout(frame: frame, textHeight: textHeight, curve: plan["duration"]?.asDouble.map { LoomCurve(kind: kind, duration: $0, delay: 0) })
        set("editorSize", [loomD(frame.width), loomD(frame.height)])
    }

    func fade(_ plan: LoomRecord) {
        var fade = plan
        for key in ["o", "from", "d"] { fade[key] = plan[key]?.asDouble.map(Value.double) ?? .null }
        set("fade", .record(fade))
    }

    private func set(_ name: String, _ value: Value) {
        guard surface.value(of: name) != value else { return }
        surface.set(name, value)
        surface.updateNow()
    }

    func shake() {}
}
