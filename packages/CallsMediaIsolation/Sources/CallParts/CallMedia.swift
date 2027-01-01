import Foundation
import PlatformServices

public enum CallMedia: UInt16, CaseIterable {
    case audio = 1, video

    private static let audioHelper = CallMedia.audio.makeHelper("CallAudioService")
    private static let videoHelper = CallMedia.video.makeHelper("CallVideoService")
    private static let audioChannels = CallMedia.audio.makeChannels()
    private static let videoChannels = CallMedia.video.makeChannels()

    public var helper: IsolatedHelper { self == .audio ? Self.audioHelper : Self.videoHelper }
    public var channels: IsolatedChannels { self == .audio ? Self.audioChannels : Self.videoChannels }

    private var messages: IsolatedMessageLimits { .channels(maximumMessageBytes: self == .audio ? 9 << 20 : 13 << 20) }

    private func makeHelper(_ name: String) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumBytes = 256 << 20
        limits.idleTime = 10
        return IsolatedHelper(name: name, operations: [], limits: limits, messages: messages)
    }

    private func makeChannels() -> IsolatedChannels { IsolatedChannels(limits: messages) { Platform.current.isolatedService(helper) } }

    public func host(accept: @escaping (_ channel: IsolatedChannel, _ opening: Data) -> IsolatedChannel.Handlers?) -> IsolatedChannelHost {
        IsolatedChannelHost(limits: messages, maximumChannels: 4096) { channel, kind, opening in kind == rawValue ? accept(channel, opening) : nil }
    }
}
