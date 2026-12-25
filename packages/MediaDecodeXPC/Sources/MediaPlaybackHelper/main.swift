import MediaPlaybackNative
import Foundation
import IsolatedProcess
import MediaPlayback
import PlatformServices

#if !os(macOS)
ProcessIsolatedHelper.run(.mediaPlayback) { request, _ in
    let input = Array(request.payload)
    let count = Int((request.operation == .mediaFiles ? playback_inspect : playback_answer)(input, input.count))
    guard count > 0 else { return .failure(.unsupportedInput) }
    var reply = [UInt8](repeating: 0, count: count)
    return playback_take(&reply, count) ? .success(Data(reply)) : .failure(.internalError)
}
#endif
