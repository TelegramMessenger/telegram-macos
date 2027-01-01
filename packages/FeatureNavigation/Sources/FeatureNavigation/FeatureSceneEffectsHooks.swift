import Foundation
import InputDataUI
import LoomCore
import PlatformServices
import SceneEffects
import LoomUI
import TelegramContext
import TelegramUtils

public enum FeatureSceneEffectsHooks {
    public static func playConfetti(for window: PlatformWindow, stars: Bool = false) {
        PlayConfetti(for: window, playEffect: false, stars: stars)
    }

    public static func reactionSlot(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, onFinish: @escaping () -> Void = {}) -> LoomViewSlot? {
        guard let effect = CustomReactionEffect(frame: frame, context: context, fileId: fileId) else { return nil }
        effect.triggerOnFinish = { [weak effect] in effect?.view.removeFromSuperview(); onFinish() }
        return LoomViewSlot(effect.view, owner: effect)
    }

    public static func reactionOverlay(_ fileId: Int64, size: CGSize, over host: any LoomPageView, context: any AccountContextProtocol) -> LoomOverlayEffect? {
        SlotOverlay(over: host) { reactionSlot(frame: CGRect(origin: .zero, size: size), context: context, fileId: fileId, onFinish: $0) }
    }

    @discardableResult
    public static func flyStatus(_ fileId: Int64, from origin: CGRect?, in source: (any LoomPageView)? = nil, to element: String, of page: any LoomPageView,
                                 bursts: Bool, context: any AccountContextProtocol, landed: @escaping () -> Void) -> LoomWindowOverlay? {
        guard let document = try? LoomScreenSource.bundled(id: "status.flight", bundle: .module).bundledDocument(),
              let overlay = page.presentWindowOverlay(document, trust: .app) else { landed(); return nil }
        guard let target = overlay.rect(ofElement: element, in: page) else { overlay.close(); landed(); return nil }
        let frames = EmojiFrames.register(fileId: fileId, context: context)
        overlay.view.overlayEffects = { [weak host = overlay.view] _, size in host.flatMap { reactionOverlay(fileId, size: size, over: $0, context: context) } }
        overlay.view.onEmit = { [weak overlay] name, _ in
            if name == "landed" { landed() }
            if name == "finished" { frames?.cancel(); overlay?.close() }
        }
        let value: (CGRect) -> Value = { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) }
        _ = overlay.view.handle("start", [.string(String(fileId)), .string(frames?.key ?? ""), origin.map { value(overlay.view.rect($0, fromHost: source)) } ?? .null, value(target), .bool(bursts)])
        return overlay
    }

    @discardableResult
    public static func playReaction(_ fileId: Int64, size: CGSize, over target: CGRect, in window: PlatformWindow, context: any AccountContextProtocol) -> PlatformAuxiliaryWindow? {
        let frame = CGRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        guard let panel = Platform.current.application.makeAuxiliaryWindow(.effect, contentRect: window.convertToScreen(frame), title: "") else {
            if let content = window.contentHost,
               let view = reactionSlot(frame: content.rect(frame, fromHost: nil), context: context, fileId: fileId)?.view as? PlatformHost {
                content.attachSlot(view, below: nil)
            }
            return nil
        }
        guard let player = reactionSlot(frame: CGRect(origin: .zero, size: size), context: context, fileId: fileId, onFinish: { [weak panel] in
            panel?.owner = nil
            panel?.hide()
        }) else { return nil }
        panel.content = player.view as? PlatformHost
        panel.owner = window
        return panel
    }
}

final class SlotOverlay: LoomOverlayEffect {
    let layer: LoomPlatformLayer = SimpleLayer()
    private var slot: LoomViewSlot?
    private var finished: () -> Void = {}
    private weak var host: (any LoomPageView)?

    init?(over host: any LoomPageView, _ make: (@escaping () -> Void) -> LoomViewSlot?) {
        self.host = host
        slot = make { [weak self] in self?.finished() }
        if slot == nil { return nil }
    }

    deinit { slot?.view.removeFromSuperview() }

    func play(finished: @escaping () -> Void) {
        guard let host, let view = slot?.view else { return finished() }
        self.finished = finished
        view.frame = layer.frame
        host.addSubview(view)
    }
}
