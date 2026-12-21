import LoomCore
import SwiftSignalKit
import XCTest
@testable import StoriesUI

final class StoryMediaActionsTests: XCTestCase {
    func testStoryPanelsReflectSelectionAndAlbumOrder() {
        let panel = StoryMediaInput.panelRecord(selection: [3, 1], archived: false, onStage: true, access: true, selectedCollection: 9, itemCount: 5, pinnedIds: [1], pinLimit: 3, isChannel: false, ink: nil, tint: nil)
        guard case let .record(fields) = panel else { return XCTFail() }
        XCTAssertEqual(fields["selection"], [3, 1])
        XCTAssertEqual(fields["pinnedIds"], [1])
        XCTAssertEqual(fields["selectedCollection"], 9)
        let albums = StoryMediaInput.albumsRecord(collections: [.all(selected: false), .album(id: 9, title: "Trips", selected: true)], access: true, albumsLimit: 16, hasAddress: true, ink: nil)
        guard case let .record(data) = albums else { return XCTFail() }
        XCTAssertEqual(data["collections"], [
            ["id": -1, "kind": "all", "title": "", "selected": false],
            ["id": 9, "kind": "album", "title": "Trips", "selected": true],
        ])
        XCTAssertEqual(StoryMediaInput.barRecord(selecting: true, archived: false, itemCount: nil), ["selecting": true, "archived": false, "itemCount": .null])
    }

    func testStoryMutationRejectsReentryAndAllowsRetryAfterCancellation() {
        let mutation = StoryMutation()
        var starts = 0
        var completions = 0
        func request(_ signal: Signal<Never, NoError>) {
            mutation.run(signal, progress: { signal in
                starts += 1
                return signal
            }, failed: { XCTFail("Unexpected failure") }) { id in
                XCTAssertTrue(mutation.isCurrent(id))
                completions += 1
                request(.complete())
            }
        }
        request(.never())
        request(.complete())
        mutation.suspend { request(.complete()) }
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(completions, 0)
        mutation.resume()
        request(.complete())
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(mutation.canStart)
        mutation.dispose()
    }

    func testValueRequestsPublishBeforeCompletionAndRespectCancellation() {
        let mutation = StoryMutation()
        let pending = Promise<Int>()
        var results: [String] = []
        func run(_ signal: Signal<Int, NoError>) {
            mutation.runRequest(signal, progress: { $0 }, next: { value in
                results.append("value \(value)")
                run(.single(99))
            }, failed: { XCTFail("Unexpected failure") }, completed: { _ in results.append("complete") })
        }
        run(pending.get())
        mutation.suspend()
        pending.set(.single(10))
        XCTAssertEqual(results, [])
        mutation.resume()
        run(.single(20))
        XCTAssertEqual(results, ["value 20", "complete"])
    }
}
