import XCTest
import SwiftSignalKit
import TelegramCore
import Postbox
@testable import StoryContent

final class StoryMediaPreloadTests: XCTestCase {
    private func info(_ id: Int32, priority: Int, peer: Int64 = 1, media: Int64 = 1, reactions: [MessageReaction.Reaction] = []) -> StoryPreloadInfo {
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: media), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return StoryPreloadInfo(peer: .user(id: peer, accessHash: 0), storyId: id, media: EngineMedia(image), reactions: reactions, priority: .top(position: priority))
    }

    func testPreloadingRetainsOverlappingStoriesAndReplacesChangedMedia() {
        let context = StoryMediaPreloadContext()
        var started: [StoryPreloadInfo] = []
        var stopped: [StoryPreloadInfo] = []
        func update(_ infos: [StoryPreloadInfo]) {
            context.update(infos) { info in
                Signal { _ in
                    started.append(info)
                    return ActionDisposable { stopped.append(info) }
                }
            }
        }
        let first = info(10, priority: 0)
        let second = info(11, priority: 1, reactions: [.custom(1), .custom(2)])
        let otherPeer = info(10, priority: 2, peer: 2)
        update([otherPeer, second, first])
        XCTAssertEqual(started.map(ObjectIdentifier.init), [first, second, otherPeer].map(ObjectIdentifier.init))
        update([info(11, priority: 0, reactions: [.custom(2), .custom(1)]), otherPeer])
        XCTAssertEqual(started.count, 3)
        XCTAssertEqual(stopped.count, 1)
        XCTAssertTrue(stopped.first === first)
        let replacement = info(11, priority: 0, media: 2, reactions: second.reactions)
        update([second, replacement, otherPeer])
        XCTAssertEqual(stopped.count, 2)
        XCTAssertTrue(stopped.last === second)
        XCTAssertEqual(started.count, 4)
        XCTAssertTrue(started.last === replacement)
        let changed = info(11, priority: 0, media: 2)
        update([changed, otherPeer])
        XCTAssertTrue(stopped.last === replacement)
        XCTAssertTrue(started.last === changed)
        context.dispose()
        update([first])
        XCTAssertEqual(started.count, 5)
        XCTAssertEqual(stopped.count, 5)
        XCTAssertEqual(Set(stopped.map(ObjectIdentifier.init)), Set(started.map(ObjectIdentifier.init)))
    }
    func testReactionPreloadsResolveUniqueKeysAndKeepTheAvailableOrder() {
        func file(_ id: Int64) -> TelegramMediaFile {
            .init(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                  resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                  immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        }
        func builtin(_ emoji: String, _ id: Int64) -> AvailableReactions.Reaction {
            let file = file(id)
            return .init(isEnabled: true, isPremium: false, value: .builtin(emoji), title: emoji, staticIcon: file,
                         appearAnimation: file, selectAnimation: file, activateAnimation: file, effectAnimation: file,
                         aroundAnimation: nil, centerAnimation: nil)
        }
        let available = AvailableReactions(hash: 0, reactions: [builtin("b", 2), builtin("a", 1), builtin("z", 26), builtin("b", 3)])
        var requested: [[Int64]] = []
        var loaded: [Int64] = []
        var availableRequests = 0
        let resolve: ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError> = { ids in
            requested.append(ids)
            return .single([777: file(7), 8: file(80)])
        }
        let list: [MessageReaction.Reaction] = [.builtin("a"), .builtin("b"), .builtin("a"), .custom(7), .custom(8), .custom(7), .stars]
        let signals = storyReactionPreloadSignals(list, available: { availableRequests += 1; return .single(available) }, resolve: resolve,
                                                  preload: { file in loaded.append(file.fileId.id); return .complete() })
        let disposable = combineLatest(signals).start()
        disposable.dispose()
        XCTAssertEqual(availableRequests, 1)
        XCTAssertEqual(requested, [[7, 8]])
        XCTAssertEqual(loaded, [2, 1, 3, 7])
        XCTAssertTrue(storyReactionPreloadSignals([.stars], available: { availableRequests += 1; return .single(nil) },
                                                  resolve: resolve, preload: { _ in .complete() }).isEmpty)
        XCTAssertEqual(availableRequests, 1)
        XCTAssertEqual(requested, [[7, 8]])
    }
}
