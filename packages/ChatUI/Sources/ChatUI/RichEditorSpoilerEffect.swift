import AppKit
import InputDataUI
import LoomCore
import LoomUI
import RichTextEditorViews

@available(macOS 12, *)
final class RichEditorSpoilerEffect: SpoilerEffect {
    private static let document = try? LoomScreenSource.bundled(id: "chat.rich-editor.spoiler", bundle: .module).bundledDocument()

    private let surface: LoomView
    private let dust: RichEditorSpoilerParticles

    init() {
        guard let document = Self.document else { preconditionFailure("Missing rich editor spoiler document") }
        let dust = RichEditorSpoilerParticles()
        self.dust = dust
        let surface = LoomView(document: document, layers: { element in
            element.style.image == "rich-editor-spoiler" ? dust : nil
        }, trust: .app, rendersInitially: false)
        self.surface = surface
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.passesThroughUnpainted = true
        SpoilerDust.freeze(dust.layer, true)

        dust.onPlayback = { [weak surface] playable in
            surface?.runtime.handle("windowKeyChanged", [.bool(playable)])
        }
        surface.onEmit = { name, args in
            if name == "freeze" { SpoilerDust.freeze(dust.layer, args.first?.isTruthy != false) }
        }
    }

    var nsView: NSView { surface }

    var isRevealed: Bool { surface.runtime.value(of: "revealed")?.isTruthy == true }

    func update(size: CGSize, color: NSColor, lineRects: [CGRect], wordRects: [CGRect]) {
        let area = wordRects.reduce(Float.zero) { $0 + Float($1.width * $1.height) }
        surface.performPresentationUpdate {
            surface.runtime.handle("measure", [.double(size.width), .double(size.height), .double(Double(area))])
            let rate = surface.runtime.value(of: "birthRate")?.asFiniteFloat ?? 0
            SpoilerDust.update(dust.particles, rect: CGRect(origin: .zero, size: size), color: color.cgColor, wordRects: wordRects, birthRate: rate)
            surface.updateNow()
        }
    }

    func dissolve(explodingAt _: CGPoint?, completion: @escaping () -> Void) {
        surface.runtime.handle("dissolve")
        surface.updateNow()
        let delay = surface.runtime.value(of: "completionDelay")?.asFiniteDouble ?? 0
        let startsFade = surface.runtime.value(of: "startsFade")?.isTruthy == true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak surface] in
            if startsFade {
                surface?.runtime.handle("finishDissolve")
                surface?.removeFromSuperview()
            }
            completion()
        }
    }
}

private final class RichEditorSpoilerParticles: LoomHostedLayer {
    let particles = SpoilerDust.make()

    var layer: CALayer { particles }
    var playsMedia: Bool { true }
    var onPlayback: ((Bool) -> Void)?
    func setPlayable(_ playable: Bool) { onPlayback?(playable) }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}
