import CLoomHost
import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStoryClock: Equatable {
    let duration: Double
    private var base = 0.0
    private var since: Double?

    init(_ duration: Double) { self.duration = duration }

    var isRunning: Bool { since != nil }

    func position(at now: Double) -> Double { min(duration, base + (since.map { max(0, now - $0) } ?? 0)) }

    mutating func play(at now: Double) { if since == nil { since = now } }

    mutating func pause(at now: Double) { (base, since) = (position(at: now), nil) }

    mutating func restart(at now: Double) { (base, since) = (0, since.map { _ in now }) }
}

final class ClientStoryMedia {
    enum Phase { case waiting, playing, paused, finished }

    private static let photoDuration = 7.0
    private static let edge = 1920.0
    private static let corners = Radii(10)

    let id: StoryId
    let isUnsupported: Bool
    private(set) var phase = Phase.waiting
    private(set) var isLoaded: Bool
    private(set) var seeks = 0
    var changed: () -> Void = {}
    private let media: ClientMedia
    private let still: ClientResource?
    private let tiny: Data?
    private let video: (file: TelegramMediaFile, source: ClientResource)?
    private var player: ClientPlayer?
    private var clock = ClientStoryClock(photoDuration)
    private var timer: ClientTimer?
    private var isWanted = false
    private var isBroken = false
    private var isMuted = false

    init(_ slice: StoryContentContextState.FocusedSlice, media: ClientMedia) {
        (id, self.media) = (slice.mediaId, media)
        let shown = Self.shown(slice)
        still = Self.still(slice)
        tiny = (shown as? TelegramMediaImage)?.immediateThumbnailData ?? (shown as? TelegramMediaFile)?.immediateThumbnailData
        video = (shown as? TelegramMediaFile).flatMap { file in file.isVideo ? Self.source(file.resource, of: file, in: slice).map { (file, $0) } : nil }
        isUnsupported = video == nil && !(shown is TelegramMediaImage)
        isLoaded = isUnsupported
    }

    var isVideo: Bool { video != nil }

    var isSilent: Bool { facts?.isSilent ?? true }

    var duration: Double { player?.duration ?? facts?.duration ?? clock.duration }

    var position: Double { player?.position ?? clock.position(at: ClientPictures.now) }

    func play() {
        isWanted = true
        guard phase != .finished else { return }
        if let video, !isBroken {
            guard let player else { return open(video.file, video.source) }
            if player.state == .paused { player.toggle() }
        } else if isLoaded, phase != .playing {
            clock.play(at: ClientPictures.now)
            wait()
            enter(.playing)
        }
    }

    func pause() {
        isWanted = false
        if player?.state == .playing { player?.toggle() }
        guard phase == .playing || phase == .waiting else { return }
        clock.pause(at: ClientPictures.now)
        timer = nil
        enter(.paused)
    }

    func restart() {
        seeks += 1
        if phase == .finished { player = nil }
        phase = .waiting
        if let player { player.seek(0) } else if video == nil || isBroken { clock.restart(at: ClientPictures.now) }
        isWanted ? play() : enter(.paused)
    }

    func seek(_ share: Double) {
        guard let player else { return }
        seeks += 1
        player.seek(share)
        changed()
    }

    func mute(_ muted: Bool) {
        isMuted = muted
        player?.mute(muted)
    }

    func close() {
        changed = {}
        (player, timer, isWanted) = (nil, nil, false)
    }

    func draw(_ canvas: Canvas, _ rect: CGRect) {
        canvas.fill(rect, Self.corners, Ink(0, 0, 0))
        if let player, player.film.draw(canvas, rect, Self.corners, at: Int64(player.position * 1_000_000), fills: true) { return arrive() }
        guard let still, let image = media.pictures.image(still, edge: Self.edge) else {
            if let image = tiny.flatMap(media.pictures.tiny) { image.fill(canvas, rect, Self.corners) }
            return
        }
        image.fill(canvas, rect, Self.corners)
        if video == nil { arrive() }
    }

    static func preview(_ slice: StoryContentContextState.FocusedSlice, _ pictures: ClientPictures) -> ClientImage? { still(slice).flatMap { pictures.image($0, edge: edge) } }

    private var facts: (duration: Double, isSilent: Bool)? {
        for case let .Video(duration, _, flags, _, _, _, _) in video?.file.attributes ?? [] { return (max(1, duration), flags.contains(.isSilent)) }
        return nil
    }

    static func original(_ slice: StoryContentContextState.FocusedSlice) -> (resource: ClientResource, name: String)? {
        let media = slice.item.storyItem.media._asMedia()
        if let file = media as? TelegramMediaFile { return source(file.resource, of: file, in: slice).map { ($0, file.fileName ?? "story_\(slice.mediaId.id).mp4") } }
        return ((media as? TelegramMediaImage)?.representations).flatMap(largestImageRepresentation).flatMap { source($0.resource, of: media, in: slice) }.map { ($0, "story_\(slice.mediaId.id).jpg") }
    }

    private func arrive() {
        guard !isLoaded else { return }
        isLoaded = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.changed()
            if self.isWanted { self.play() }
        }
    }

    private func fail() {
        let length = duration
        (isBroken, isLoaded, player, clock) = (true, true, nil, ClientStoryClock(length))
        changed()
        if isWanted { play() }
    }

    private func open(_ file: TelegramMediaFile, _ source: ClientResource) {
        guard let session = media.session(source, file.size ?? 0, edge: Self.edge) else { return fail() }
        let made = ClientPlayer(session, key: "story", name: "story", duration: duration, changed: { [weak self] in self?.follow() }, ended: { [weak self] in session.info == nil ? self?.fail() : self?.finish() })
        made.mute(isMuted)
        if !isBroken { player = made }
    }

    private func follow() {
        guard let player, phase != .finished else { return }
        switch player.state {
        case .fetching: break
        case .playing where !isWanted: player.toggle()
        case .playing: if phase != .playing { enter(.playing) }
        case .paused: if phase == .playing { enter(.paused) }
        }
    }

    private func wait() {
        timer = ClientTimer(max(0, clock.duration - clock.position(at: ClientPictures.now)), repeats: false) { [weak self] in self?.finish() }
    }

    private func finish() {
        timer = nil
        clock.pause(at: ClientPictures.now)
        enter(.finished)
    }

    private func enter(_ next: Phase) {
        guard phase != next else { return }
        phase = next
        changed()
        loom_host_redraw()
    }

    private static func shown(_ slice: StoryContentContextState.FocusedSlice) -> Media {
        let story = slice.item.storyItem
        return (slice.additionalPeerData.preferHighQualityStories ? story.media : story.alternativeMediaList.first ?? story.media)._asMedia()
    }

    private static func still(_ slice: StoryContentContextState.FocusedSlice) -> ClientResource? {
        let media = shown(slice)
        let sizes = (media as? TelegramMediaImage)?.representations ?? (media as? TelegramMediaFile)?.previewRepresentations ?? []
        return largestImageRepresentation(sizes).flatMap { source($0.resource, of: media, in: slice) }
    }

    private static func source(_ resource: TelegramMediaResource, of media: Media, in slice: StoryContentContextState.FocusedSlice) -> ClientResource? {
        PeerReference(slice.mediaPeer._asPeer()).map { peer in
            ClientResource(resource: resource, reference: .media(media: .story(peer: peer, id: slice.item.storyItem.id, media: media), resource: resource), type: .story, peerId: peer.id)
        }
    }
}
