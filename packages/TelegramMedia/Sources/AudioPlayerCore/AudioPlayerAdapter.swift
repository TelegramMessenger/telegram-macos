import Foundation
import MediaPlayerCore
import PlatformServices
import RangeSet
import SwiftSignalKit
import TelegramCore

final class APPlayerAdapter {
    let player: MediaPlayer
    private let ranges: Signal<(RangeSet<Int64>, Int64)?, NoError>
    private let item: APSongItem
    private let streamable: Bool
    private var subscriptions: DisposableSet? = DisposableSet()
    private let neighbors = MetaDisposable()
    private var timer: SwiftSignalKit.Timer?

    init(item: APSongItem, state: APPlaybackState, streamable: Bool, profile: Bool, ended: @escaping () -> Void) {
        self.item = item
        self.streamable = streamable
        let postbox = item.account.postbox
        let size = item.resource.size ?? 0
        ranges = postbox.mediaBox.resourceRangesStatus(item.resource) |> map { ($0, size) } |> deliverOnMainQueue
        player = MediaPlayer(postbox: postbox, userLocation: item.userLocation, userContentType: .audio, reference: item.reference, streamable: streamable, video: false, preferSoftwareDecoding: false, enableSound: true, baseRate: state.baseRate, volume: state.volume, fetchAutomatically: false, extractsAudioFeatures: profile)
        player.actionAtEnd = .action { Queue.mainQueue().async(ended) }
    }

    func observe(buffer: @escaping ((RangeSet<Int64>, Int64)?) -> Void, timebase: @escaping (MediaPlayerClock?) -> Void, send: @escaping (APPlayback.Event) -> Void) {
        subscriptions?.add(ranges.start(next: buffer))
        subscriptions?.add((player.timebase |> map { $0.map { $0 as! MediaPlayerClock } } |> deliverOnMainQueue).start(next: timebase))
        subscriptions?.add((player.status |> deliverOnMainQueue).start(next: { send(.status($0)) }))
        if !streamable {
            subscriptions?.add(item.pullResource().start(next: { send($0.complete ? .fetched : .fetching($0.progress)) }))
        }
    }

    func prefetch(_ items: [APSongItem]) {
        let requests = DisposableSet()
        neighbors.set(requests)
        guard !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return }
        for item in items where item.mediaFile.map({ lockdownFileRule($0, scope: .extended) == .allow }) ?? true {
            requests.add(fetchedMediaResource(mediaBox: item.account.postbox.mediaBox, userLocation: item.userLocation, userContentType: .audio, reference: item.reference, statsCategory: .audio).start())
        }
    }

    func interpolate(_ status: MediaPlayerStatus?, tick: @escaping (APPlayback.Event) -> Void) {
        timer?.invalidate()
        timer = nil
        guard let status else { return }
        timer = SwiftSignalKit.Timer(timeout: 0.2, repeat: true, completion: {
            tick(.tick(status, PlatformClock.now))
        }, queue: .mainQueue())
        timer?.start()
    }

    func stop() {
        player.actionAtEnd = .stop
        player.pause()
        timer?.invalidate()
        subscriptions?.dispose()
        subscriptions = nil
        neighbors.dispose()
    }

    deinit {
        timer?.invalidate()
        subscriptions?.dispose()
        neighbors.dispose()
    }
}
