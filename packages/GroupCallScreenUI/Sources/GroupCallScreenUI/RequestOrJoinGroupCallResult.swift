#if canImport(TgVoipWebrtc)
import TgVoipWebrtc
#endif
import SwiftSignalKit

public enum RequestOrJoinGroupCallResult {
    case success(GroupCallContext)
    case fail
    case samePeer(GroupCallContext)
}
