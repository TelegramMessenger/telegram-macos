import Foundation
import LoomCore
import XCTest
@testable import PreviewSenderRules

final class PreviewSenderStateTests: XCTestCase {
    private let first = URL(fileURLWithPath: "/tmp/a.jpg"), second = URL(fileURLWithPath: "/tmp/b.jpg"), third = URL(fileURLWithPath: "/tmp/c.jpg")

    func testSpoilersOfSingleFilesOutliveTheCommonOne() {
        var state = PreviewSenderSendingState(mode: .media)
        state.setSpoilers(true)
        state.setSpoiler(false, for: first)
        XCTAssertEqual([first, second].map(state.isSpoiler), [false, true])
        state.setSpoilers(false)
        XCTAssertEqual([first, second].map(state.isSpoiler), [false, false])
    }

    func testAReplacedFileKeepsItsSpoilerAndARemovedOneLosesIt() {
        var state = PreviewSenderSendingState(mode: .media)
        state.setSpoiler(true, for: first)
        state.setSpoiler(true, for: second)
        state.moveSpoiler(from: first, to: third)
        state.keepSpoilers(of: [first, third])
        XCTAssertEqual([first, second, third].map(state.isSpoiler), [false, false, true])
    }

    func testOnlyFreeMediaHasSpoilers() {
        var state = PreviewSenderSendingState(mode: .media)
        state.setSpoilers(true)
        state.mode = .file
        XCTAssertFalse(state.takesSpoilers || state.isSpoiler(first))
        state.mode = .media
        XCTAssertTrue(state.isSpoiler(first))
        state.setPrice(100)
        XCTAssertFalse(state.takesSpoilers || state.isSpoiler(first))
        state.setPrice(nil)
        XCTAssertTrue(state.takesSpoilers)
        XCTAssertFalse(state.isSpoiler(first))
    }

    func testOnlyFilesOfOneSortMakeAnAlbum() {
        let albums: [([PreviewSenderAttachmentKind], Bool)] = [([], false), ([.media], true), ([.media, .media], true), ([.media, .sticker], false), ([.music, .music], true),
                                                               ([.music, .media], false), ([.media, .alone], false), ([.music, .alone], false), ([.alone], false), ([.sticker], false)]
        for (kinds, expected) in albums { XCTAssertEqual(PreviewSenderAttachmentKind.canCollage(kinds), expected, "\(kinds)") }
    }

    func testTheRecordCarriesRowsAndLeavesOutWhatIsMissing() {
        var facts = PreviewSenderFacts(), snapshot = PreviewSenderSnapshot(PreviewSenderSendingState(mode: .media, isCollage: true))
        (facts.kind, facts.width, facts.pixelWidth) = ("photo", 320, 1280)
        snapshot.rows = [PreviewSenderRow("group_0", albumHeight: 180, photoSide: 4000), PreviewSenderRow("a", facts, canHaveCaption: true)]
        snapshot.spoilerAttachments = [.init(id: "a", isHidden: true)]
        guard case let .record(fields) = snapshot.value, case let .list(rows)? = fields["rows"], case let .record(photo)? = rows.last, case let .record(attachment)? = photo["attachment"] else { return XCTFail() }
        XCTAssertEqual(fields["mode"], "media")
        XCTAssertEqual(fields["isCollage"], true)
        XCTAssertNil(fields["payAmount"])
        XCTAssertEqual(fields["spoilerAttachments"], [["id": "a", "spoiler": true]])
        XCTAssertEqual(rows.first, ["id": "group_0", "key": "group_0", "height": 180.0, "album": true, "canHaveCaption": false, "photoSide": 4000])
        XCTAssertEqual(photo["canHaveCaption"], true)
        XCTAssertEqual(attachment["width"], 320.0)
        XCTAssertEqual(attachment["pixelWidth"], 1280)
        XCTAssertNil(attachment["pixelHeight"])
        XCTAssertEqual(attachment["deletable"], false)
    }

    func testAttachmentEditsStateMachineAndInvalidation() throws {
        let edits = PreviewSenderAttachmentEdits()
        let urlA = URL(fileURLWithPath: "/tmp/a.jpg")
        let urlB = URL(fileURLWithPath: "/tmp/b.jpg")
        edits.update([urlA, urlB])
        let key = edits.key(urlA)
        let first = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(first.isActive)
        XCTAssertFalse(first.startRendering())
        XCTAssertFalse(first.isActive)
        XCTAssertFalse(first.commit())
        let second = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(second.commit())
        XCTAssertFalse(second.commit())
        XCTAssertTrue(second.startRendering())
        XCTAssertTrue(second.retryEditing())
        XCTAssertTrue(second.apply())
        XCTAssertFalse(second.apply())
        XCTAssertFalse(second.isActive)
        let third = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        let fourth = try XCTUnwrap(edits.begin(for: urlB, urls: [urlA, urlB]))
        XCTAssertFalse(third.isActive)
        XCTAssertFalse(third.cancel())
        XCTAssertTrue(fourth.cancel())
        XCTAssertFalse(fourth.cancel())
        XCTAssertEqual(key, edits.key(urlA))
        let removed = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        edits.update([urlB])
        XCTAssertFalse(removed.isActive)
        XCTAssertFalse(removed.apply())
        edits.update([urlB, urlA])
        XCTAssertNotEqual(key, edits.key(urlA))
        edits.close()
        XCTAssertNil(edits.begin(for: urlB, urls: [urlB]))
    }

    func testPendingActionsCaptureInvalidateAndClose() {
        let actions = PreviewSenderPendingActions()
        let first = actions.capture()
        XCTAssertTrue(first())
        XCTAssertFalse(first())

        let tokenA = actions.captureToken()
        XCTAssertTrue(tokenA.isCurrent)
        let tokenB = actions.captureToken()
        XCTAssertFalse(tokenA.isCurrent)
        XCTAssertFalse(tokenA.take())
        XCTAssertTrue(tokenB.isCurrent)

        actions.invalidate()
        XCTAssertFalse(tokenB.isCurrent)
        XCTAssertFalse(tokenB.take())

        let tokenC = actions.captureToken()
        actions.close()
        XCTAssertTrue(actions.isClosed)
        XCTAssertFalse(tokenC.isCurrent)
        XCTAssertFalse(tokenC.take())
    }
}
