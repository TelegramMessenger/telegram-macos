public protocol BroadcastCancellable: AnyObject {
    func cancel()
}

public protocol BroadcastPlaybackEnvironment: AnyObject {
    associatedtype Part
    // Seconds, monotonic: the host clock.
    var now: Double { get }
    func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable
    // Listener format: the server's time, ms. Unified: `phone.getGroupCallStreamChannels`' `last_timestamp_ms`, with
    // the server's time as the fallback.
    func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable
    func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Part?) -> Void) -> BroadcastCancellable
    func requestRejoin()

    func setPlaying(_ isPlaying: Bool)
    func setState(isConnected: Bool, isTransitioningFromBroadcastToRtc: Bool)
    func addAudio(_ part: Part, at timestampMs: Int64)
    func addVideo(_ part: Part, of endpointId: String, at timestampMs: Int64)
    func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int)

    func seek(to positionMs: Int64)
    func read(_ part: Part, id: UInt64)
    func show(_ films: [BroadcastFilm])
    func free(_ film: UInt64)
}

public extension BroadcastPlaybackEnvironment {
    func setPlaying(_: Bool) {}
    func setState(isConnected _: Bool, isTransitioningFromBroadcastToRtc _: Bool) {}
    func addAudio(_: Part, at _: Int64) {}
    func addVideo(_: Part, of _: String, at _: Int64) {}
    func play(segmentTimestampMs _: Int64, at _: Double, offsetMs _: Int) {}
    func seek(to _: Int64) {}
    func read(_: Part, id _: UInt64) {}
    func show(_: [BroadcastFilm]) {}
    func free(_: UInt64) {}
}
