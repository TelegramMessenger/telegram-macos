import Cocoa
import TGUIKit
import SwiftSignalKit
import CallCaptions
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import InputDataUI

public func GroupCallSettingsController(sharedContext: any SharedAccountContextProtocol, context: any AccountContextProtocol, callState: Signal<GroupCallUIState, NoError>, call: PresentationGroupCall, captions: CallCaptionsSession? = nil) -> ModalViewController? {
    let presentation = TelegramThemeHooks.shared.darkAppearance()
    guard let base = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let screen = GroupCallSettingsLoomLibrary.make(sharedContext: sharedContext, context: context, callState: callState, call: call, captions: captions)
    let modal = LoomScreens.make(.bundled(id: "calls.groupsettings", bundle: .module), environment: GroupCallSettingsLoomLibrary.environment(base), account: context, libraries: screen.libraries, images: screen.avatars, presentation: presentation) as? LoomModalController
    modal?.measureContentHeight = { availableHeight, scrollContentHeight in
        min(scrollContentHeight, min(580, max(1, availableHeight - 120)))
    }
    modal?.onAppear = { modal in
        guard let view = modal.screen.loomView, view.window != nil, view.focusedFieldId == nil else { return }
        modal.screen.handle("presented")
    }
    return modal
}
