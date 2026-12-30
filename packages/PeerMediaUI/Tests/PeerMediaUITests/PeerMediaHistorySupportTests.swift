import LoomUI
import XCTest
import ColorPalette
import LoomCore
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import ChatHistoryModel
@testable import PeerMediaUI

final class PeerMediaHistorySupportTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))

    private func index(_ id: Int32, timestamp: Int32 = 1_700_000_000) -> EngineMessage.Index {
        EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp + id)
    }

    private func mediaElement(_ screen: String, id: String, data: Value) throws -> Element {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "peermedia." + screen, withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url))
        let environment = DefaultEnvironment(strings: ["VoiceOver.Common.Video": "Video", "VoiceOver.Common.Photo": "Photo"])
        let runtime = LoomRustSession(document: document, environment: environment, initialState: ["data": data, "width": 368], lazy: false, trust: .app)
        _ = runtime.flush()
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match, id)
    }

    func testPhotoAndFileAccessibilityUsesTheMessageIdentity() throws {
        let video: Value = ["id": "clip", "month": 1, "timestamp": 100, "seconds": 12, "video": true]
        let tile = try mediaElement("photos", id: "clip", data: ["ready": true, "items": [video]])
        XCTAssertEqual(tile.style.accessibilityRole, "button")
        XCTAssertEqual(tile.style.accessibilityLabel, "Video")
        XCTAssertNotNil(tile.style.onTap)
        let photo: Value = ["id": "picture", "month": 1, "timestamp": 100, "image": true]
        let selected = try mediaElement("photos", id: "picture", data: ["ready": true, "items": [photo], "selected": ["picture": true]])
        XCTAssertEqual(selected.style.accessibilityRole, "checkBox")
        XCTAssertEqual(selected.style.accessibilityLabel, "Photo")
        XCTAssertEqual(selected.style.accessibilityValue, true)
        let file: Value = ["id": "report", "kind": "file", "title": "Report.pdf", "status": "remote", "postedAt": 100]
        let row = try mediaElement("list", id: "report", data: ["ready": true, "rows": [file]])
        XCTAssertEqual(row.style.accessibilityRole, "button")
        XCTAssertEqual(row.style.accessibilityLabel, "Report.pdf")
        XCTAssertNotNil(row.style.onAccessibilityPress)
    }

    private func nextLocation(
        _ direction: PeerMediaHistoryDirection,
        from location: ChatHistoryLocation,
        at position: EngineMessageHistoryAnchorIndex = .upperBound,
        earlier: EngineMessage.Index? = nil,
        later: EngineMessage.Index? = nil,
        hole: Bool = false,
        visible: () -> EngineMessage.Index?
    ) -> ChatHistoryLocation? {
        PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: later,
            earlierId: earlier,
            holeLater: hole,
            anchorIndex: position,
            currentLocation: location,
            anchorMessageIndex: visible
        )
    }

    func testNewerAtTopSnapsToUpperBoundUnlessHoleOrAlreadyAtTop() {
        let anchor = index(10)
        let current = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)

        let jumped = nextLocation(.newer, from: current, at: .message(anchor), earlier: index(1)) {
            XCTFail("Should not inspect visible anchor when snapping to upperBound")
            return nil
        }
        XCTAssertEqual(jumped, ChatHistoryLocation.Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .lower))
        XCTAssertNil(nextLocation(.newer, from: current, at: .message(anchor), earlier: index(1), hole: true) { anchor })
        XCTAssertNil(nextLocation(.newer, from: current, earlier: index(1)) { anchor })
    }

    func testOlderAndNewerAnchorPagingAndDuplicateLocationGuard() {
        let earlier = index(5)
        let anchor = index(20)
        let initial = PeerMediaHistorySupport.latestLocation

        XCTAssertNil(nextLocation(.older, from: initial) { anchor })
        let expected = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)
        XCTAssertEqual(nextLocation(.older, from: initial, earlier: earlier) { anchor }, expected)
        XCTAssertNil(nextLocation(.older, from: expected, earlier: earlier) { anchor })

        let newerWithLater = nextLocation(.newer, from: initial, at: .message(earlier), later: index(30)) { anchor }
        XCTAssertEqual(newerWithLater, expected)

        XCTAssertNil(nextLocation(.older, from: initial, earlier: earlier) { nil })
    }

    func testSelectedPollOptionsReturnsOnlySelectedIdentifiers() {
        let optA = Data([1])
        let optB = Data([2])
        let optC = Data([3])

        func makePoll(id: Int64, text: String, multipleAnswers: Bool,
                      answers: [(text: String, identifier: Data, selected: Bool, count: Int32)],
                      totalVoters: Int32?) -> TelegramMediaPoll {
            TelegramMediaPoll(
                pollId: EngineMedia.Id(namespace: 0, id: id),
                publicity: .anonymous,
                kind: .poll(multipleAnswers: multipleAnswers),
                text: text,
                textEntities: [],
                options: answers.map { answer in
                    TelegramMediaPollOption(text: answer.text, entities: [], opaqueIdentifier: answer.identifier, date: nil, addedBy: nil)
                },
                correctAnswers: nil,
                results: TelegramMediaPollResults(
                    voters: answers.isEmpty ? nil : answers.map { answer in
                        TelegramMediaPollOptionVoters(selected: answer.selected, opaqueIdentifier: answer.identifier, count: answer.count, isCorrect: false)
                    },
                    totalVoters: totalVoters,
                    recentVoters: [],
                    solution: nil,
                    hasUnseenVotes: nil,
                    canViewStats: false
                ),
                isClosed: false,
                deadlineTimeout: nil,
                deadlineDate: nil,
                pollHash: 0
            )
        }

        let poll = makePoll(id: 7, text: "Question", multipleAnswers: true, answers: [
            ("A", optA, true, 1),
            ("B", optB, false, 2),
            ("C", optC, true, 3),
        ], totalVoters: 6)
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: poll), Set([optA, optC]))

        let emptyPoll = makePoll(id: 8, text: "Empty", multipleAnswers: false, answers: [], totalVoters: nil)
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: emptyPoll), Set())
    }

    func testPhotosLibraryNewerAtTopSnapsToUpperBoundLocation() {
        let anchor = index(10)
        let current = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 80, side: .lower)

        func newer(from location: ChatHistoryLocation) -> ChatHistoryLocation? {
            PeerMediaHistorySupport.nextLocation(
                direction: .newer,
                laterId: nil,
                earlierId: index(1),
                holeLater: false,
                anchorIndex: .message(anchor),
                currentLocation: location,
                count: 80,
                side: .lower,
                anchorMessageIndex: { anchor }
            )
        }

        let jumped = newer(from: current)
        XCTAssertEqual(jumped, .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 80, side: .lower))
        if let jumped {
            XCTAssertTrue(PeerMediaHistorySupport.isLocationAtUpperBound(jumped))
            XCTAssertNil(newer(from: jumped))
        }
    }

    func testRowResourceStateDeduplicatesUnchangedEmissions() {
        var state = PeerMediaRowResourceState()
        XCTAssertTrue(state.apply(status: .Fetching(isActive: true, progress: 0.25), complete: false, videoPath: nil))
        XCTAssertFalse(state.apply(status: .Fetching(isActive: true, progress: 0.25), complete: false, videoPath: nil))
        XCTAssertTrue(state.apply(status: .Fetching(isActive: true, progress: 0.5), complete: false, videoPath: nil))
        XCTAssertTrue(state.apply(status: .Local, complete: true, videoPath: "/tmp/video.mp4"))
        XCTAssertFalse(state.apply(status: .Local, complete: true, videoPath: "/tmp/video.mp4"))
        XCTAssertTrue(state.apply(status: .Local, complete: true, videoPath: nil))
    }

    func testChromeCacheRetainsIconsAcrossSteadyPublishesAndRebuildsOnThemeOrScaleChange() throws {
        let testTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init())

        var cache = PeerMediaListChromeCache()
        var artwork = PeerMediaListPresentation.ArtworkChanges<LoomMediaImages.Item>()

        artwork.begin()
        let first = cache.prepare(theme: testTheme, profile: nil, tags: .file, scale: 2.0, artwork: &artwork)
        let firstRemoved = artwork.finish()
        XCTAssertTrue(first.changed)
        XCTAssertEqual(first.revision, 1)
        let icons = ["empty", "search", "selected", "unselected"]
        XCTAssertEqual(artwork.updates.keys.sorted(), icons.map { "peerMedia_1_\($0)" })
        XCTAssertTrue(firstRemoved.isEmpty)
        XCTAssertEqual(first.baseRecord["kind"], Value.string("file"))
        XCTAssertEqual(first.baseRecord["emptyIcon"], Value.string(LoomMediaImages.name("peerMedia_1_empty")))

        artwork.begin()
        let second = cache.prepare(theme: testTheme, profile: nil, tags: .file, scale: 2.0, artwork: &artwork)
        let secondRemoved = artwork.finish()
        XCTAssertFalse(second.changed)
        XCTAssertEqual(second.revision, 1)
        XCTAssertTrue(artwork.updates.isEmpty)
        XCTAssertTrue(secondRemoved.isEmpty)
        XCTAssertEqual(second.baseRecord, first.baseRecord)

        artwork.begin()
        let scaled = cache.prepare(theme: testTheme, profile: nil, tags: .file, scale: 1.0, artwork: &artwork)
        let scaledRemoved = artwork.finish()
        XCTAssertTrue(scaled.changed)
        XCTAssertEqual(scaled.revision, 2)
        XCTAssertEqual(artwork.updates.keys.sorted(), icons.map { "peerMedia_2_\($0)" })
        XCTAssertEqual(scaledRemoved.sorted(), icons.map { "peerMedia_1_\($0)" })
        XCTAssertEqual(scaled.baseRecord["emptyIcon"], Value.string(LoomMediaImages.name("peerMedia_2_empty")))

        let messageId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 101)
        let timestamp: Int32 = 1_700_000_000
        let dateRow1 = cache.dateRow(id: messageId, timestamp: timestamp)
        let dateRow2 = cache.dateRow(id: messageId, timestamp: timestamp)
        XCTAssertEqual(dateRow1, dateRow2)
        XCTAssertEqual(dateRow1, .record([
            "id": .string("date_" + LoomMediaImages.key(messageId)),
            "kind": .string("date"),
            "timestamp": .int(Int(timestamp)),
        ]))
        XCTAssertNotEqual(cache.dateRow(id: messageId, timestamp: timestamp + 86400), dateRow1)
    }
}
