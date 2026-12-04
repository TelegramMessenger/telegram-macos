import Foundation
import TgVoipWebrtc

public typealias CallIncomingAudioHandler = (_ ssrc: UInt32, _ sampleRate: Int, _ samples: Data) -> Void

func makeNativeIncomingAudioHandler(_ handler: CallIncomingAudioHandler?) -> (([OngoingCallIncomingAudio]) -> Void)? {
    guard let handler else {
        return nil
    }
    return { chunks in
        for chunk in chunks {
            handler(chunk.ssrc, Int(chunk.sampleRate), chunk.samples)
        }
    }
}
