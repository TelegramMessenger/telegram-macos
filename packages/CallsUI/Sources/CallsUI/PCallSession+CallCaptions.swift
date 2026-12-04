import CallCaptions
import TelegramCallsCore

public extension PCallSession {
    var captions: CallCaptionsSession {
        if let captionsSession = captionsAttachment as? CallCaptionsSession {
            return captionsSession
        }
        let session = CallCaptionsSession(account: account, peerId: peerId, presentation: .latestBySpeaker, setAudioHandler: { [weak self] handler in
            self?.setCaptionAudioHandler(handler)
        })
        captionsAttachment = session
        onStopLiveCaptions = { [weak session] in
            session?.setEnabled(false)
        }
        return session
    }

    func setLiveCaptionsEnabled(_ enabled: Bool) {
        if enabled {
            guard canEnableLiveCaptions else { return }
            captions.setEnabled(true)
        } else {
            (captionsAttachment as? CallCaptionsSession)?.setEnabled(false)
        }
    }
}
