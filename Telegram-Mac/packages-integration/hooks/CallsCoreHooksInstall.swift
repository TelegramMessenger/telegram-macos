import AppWiring
import CallsUI
import CallVideoLayer
import Metal
import TelegramCallsCore
import TelegramContext

extension SharedAccountContext: PhoneCallScreenHost {}

func installCallUIHooks() {
    installCalls()
    CallsCoreHooks.shared.presentScreenCapturePicker = { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: { select($0.deviceIdKey(), $1) }, devices: devices, microIsOff: microIsOff, context: context)?.window
    }
    CallsCoreHooks.shared.makeVideoSource = {
        MTLCreateSystemDefaultDevice() == nil ? CallVideoPictures(frames: $0) as AnyObject : MetalVideoMakeSource(videoStreamSignal: $0)
    }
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
