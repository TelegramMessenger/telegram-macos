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

private final class OngoingCallThreadLocalContextQueueImpl: NSObject, OngoingCallThreadLocalContextQueueWebrtc {
    private let queue: Queue
    init(queue: Queue) { self.queue = queue; super.init() }
    func dispatch(_ f: @escaping () -> Void) { self.queue.async(f) }
    func isCurrent() -> Bool { self.queue.isCurrent() }
    func scheduleBlock(_ f: @escaping () -> Void, after timeout: Double) -> GroupCallDisposable {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: f, queue: self.queue)
        timer.start()
        return GroupCallDisposable(block: timer.invalidate)
    }
}

func installCallsCoreUIHooks() {
    installCallsCoreHooks(.init(presentScreenCapturePicker: { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: select, devices: devices, microIsOff: microIsOff, context: context)?.window
    }, showCall: { session in
        appDelegate?.sharedApplicationContextValue?.sharedContext.showCall(with: session)
        observeAIAssistantCall(session)
    }, removeCall: {
        appDelegate?.sharedApplicationContextValue?.sharedContext.removeCall($0)
    }, accountContext: { appDelegate?.accountContext(for: $0) },
    activeWindow: { appDelegate?.activeContext(for: nil)?.window },
    devicesContext: { $0.concrete.devicesContext },
    notice: { showCallNotice($1, $2, for: $0 as! Window, onResult: $3) },
    isMetalSupported: { MTLCreateSystemDefaultDevice() != nil },
    isCallVideoOptimized: { CallVideoTuning.isOptimized },
    makeMetalVideoSource: { MetalVideoMakeSource(videoStreamSignal: $0) },
    makeCallQueue: { OngoingCallThreadLocalContextQueueImpl(queue: $0) }))
}

extension AccountContextProtocol {
    var concrete: AccountContext {
        guard let value = self as? AccountContext else { preconditionFailure("call packages are always driven by a concrete AccountContext") }
        return value
    }
}

extension SharedAccountContextProtocol {
    var concrete: SharedAccountContext {
        guard let value = self as? SharedAccountContext else { preconditionFailure("call packages are always driven by a concrete SharedAccountContext") }
        return value
    }
}
