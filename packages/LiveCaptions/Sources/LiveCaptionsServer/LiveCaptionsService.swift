#if os(macOS)
import IsolatedXPC
#else
import IsolatedProcess
#endif
import LiveCaptionsContract
import LiveCaptionsCore
import LiveCaptionsStreams
import PlatformServices

public enum LiveCaptionsService {
    public static func run() -> Never {
        let helper = CaptionHelper { try CaptionModels(recognizer: $0, voiceDetector: $1, threads: $2) }
        #if os(macOS)
        XPCIsolatedHelper.run(.liveCaptions) { request, _ in helper.answer(request) }
        #else
        ProcessIsolatedHelper.run(.liveCaptions) { request, _ in helper.answer(request) }
        #endif
    }
}
