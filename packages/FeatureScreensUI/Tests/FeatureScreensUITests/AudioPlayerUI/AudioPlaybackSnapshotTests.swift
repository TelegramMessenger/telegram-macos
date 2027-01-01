@_spi(Testing) import AccountTestSupport
import InputDataUI
import LoomApp
import LoomTelegram
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

extension FeatureTestAccountContext: LoomUIContextProviding {
    var loomUI: LoomUIEnvironment {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        return LoomUIEnvironment { [context] in context }
    }
}

final class AudioPlaybackSnapshotTests: XCTestCase {
    private func record(_ state: APState, at time: Double = 10, begin: Double = 100, duration: Double? = nil, loaded: RangeSet<Int64> = RangeSet()) throws -> LoomRecord {
        let status = MediaPlayerStatus(generationTimestamp: begin, duration: 60, dimensions: .zero, timestamp: time, baseRate: 1.5, volume: 1, seekId: 3, status: .playing)
        guard case let .record(record) = try LoomValueEncoder.encode(AudioTimelineFacts(state, duration: duration, status: status, running: true, loaded: loaded, size: 100)) else { throw CocoaError(.coderInvalidValue) }
        return record
    }

    func testTimelineCarriesRawPlayerValues() throws {
        let playing = try record(.playing(current: -4.5, duration: 60.9, progress: 2), duration: 90, loaded: RangeSet(0 ..< 200))
        XCTAssertEqual(playing.dictionary, ["phase": "playing", "position": .double(-4.5), "length": .double(60.9), "fraction": .double(2), "songLength": .double(90), "begin": .double(100), "offset": .double(10), "speed": .double(1.5), "seek": .int(3), "running": .bool(true), "loaded": .list([.list([.int(0), .int(200)])]), "size": .int(100)])
        XCTAssertEqual(try [APState.waiting, .stoped, .paused(current: 1, duration: 2, progress: 0.5), .fetching(0.5)].map { try record($0)["phase"] }, ["waiting", "stopped", "paused", "fetching"])
        for value in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            let facts = try record(.paused(current: value, duration: value, progress: value), at: value, begin: value, duration: value)
            XCTAssertTrue(["position", "length", "fraction", "songLength", "begin", "offset"].allSatisfy { facts[$0] == nil })
        }
        XCTAssertTrue(isMusicPlaybackControllerType(APChatMusicController.self) && isMusicPlaybackControllerType(APProfileSavedController.self) && !isMusicPlaybackControllerType(APChatController.self))
    }

    func testStartedMessageReplacesTheSharedPlayer() {
        let context = FeatureTestAccountContext(), peerId = testPeerId(Namespaces.Peer.CloudUser, 7)
        let players = (0 ..< 2).map { _ in APChatMusicController(context: context, chatLocationInput: .peer(peerId: peerId, threadId: nil), isScheduled: false, index: nil) }
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        context.sharedContext.audio = players[0]
        XCTAssertTrue(APController.playOrToggle(message, in: context) { players[1] } === players[1])
        XCTAssertTrue(APController.current(context) === players[1])
    }

    func testLibraryFollowsOnePlayerAndLetsGoOfTheWindow() throws {
        FeatureScreensTestTheme.install()
        let context = FeatureTestAccountContext(), window = FeatureTestWindow(CGSize(width: 700, height: 500))
        let navigation = LoomNavigationHost(LoomScreenHost(frame: CGRect(x: 0, y: 0, width: 700, height: 500)), window), content = try XCTUnwrap(window.contentView)
        navigation.frame = content.bounds
        content.addSubview(navigation.view)
        let players = [7, 8].map { APChatMusicController(context: context, chatLocationInput: .peer(peerId: testPeerId(Namespaces.Peer.CloudUser, $0), threadId: nil), isScheduled: false, index: nil) }
        context.sharedContext.audio = players[1]
        func listens(_ player: APController) -> Bool { (Mirror(reflecting: player).superclassMirror?.superclassMirror?.children.first { $0.label == "listeners" }?.value as? [(target: Weak<AnyObject>, progressFrom: TimeInterval)])?.contains { $0.target.value != nil } == true }
        InlineAudioPlayer(controller: players[0], context: context).show(in: navigation)
        XCTAssertTrue(listens(players[0]) && !navigation.hasHeader(.audio))
        players[0].ready.set(.single(true))
        InlineAudioPlayer(controller: players[1], context: context).show(in: navigation)
        XCTAssertTrue(navigation.hasHeader(.audio) && !listens(players[0]) && listens(players[1]))
        navigation.view.removeFromSuperview()
        XCTAssertTrue(!listens(players[1]) && window.isMovable)
        content.addSubview(navigation.view)
        let bar = try XCTUnwrap((Mirror(reflecting: navigation.headerOwners[.audio] as Any).descendant("some", "screen") as? LoomEmbeddedScreen)?.platformView)
        window.pointer = bar.convert(CGPoint(x: 300, y: 51), to: nil)
        bar.onHostPointerMove?(window.pointer)
        XCTAssertTrue(listens(players[1]) && !window.isMovable)
        window.loseKey()
        XCTAssertTrue(window.isMovable)
        players[1].complete()
        XCTAssertTrue(!listens(players[1]) && context.sharedContext.endedAudio == 1)
    }
}

final class AudioQueueInAChatTests: OfflinePageTestCase {
    func testTheQueueGoesThroughAllSongsOfTheChat() throws {
        let chat = testPeerId(Namespaces.Peer.CloudUser, 7)
        context.offline = try OfflineAccount.open(at: root.path) { transaction in
            _ = transaction.addMessages((1 ... 250 as ClosedRange<Int32>).map { id in
                let song = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64(id)), partialReference: nil, resource: LocalFileMediaResource(fileId: Int64(id)), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mp4", size: 1, attributes: [.Audio(isVoice: false, duration: 3, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
                return .init(id: EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: id, flags: [.Incoming], tags: [.music], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [song])
            }, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: chat, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }.account
        let player = APChatMusicController(context: context, chatLocationInput: .peer(peerId: chat, threadId: nil), isScheduled: false, index: nil)
        defer { player.cleanup() }
        player.start()
        try wait { player.currentSong?.entry.index.id.id == 250 }
        for id: Int32 in Array((120 ..< 250).reversed()) + Array(121 ... 250) + [1] {
            if id % 40 == 0 { RunLoop.main.run(until: Date().addingTimeInterval(1)) }
            if id == 1 || id > player.currentSong?.entry.index.id.id ?? 0 { player.next() } else { player.prev() }
            XCTAssertEqual(player.currentSong?.entry.index.id.id, id)
        }
    }
}
