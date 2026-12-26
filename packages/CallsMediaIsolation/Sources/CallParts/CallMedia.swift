import Foundation
import PlatformServices

public extension IsolatedHelper {
    static let callAudio = CallMedia.audio.helper("CallAudioService")
    static let callVideo = CallMedia.video.helper("CallVideoService")
}

public enum CallMedia: UInt16, CaseIterable {
    case audio = 1, video

    private static let audioChannels = CallMedia.audio.channels { Platform.current.isolatedService(.callAudio) }
    private static let videoChannels = CallMedia.video.channels { Platform.current.isolatedService(.callVideo) }

    public var helper: IsolatedHelper { self == .audio ? .callAudio : .callVideo }
    public var channels: IsolatedChannels { self == .audio ? Self.audioChannels : Self.videoChannels }

    private var messages: IsolatedMessageLimits { .channels(maximumMessageBytes: self == .audio ? 9 << 20 : 13 << 20) }

    fileprivate func helper(_ name: String) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumBytes = 256 << 20
        limits.idleTime = 10
        return IsolatedHelper(name: name, operations: [], limits: limits, messages: messages)
    }

    public func channels(over service: @escaping () -> IsolatedService) -> IsolatedChannels { IsolatedChannels(limits: messages, service: service) }

    public func host(accept: @escaping (_ channel: IsolatedChannel, _ opening: Data) -> IsolatedChannel.Handlers?) -> IsolatedChannelHost {
        IsolatedChannelHost(limits: messages, maximumChannels: 4096) { channel, kind, opening in kind == rawValue ? accept(channel, opening) : nil }
    }
}
