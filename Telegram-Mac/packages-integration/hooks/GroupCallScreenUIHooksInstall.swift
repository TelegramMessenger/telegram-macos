import AppWiring
import ChatListUI
import GroupCallScreenUI
import SceneEffects
import LoomUI

extension GroupCallContext {
    var navigationLoomBinding: CallNavigationLoomContent.Binding {
        CallNavigationLoomContent.Binding(
            facts: call.barFacts,
            audioLevel: call.barLevel(isVisible: window.window.unoccluded),
            canBeRemoved: call.canBeRemoved,
            isFlat: call.sharedContext.isLite(.blur),
            open: { [weak self] in self?.present() },
            mute: { [weak self] in self?.call.toggleIsMuted() },
            leave: { [weak self] in self?.leave() }
        )
    }
}

func installGroupCallScreenUIHooks() {
    var hooks = GroupCallScreenUIHooks(forceUpdateStatusBarIconByDockTile: { sharedContext in
        forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext.concrete)
    }, getCrossAccountGroupCall: { sharedContext in
        return sharedContext.concrete.getCrossAccountGroupCall()
    }, updateCurrentGroupCallValue: { sharedContext, value in
        sharedContext.concrete.updateCurrentGroupCallValue(value)
        observeAIAssistantGroupCall(value)
    }, showGroupCall: { sharedContext, context in
        sharedContext.concrete.showGroupCall(with: context)
    }, groupCallContext: { sharedContext in
        return sharedContext.concrete.groupCallContext
    })
    configureGroupCallScreenUIHooks(&hooks, waiting: { ambientInlineWait($0, bound: true) })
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
