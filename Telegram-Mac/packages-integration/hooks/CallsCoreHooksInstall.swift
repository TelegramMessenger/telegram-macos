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
import PlatformMac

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
        showCallNotice(event, arguments, for: window, onResult: onResult)
    }, isCallVideoOptimized: {
        CallVideoTuning.isOptimized
    }, makeMetalVideoSource: { stream in
        MetalVideoMakeSource(videoStreamSignal: stream)
    }, makeMetalVideoView: { source in
        guard let videoSource = source as? VideoSource else {
            return nil
        }
        let video = MetalVideoMakeVideo(videoSource: videoSource)
        return PresentationCallVideoView(holder: video, view: MetalVideoMakeView(video), setOnFirstFrameReceived: { [weak video] f in
            video?.firstFrameRendered = {
                f?(0)
            }
        }, getOrientation: {
            .rotation0
        }, getAspect: {
            return 0
        }, setVideoContentMode: { [weak video] gravity in
            video?.setGravity(gravity)
        }, setOnOrientationUpdated: { _ in
        }, setOnIsMirroredUpdated: { _ in
        }, setIsPaused: { [weak video] paused in
            video?.isPaused = paused
        }, renderToSize: { [weak video] size, animated in
            video?.resize(to: size, curve: animated ? LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0) : nil)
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

extension SharedAccountContext {
    func updateStatusBarImage(_ image: PlatformApplicationIcon?) {
        updateStatusBarImage(image?.nativeImage)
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
