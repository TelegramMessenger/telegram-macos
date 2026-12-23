import LoomUI; import Colors; import AppKit
import XCTest
import ColorPalette
import LoomCore
import Postbox
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import ChatHistoryModel
@testable import PeerMediaUI

final class PeerMediaHistorySupportTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))

    private func index(_ id: Int32, timestamp: Int32 = 1_700_000_000) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp + id)
    }

    private func mediaElement(_ screen: String, id: String, data: Value) throws -> Element {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "peermedia." + screen, withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url))
        let environment = DefaultEnvironment(strings: ["VoiceOver.Common.Video": "Video", "VoiceOver.Common.Photo": "Photo"])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["data": data, "width": 368], lazy: false, trust: .app)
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

    func testNewerAtTopSnapsToUpperBoundUnlessHoleOrAlreadyAtTop() {
        let anchor = index(10)
        let current = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)

        let jumped = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: false,
            anchorIndex: .message(anchor),
            currentLocation: current,
            anchorMessageIndex: { XCTFail("Should not inspect visible anchor when snapping to upperBound"); return nil }
        )
        XCTAssertEqual(jumped, ChatHistoryLocation.Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .lower))

        let blockedByHole = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: true,
            anchorIndex: .message(anchor),
            currentLocation: current,
            anchorMessageIndex: { anchor }
        )
        XCTAssertNil(blockedByHole)

        let alreadyTop = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: current,
            anchorMessageIndex: { anchor }
        )
        XCTAssertNil(alreadyTop)
    }

    func testOlderAndNewerAnchorPagingAndDuplicateLocationGuard() {
        let earlier = index(5)
        let anchor = index(20)
        let initial = PeerMediaHistorySupport.latestLocation

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: nil,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        ))

        let older = PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        )
        let expected = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)
        XCTAssertEqual(older, expected)

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: expected,
            anchorMessageIndex: { anchor }
        ))

        let newerWithLater = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: index(30),
            earlierId: nil,
            holeLater: false,
            anchorIndex: .message(earlier),
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        )
        XCTAssertEqual(newerWithLater, expected)

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { nil }
        ))
    }

    func testSelectedPollOptionsReturnsOnlySelectedIdentifiers() {
        let optA = Data([1])
        let optB = Data([2])
        let optC = Data([3])
        let poll = TelegramMediaPoll(
            pollId: MediaId(namespace: 0, id: 7),
            publicity: .anonymous,
            kind: .poll(multipleAnswers: true),
            text: "Question",
            textEntities: [],
            options: [
                TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: optA, date: nil, addedBy: nil),
                TelegramMediaPollOption(text: "B", entities: [], opaqueIdentifier: optB, date: nil, addedBy: nil),
                TelegramMediaPollOption(text: "C", entities: [], opaqueIdentifier: optC, date: nil, addedBy: nil),
            ],
            correctAnswers: nil,
            results: TelegramMediaPollResults(
                voters: [
                    TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: optA, count: 1, isCorrect: false),
                    TelegramMediaPollOptionVoters(selected: false, opaqueIdentifier: optB, count: 2, isCorrect: false),
                    TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: optC, count: 3, isCorrect: false),
                ],
                totalVoters: 6,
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
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: poll), Set([optA, optC]))

        let emptyPoll = TelegramMediaPoll(
            pollId: MediaId(namespace: 0, id: 8),
            publicity: .anonymous,
            kind: .poll(multipleAnswers: false),
            text: "Empty",
            textEntities: [],
            options: [],
            correctAnswers: nil,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
            isClosed: false,
            deadlineTimeout: nil,
            deadlineDate: nil,
            pollHash: 0
        )
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: emptyPoll), Set())
    }

    func testPhotosLibraryNewerAtTopSnapsToUpperBoundLocation() {
        let anchor = index(10)
        let current = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 80, side: .lower)

        let jumped = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: false,
            anchorIndex: .message(anchor),
            currentLocation: current,
            count: 80,
            side: .lower,
            anchorMessageIndex: { anchor }
        )
        XCTAssertEqual(jumped, .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 80, side: .lower))
        if let jumped {
            XCTAssertTrue(PeerMediaHistorySupport.isLocationAtUpperBound(jumped))
            let repeated = PeerMediaHistorySupport.nextLocation(
                direction: .newer,
                laterId: nil,
                earlierId: index(1),
                holeLater: false,
                anchorIndex: .message(anchor),
                currentLocation: jumped,
                count: 80,
                side: .lower,
                anchorMessageIndex: { anchor }
            )
            XCTAssertNil(repeated)
        }
    }

    func testInstantVideoLayerDeclaresPlaysMedia() {
        let layer = PeerMediaInstantVideoLayer(path: "/nonexistent/video.mp4")
        XCTAssertTrue(layer.playsMedia); XCTAssertEqual(layer.layer.cornerRadius, 20); XCTAssertTrue(layer.layer.masksToBounds)
        XCTAssertEqual(layer.layer.sublayers?.count, 1)
        layer.setPlayable(false); XCTAssertFalse(layer.isPlayingRequested)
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
        let pixel: NSImage = {
            let image = NSImage(size: NSSize(width: 2, height: 2))
            image.lockFocus()
            PlatformColor.white.nsColor.setFill()
            NSRect(x: 0, y: 0, width: 2, height: 2).fill()
            image.unlockFocus()
            return image
        }()
        var cgRect = CGRect(x: 0, y: 0, width: 2, height: 2)
        _ = try XCTUnwrap(pixel.cgImage(forProposedRect: &cgRect, context: nil, hints: nil))
        var installedTheme: TelegramPresentationTheme?
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(pixel) },
            icons: { palette, bubbled in generateIcons(from: palette, bubbled: bubbled) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { installedTheme ?? theme }
        ))
        let testTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init())
        installedTheme = testTheme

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

        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 101)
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
