import Metal
import LoomAppKit
import SwiftSignalKit
import TelegramCallsCore
import TelegramMedia
import TelegramVoip
import TgVoipWebrtc
import TelegramContext
import CallsUI
import CallVideoLayer
import LoomCore
import LoomUI

func installCallsCoreUIHooks() {
    installCallsCoreHooks(.init(presentScreenCapturePicker: { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: select, devices: devices, microIsOff: microIsOff, context: context)?.window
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
    }, notice: { window, event, arguments, onResult in
        showCallNotice(event, arguments, for: window as! Window, onResult: onResult)
    }, isMetalSupported: {
        MTLCreateSystemDefaultDevice() != nil
    }, isCallVideoOptimized: {
        CallVideoTuning.isOptimized
    }, makeMetalVideoSource: { stream in
        MetalVideoMakeSource(videoStreamSignal: stream)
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
