import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramCallsCore
import TelegramMediaUtils
import TgVoipWebrtc
import TelegramContext
import AlertsUI
import CallsUI

func installCallsCoreUIHooks() {
    installCallsCoreHooks(.init(presentScreenCapturePicker: { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: select, devices: devices, microIsOff: microIsOff, context: context)
    }, showCall: { session in
        appDelegate?.sharedApplicationContextValue?.sharedContext.showCall(with: session)
        observeAIAssistantCall(session)
    }, removeCall: { session in
        appDelegate?.sharedApplicationContextValue?.sharedContext.removeCall(session)
    }, accountContext: { recordId in
        return appDelegate?.accountContext(for: recordId)
    }, activeWindow: {
        return appDelegate?.activeContext(for: nil)?.window
    }, devicesContext: { sharedContext in
        guard let sharedContext = sharedContext as? SharedAccountContext else {
            preconditionFailure("devicesContext requires a concrete SharedAccountContext")
        }
        return sharedContext.devicesContext
    }, alert: { window, info in
        alert(for: window, info: info)
    }, verifyAlert: { window, information, ok, cancel, option, handler in
        verifyAlert_button(for: window, information: information, ok: ok, cancel: cancel, option: option, successHandler: { result in
            if case .thrid = result {
                handler(true)
            } else {
                handler(false)
            }
        })
    }))
}

extension AccountContextProtocol {
    var concrete: AccountContext {
        guard let value = self as? AccountContext else {
            preconditionFailure("call packages are always driven by a concrete AccountContext")
        }
        return value
    }
}

extension SharedAccountContextProtocol {
    var concrete: SharedAccountContext {
        guard let value = self as? SharedAccountContext else {
            preconditionFailure("call packages are always driven by a concrete SharedAccountContext")
        }
        return value
    }
}
