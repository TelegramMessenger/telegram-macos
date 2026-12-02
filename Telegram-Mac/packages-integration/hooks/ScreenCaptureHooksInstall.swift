import Cocoa
import TGUIKit
import CallsUI
import TelegramCallsCore

func installScreenCaptureUIHooks() {
    ScreenCaptureUIHooks.install(ScreenCaptureUIHooks(groupCallWindowBackground: {
        return GroupCallTheme.windowBackground
    }, groupCallAccent: {
        return GroupCallTheme.accent
    }, groupCallSecondary: {
        return GroupCallTheme.secondary
    }))
}

extension inAppLink: ScreenCaptureInAppLink {}
