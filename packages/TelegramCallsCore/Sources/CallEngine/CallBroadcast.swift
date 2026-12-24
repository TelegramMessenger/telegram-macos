import CCallEngine
import Foundation

public struct BroadcastSoundInfo: Equatable {
    public let milliseconds: Int
    public let videoChannels: [String: Int32]

    public init?(_ part: Data) {
        let count = call_engine_broadcast_describe_sound([UInt8](part), part.count)
        var bytes = [UInt8](repeating: 0, count: count)
        guard count > 0, call_engine_copy_made(&bytes, count) == count else { return nil }
        let fields = String(decoding: bytes, as: UTF8.self).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        milliseconds = Int(fields[0]) ?? 0
        videoChannels = Dictionary(stride(from: 1, to: fields.count - 1, by: 2).map { (fields[$0 + 1], Int32(fields[$0]) ?? 0) }, uniquingKeysWith: { first, _ in first })
    }
}

public func broadcastSlice(of part: Data) -> Data? {
    var start = 0, length = 0
    guard call_engine_broadcast_find_slice([UInt8](part), part.count, &start, &length) else { return nil }
    return part.dropFirst(start).prefix(length)
}

public extension GroupCallInstance {
    static var broadcastTime: Double { call_engine_broadcast_now() }

    func setBroadcastPlaying(_ isPlaying: Bool) { call_engine_broadcast_set_playing(id, isPlaying) }
    func addBroadcast(sound: Data, at timestamp: Int64) { call_engine_broadcast_add_sound(id, timestamp, [UInt8](sound), sound.count) }
    func addBroadcast(video: Data, of endpointId: String, at timestamp: Int64) { call_engine_broadcast_add_video(id, endpointId, timestamp, [UInt8](video), video.count) }
    func playBroadcast(from timestamp: Int64, at time: Double, offset: Int) { call_engine_broadcast_play(id, timestamp, time, Int32(clamping: offset)) }
}
