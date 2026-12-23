import SwiftSignalKit

enum WebAppMiniAppReply {
    static func fullscreenFailure(isFullScreen: Bool) -> (name: String, data: String)? {
        isFullScreen ? ("fullscreen_failed", "{error: \"ALREADY_FULLSCREEN\"}") : nil
    }

    static func phoneShare(_ share: Signal<Bool, NoError>) -> Signal<Bool, NoError> {
        Signal { subscriber in
            let sent = Atomic(value: false)
            return share.start(next: { value in
                if value && !sent.swap(true) { subscriber.putNext(true) }
            }, completed: {
                if !sent.with({ $0 }) { subscriber.putNext(false) }
                subscriber.putCompletion()
            })
        }
    }
}
