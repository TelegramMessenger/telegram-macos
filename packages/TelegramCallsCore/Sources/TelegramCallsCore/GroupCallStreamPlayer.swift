import BroadcastPlayback
import Foundation
import SwiftSignalKit
import TelegramCore
import MediaPlayerCore

final class GroupCallStreamPlayer: GroupCallPlayer, BroadcastPlaybackEnvironment {
    private let view = MediaPlayerView()
    private let source: BroadcastStreamPlayerSource
    private lazy var controller = BroadcastPlaybackController(format: .unified, environment: self)
    private let partReader = BroadcastPartReader()
    private let networkStateValue = ValuePromise(GroupCallMedia.NetworkState(), ignoreRepeated: true)
    private let rejoin: () -> Void
    private var player: (any MediaPartsPlayer)?
    private let disposables = DisposableSet()
    private var fetcher: GroupCallBroadcastParts?
    private var stopped = false

    var networkState: Signal<GroupCallMedia.NetworkState, NoError> { self.networkStateValue.get() }

    init(account: Account, playerType: any MediaPartsPlayer.Type, rejoin: @escaping () -> Void) {
        self.rejoin = rejoin
        self.view.isHidden = true
        let player = playerType.init(view: self.view)
        self.source = BroadcastStreamPlayerSource(show: { [weak player] in player?.setParts($0) })
        player.onVideoFrameDimensions = { [weak self] _ in
            guard let self, !self.stopped else { return }
            self.view.isHidden = false
        }
        self.player = player
        self.disposables.add(player.status.start(next: { [weak self] status in
            DispatchQueue.main.async { [weak self] in
                self?.controller.updatePlayback(position: status.timestamp, isPlaying: status.status == .playing)
            }
        }))
        self.disposables.add((account.networkType |> deliverOnMainQueue).start(next: { [weak self] type in
            self?.controller.setNetworkClass(broadcastNetworkClass(type))
        }))
    }

    deinit { self.disposables.dispose() }

    func makeJoinPayload() -> (String, UInt32) {
        let ssrc = UInt32.random(in: 1 ..< UInt32(Int32.max - 1))
        return (#"{"fingerprints":[],"pwd":"","ssrc":\#(ssrc),"ssrc-groups":[],"ufrag":""}"#, ssrc)
    }

    func joined(_ stream: GroupCallBroadcastStream, engine: TelegramEngine) {
        guard !self.stopped else { return }
        self.fetcher = GroupCallBroadcastParts(engine: engine, queue: .mainQueue(), stream: stream)
        self.networkStateValue.set(.init(isConnected: true))
        self.controller.joined()
    }

    func stop() {
        guard !self.stopped else { return }
        self.stopped = true
        self.controller.stop()
        self.disposables.dispose()
        self.player?.pause()
        self.player = nil
        self.view.reset()
        self.fetcher = nil
        self.partReader.stop()
    }

    func makeVideoView() -> PresentationCallVideoView {
        let view = self.view
        return PresentationCallVideoView(holder: view, view: view, setVideoContentMode: { [weak view] in view?.setVideoGravity($0) },
            setOnIsMirroredUpdated: { _ in }, setIsPaused: { _ in }, renderToSize: { [weak view] _, _ in view?.updateLayout() })
    }

    var now: Double { ProcessInfo.processInfo.systemUptime }

    func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: action)
        return BroadcastToken()
    }

    func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
        if let fetcher = self.fetcher { return fetcher.edge(completion: completion) }
        completion(.failed)
        return BroadcastToken()
    }

    func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void) -> BroadcastCancellable {
        if let fetcher = self.fetcher { return fetcher.load(request, completion: completion) }
        completion(.notReady, nil)
        return BroadcastToken()
    }

    func requestRejoin() { self.rejoin() }

    func seek(to positionMs: Int64) { self.player?.seek(timestamp: Double(positionMs) / 1000, play: true) }

    func read(_ data: Data, id: UInt64) {
        self.partReader.read(data) { [weak self] part in
            guard let self else {
                if let part { EngineTempBox.shared.dispose(part.file) }
                return
            }
            if let part { self.source.add(part, id: id) }
            self.controller.read(id, isFilm: part != nil, sound: part?.audioDuration)
        }
    }

    func show(_ films: [BroadcastFilm]) { self.source.publish(films) }

    func free(_ film: UInt64) { self.source.remove(film) }
}
