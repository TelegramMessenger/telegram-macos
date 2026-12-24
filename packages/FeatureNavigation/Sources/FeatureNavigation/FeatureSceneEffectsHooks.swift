import Foundation
import LoomCore
import PlatformServices
import LoomUI
import TelegramContext

public enum FeatureSceneEffectsHooks {
    public static var playConfettiProvider: (PlatformWindow, Bool, Bool) -> Void = { _, _, _ in }

    public static func playConfetti(for window: PlatformWindow, playEffect: Bool = false, stars: Bool = false) {
        playConfettiProvider(window, playEffect, stars)
    }

    public static func reactionSlot(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, onFinish: @escaping () -> Void = {}) -> LoomViewSlot? {
        LoomNativeSlots.slot("scene.reaction.effect", (frame, context, fileId, onFinish))
    }

    @discardableResult
    public static func playReaction(_ fileId: Int64, size: CGSize, over target: CGRect, in window: PlatformWindow, context: any AccountContextProtocol) -> PlatformAuxiliaryWindow? {
        let frame = CGRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        guard let panel = Platform.current.application.makeAuxiliaryWindow(.effect, contentRect: window.convertToScreen(frame), title: ""),
              let player = reactionSlot(frame: CGRect(origin: .zero, size: size), context: context, fileId: fileId, onFinish: { [weak panel] in
                  panel?.owner = nil
                  panel?.hide()
              }) else { return nil }
        panel.content = player.view as? PlatformHost
        panel.owner = window
        return panel
    }
}
