import AppWiring
import GroupCallScreenUI
import SceneEffects
import LoomUI

func installGroupCallScreenUIHooks() {
    var hooks = groupCallHooks()
    hooks.updateCurrentGroupCallValue = { [update = hooks.updateCurrentGroupCallValue] sharedContext, value in
        update(sharedContext, value)
        observeAIAssistantGroupCall(value)
    }
    hooks.makeCustomReactionEffect = { context, fileId, size in
        CustomReactionEffect(frame: NSRect(origin: .zero, size: size), context: context, fileId: fileId).map(CustomReactionOverlay.init)
    }
    GroupCallScreenUIHooks.install(hooks)
}

final class CustomReactionOverlay: LoomOverlayEffect {
    let layer = CALayer()
    private let effect: CustomReactionEffect

    init(_ effect: CustomReactionEffect) { self.effect = effect }

    deinit { effect.view.removeFromSuperview() }

    func play(finished: @escaping () -> Void) {
        guard let host = layer.superlayer?.superlayer?.delegate as AnyObject? as? LoomView else {
            finished()
            return
        }
        effect.triggerOnFinish = finished
        effect.view.frame = layer.frame
        host.addSubview(effect.view)
    }
}
