import Cocoa
import XCTest
import SwiftSignalKit
import RangeSet

__HELPER__

__MODEL__

protocol APDelegate: AnyObject {}

enum Value: Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case list([Value])
    case record([String: Value])
}

struct Message { let id: Int }
struct MediaFile {
    struct FileId { let id: Int64 }
    let fileId: FileId
}
struct FileMediaReference { let media: MediaFile }
enum LoomMediaImages { static func key(_ id: Int) -> String { String(id) } }
func profileKey(_ file: MediaFile) -> String { String(file.fileId.id) }
func coverId(_ song: APSongItem) -> String { "" }
func savedReference(_ song: APSongItem) -> FileMediaReference? { nil }
func timerText(_ seconds: Int) -> String { String(seconds) }

final class WeakReference<T: AnyObject> { weak var value: T?; init(value: T) { self.value = value } }
enum APState: Equatable {
    case waiting
    case stoped
    case playing(current: Double, duration: Double, progress: Double)
    case paused(current: Double, duration: Double, progress: Double)
    case fetching(Float)
}
enum LocalAnimatedSticker: String { case playlist_play_pause, playlist_pause_play }
final class AudioTransportLayer {
    var showsPause = false
    func setStatus(_ status: APController.State.Status, animated: Bool) {}
}
final class APSongItem {
    enum Entry { case song(Message); case savedMusic(FileMediaReference, Int); case single }
    struct Status {
        var generationTimestamp: Double = 0
        var timestamp: Double = 0
        var baseRate: Double = 1
        var seekId: Int = 0
    }
    let stableId: Int
    let entry: Entry
    var state: APState = .playing(current: 10, duration: 60, progress: 0.2)
    var duration: Double? = 60
    var songName: String = "Track"
    var performerName: String = "Artist"
    var status = Status()
    init(_ id: Int) {
        stableId = id
        entry = .song(Message(id: id))
    }
}
final class StubPlayer {
    enum End { case stop }
    var actionAtEnd = End.stop
    func pause() {}
}
final class APController: NSObject {
    struct State {
        enum Status { case playing, paused, waiting, stopped }
        enum Order { case normal, reversed, random }
        enum Repeat { case none, one, circle }
        var status: Status = .playing
        var orderState: Order = .normal
        var repeatState: Repeat = .none
    }
    var state = State()
    var volume: Float = 1
    var prevEnabled = true
    var nextEnabled = true
    var playbackGeneration: UInt64 = 0
    var playlistGeneration: UInt64 = 0
    var completingPlaylistGeneration: UInt64?
    let statusDisposable = MetaDisposable()
    let timebaseDisposable = MetaDisposable()
    let itemDisposable = MetaDisposable()
    var prevNextDisposable = DisposableSet()
    var _timebase: Int?
    var listeners: [WeakReference<NSObject>] = []
    var currentSong: APSongItem? = APSongItem(1)
    var song: APSongItem? { currentSong }
    var mediaPlayer: StubPlayer? = StubPlayer()
    var timerStops = 0
    __CORE_BUFFER__
    func notifySongDidStopPlaying(item: APSongItem, animated: Bool) {}
    func stopTimer() { timerStops += 1 }
    __LISTENERS__
    __STOP__
}
__PLAYLIST_OBSERVER__

final class BufferingTests: XCTestCase {
    private func bufferRanges(from value: Value?) -> [Range<CGFloat>] {
        guard case let .record(fields)? = value, case let .list(items)? = fields["ranges"] else { return [] }
        return items.compactMap { item in
            guard case let .list(pair) = item, pair.count == 2,
                  case let .double(lower) = pair[0], case let .double(upper) = pair[1] else { return nil }
            return CGFloat(lower) ..< CGFloat(upper)
        }
    }

    private func trackId(from value: Value?) -> String? {
        guard case let .record(fields)? = value, case let .string(id)? = fields["trackId"] else { return nil }
        return id
    }

    func testEmptyRangeClearsPreviousBufferInBothViews() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        controller.bufferingStatus = .single((RangeSet(0 ..< 40), 100))
        controller.bufferingStatus = .single((RangeSet(), 100))
        XCTAssertEqual(bufferRanges(from: latest), [])
    }
    func testUnknownSizeClearsPreviousBuffer() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        for size: Int64 in [0, -1] {
            controller.bufferingStatus = .single((RangeSet(0 ..< 40), 100))
            controller.bufferingStatus = .single((RangeSet(0 ..< 40), size))
            XCTAssertEqual(bufferRanges(from: latest), [])
        }
    }
    func testFragmentedBufferPreservesOffsets() {
        var ranges = RangeSet<Int64>()
        ranges.insert(contentsOf: 0 ..< 20)
        ranges.insert(contentsOf: 60 ..< 80)
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        controller.bufferingStatus = .single((ranges, 100))
        XCTAssertEqual(bufferRanges(from: latest), [0 ..< 0.2, 0.6 ..< 0.8])
    }
    func testOutOfBoundsRangesAreClippedWithoutOverflow() {
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(Int64.min ..< 40), size: 100), [0 ..< 0.4])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(60 ..< Int64.max), size: 100), [0.6 ..< 1])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(Int64.min ..< Int64.max), size: 100), [])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(101 ..< Int64.max), size: 100), [])
    }
    func testFullResourceHasNoBufferOverlay() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        controller.bufferingStatus = .single((RangeSet(0 ..< 100), 100))
        XCTAssertEqual(bufferRanges(from: latest), [])
    }
    func testNilEmissionClearsBuffer() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        controller.bufferingStatus = .single((RangeSet(0 ..< 40), 100))
        XCTAssertFalse(bufferRanges(from: latest).isEmpty)
        controller.bufferingStatus = .single(nil)
        XCTAssertEqual(bufferRanges(from: latest), [])
    }
    func testNilControllerPublishesNull() {
        var updates: [Value] = []
        let observer = PlaybackObserver(player: nil, playPause: nil) { updates.append($0) }
        observer.detach()
        XCTAssertEqual(updates, [.null])
    }
    func testControllerWithoutSongPublishesNull() {
        let controller = APController()
        controller.currentSong = nil
        var updates: [Value] = []
        let observer = PlaybackObserver(player: controller, playPause: nil) { updates.append($0) }
        defer { observer.detach() }
        XCTAssertEqual(updates, [.null])
    }
    func sendAll(_ song: APSongItem, from controller: APController, to observer: PlaybackObserver) {
        observer.songDidChanged(song: song, for: controller, animated: false)
        observer.songDidChangedState(song: song, for: controller, animated: false)
        observer.songDidStartPlaying(song: song, for: controller, animated: false)
        observer.songDidStopPlaying(song: song, for: controller, animated: false)
        observer.playerDidChangedTimebase(song: song, for: controller, animated: false)
    }
    func testOldControllerEventsAreIgnored() {
        let old = APController(), current = APController()
        var updates = 0
        let observer = PlaybackObserver(player: current, playPause: nil) { _ in updates += 1 }
        defer { observer.detach() }
        updates = 0
        sendAll(old.currentSong!, from: old, to: observer)
        observer.audioDidCompleteQueue(for: old, animated: false)
        XCTAssertEqual(updates, 0)
    }
    func testPreviousSongEventsOnCurrentControllerAreIgnored() {
        let controller = APController()
        var updates = 0
        let observer = PlaybackObserver(player: controller, playPause: nil) { _ in updates += 1 }
        defer { observer.detach() }
        let old = controller.currentSong!
        controller.currentSong = APSongItem(2)
        updates = 0
        sendAll(old, from: controller, to: observer)
        XCTAssertEqual(updates, 0)
    }
    func testCurrentEventsPublishSong() {
        let controller = APController()
        var ids: [String?] = []
        let observer = PlaybackObserver(player: controller, playPause: nil) { ids.append(self.trackId(from: $0)) }
        defer { observer.detach() }
        ids.removeAll()
        sendAll(controller.currentSong!, from: controller, to: observer)
        XCTAssertEqual(ids, ["1", "1", "1", "1", "1"])
    }
    func testCompletionClearsVisiblePlaybackState() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        controller.bufferingStatus = .single((RangeSet(0 ..< 40), 100))
        observer.audioDidCompleteQueue(for: controller, animated: false)
        XCTAssertEqual(latest, .null)
        controller.bufferingStatus = .single((RangeSet(0 ..< 60), 100))
        XCTAssertEqual(latest, .null)
    }
    func testDetachRemovesListenerAndStopsUpdates() {
        let controller = APController()
        var updates = 0
        var observer: PlaybackObserver? = PlaybackObserver(player: controller, playPause: nil) { _ in updates += 1 }
        weak var weakObserver = observer
        XCTAssertEqual(controller.listeners.count, 1)
        observer?.detach()
        observer = nil
        XCTAssertNil(weakObserver)
        XCTAssertEqual(controller.listeners.count, 0)
        let count = updates
        controller.bufferingStatus = .single((RangeSet(0 ..< 40), 100))
        XCTAssertEqual(updates, count)
    }
    func testStopPublishesNilAndDetachesResourceSignal() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        let pipe = ValuePipe<(RangeSet<Int64>, Int64)?>()
        var disposed = false
        controller.bufferingStatus = Signal { subscriber in
            let inner = pipe.signal().start(next: subscriber.putNext)
            return ActionDisposable { disposed = true; inner.dispose() }
        }
        pipe.putNext((RangeSet(0 ..< 40), 100))
        controller.stop()
        XCTAssertTrue(disposed)
        XCTAssertEqual(bufferRanges(from: latest), [])
        pipe.putNext((RangeSet(0 ..< 80), 100))
        XCTAssertEqual(bufferRanges(from: latest), [])
        XCTAssertNil(controller.mediaPlayer)
        XCTAssertEqual(controller.timerStops, 1)
    }
    func testQueuedBufferCannotReappearAfterStop() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        let pipe = ValuePipe<(RangeSet<Int64>, Int64)?>()
        controller.bufferingStatus = pipe.signal()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { pipe.putNext((RangeSet(0 ..< 40), 100)); group.leave() }
        group.wait()
        controller.stop()
        let drained = expectation(description: "drain")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(bufferRanges(from: latest), [])
    }
    func testQueuedPreviousResourceCannotReplaceCurrentBuffer() {
        let controller = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: controller, playPause: nil) { latest = $0 }
        defer { observer.detach() }
        let pipe = ValuePipe<(RangeSet<Int64>, Int64)?>()
        controller.bufferingStatus = pipe.signal()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { pipe.putNext((RangeSet(0 ..< 40), 100)); group.leave() }
        group.wait()
        controller.stop()
        controller.currentSong = APSongItem(2)
        controller.bufferingStatus = .single((RangeSet(60 ..< 80), 100))
        let drained = expectation(description: "drain")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(bufferRanges(from: latest), [0.6 ..< 0.8])
    }
    func testQueuedOldBufferCannotDeliverAfterDetach() {
        let old = APController()
        var latest: Value?
        let observer = PlaybackObserver(player: old, playPause: nil) { latest = $0 }
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { old.bufferingStatus = .single((RangeSet(0 ..< 40), 100)); group.leave() }
        group.wait()
        observer.detach()
        latest = nil
        let drained = expectation(description: "drain")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertNil(latest)
    }
}
