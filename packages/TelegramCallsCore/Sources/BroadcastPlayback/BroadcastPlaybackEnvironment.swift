public protocol BroadcastCancellable: AnyObject {
    func cancel()
}

// What the controller needs from the system and what it orders. All calls and callbacks happen on one thread, the controller's.
public protocol BroadcastPlaybackEnvironment: AnyObject {
    // The bytes of a part, or what a listener's engine read from them.
    associatedtype Part
    // Seconds, monotonic: the host clock.
    var now: Double { get }
    func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable
    // Listener format: the server's time, ms. Unified: `phone.getGroupCallStreamChannels`' `last_timestamp_ms`, with
    // the server's time as the fallback.
    func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable
    // With `.data`, the part; nil when it could not be read.
    func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Part?) -> Void) -> BroadcastCancellable
    // A part answered `GROUPCALL_JOIN_MISSING`: the call has to join again.
    func requestRejoin()

    // Listener format. Playing: the broadcast's sound replaces the call's own. Not playing: everything added is forgotten.
    func setPlaying(_ isPlaying: Bool)
    func setState(isConnected: Bool, isTransitioningFromBroadcastToRtc: Bool)
    // A segment given again (a video re-fetched at another quality) replaces its videos in place, also while it plays.
    func addAudio(_ part: Part, at timestampMs: Int64)
    func addVideo(_ part: Part, of endpointId: String, at timestampMs: Int64)
    // The playhead enters the segment at `hostTime`, `offsetMs` into it. What plays at any moment is the latest play
    // whose `hostTime` has been reached.
    func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int)

    // Unified. The answer of `read` goes to the controller's `read`; its film is kept under that id until `free`.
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
