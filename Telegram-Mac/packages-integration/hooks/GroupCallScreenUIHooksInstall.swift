import AppWiring
import GroupCallScreenUI

func installGroupCallScreenUIHooks() {
    var hooks = groupCallHooks()
    hooks.updateCurrentGroupCallValue = { [update = hooks.updateCurrentGroupCallValue] sharedContext, value in
        update(sharedContext, value)
        observeAIAssistantGroupCall(value)
    }
    GroupCallScreenUIHooks.install(hooks)
}
