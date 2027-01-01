import Foundation
import Colors
import InputDataUI
import PlatformServices
import LoomApp
import LoomUI
import RichTextEditorViews

@available(macOS 12, *)
final class RichEditorSpoilerEffect: SpoilerEffect {
    private static let document = try? LoomScreenSource.bundled(id: "chat.rich-editor.spoiler", bundle: .module).bundledDocument()

    private let page: LoomApplicationPage
    var surface: any LoomPageView { page.platformView }
    private let dust: RichEditorSpoilerParticles

    init() {
        guard let document = Self.document else { preconditionFailure("Missing rich editor spoiler document") }
        let dust = RichEditorSpoilerParticles()
        self.dust = dust
        let page = LoomApplicationPage(id: "chat.rich-editor.spoiler", document: document,
                                       context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: .zero,
                                       layers: { $0.style.image == "rich-editor-spoiler" ? dust : nil }, trust: .app)
        self.page = page
        let surface = page.platformView!
        (surface.backgroundToken, surface.acceptsFocus, surface.passesThroughUnpainted) = ("clear", false, true)
        SpoilerDust.freeze(dust.layer, true)
        dust.onPlayback = { [weak surface] playable in surface?.dispatch("windowKeyChanged", [.bool(playable)]) }
        page.onEvent = { name, args in if name == "freeze" { SpoilerDust.freeze(dust.layer, args.first?.isTruthy != false) } }
    }

    var isRevealed: Bool { surface.value(of: "revealed")?.isTruthy == true }

    func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect]) {
        let area = wordRects.reduce(Float.zero) { $0 + Float($1.width * $1.height) }
        surface.performPresentationUpdate {
            surface.dispatch("measure", [.double(size.width), .double(size.height), .double(Double(area))])
            let rate = surface.value(of: "birthRate")?.asFiniteFloat ?? 0
            SpoilerDust.update(dust.particles, rect: CGRect(origin: .zero, size: size), color: color, wordRects: wordRects, birthRate: rate)
            surface.updateNow()
        }
    }

    func dissolve() {
        surface.dispatch("dissolve")
        surface.updateNow()
        let delay = surface.value(of: "completionDelay")?.asFiniteDouble ?? 0
        guard surface.value(of: "startsFade")?.isTruthy == true else { return }
        let kept = page
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            kept.platformView.dispatch("finishDissolve")
            kept.platformView.removeFromSuperview()
        }
    }
}

private final class RichEditorSpoilerParticles: LoomHostedArtwork {
    let particles = SpoilerDust.make()
    var onPlayback: ((Bool) -> Void)?
    init() { super.init(particles) }
    override func playbackChanged() { onPlayback?(isPlayable) }
}
