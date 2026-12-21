import AppKit
import Strings
@testable import LoomAppKit
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import StoriesUI

private final class TestKeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

final class StoryViewerWiringTests: XCTestCase {
    private final class Owner: NSObject {}

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        StoriesTestTheme.install()
    }

    private func makeWindow() -> TestKeyWindow {
        let window = TestKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func send(_ key: KeyboardKey, to window: TestKeyWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: key.rawValue
        ))
        if event.window == nil {
            _ = window.routeKeyDown(event, isKeyWindow: { window.isKeyWindow })
        } else {
            window.sendEvent(event)
        }
    }

    func testUnmodifiedArrowAndDeleteHandlersAllowModalAllHandlersFirst() throws {
        let window = makeWindow()
        let owner = Owner()
        let overlayOwner = Owner()
        var viewerHits: [KeyboardKey] = []
        var overlayHits: [KeyboardKey] = []

        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            window.set(handler: { _ in
                viewerHits.append(key)
                return .invoked
            }, with: owner, for: key, priority: .modal)
        }

        window.set(handler: { event in
            if let key = KeyboardKey(rawValue: event.keyCode) {
                overlayHits.append(key)
            }
            return .invoked
        }, with: overlayOwner, for: .All, priority: .modal)

        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }

        XCTAssertEqual(overlayHits, [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete])
        XCTAssertEqual(viewerHits, [])

        window.removeAllHandlers(for: overlayOwner)
        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }
        XCTAssertEqual(viewerHits, [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete])

        window.removeAllHandlers(for: owner)
        window.close()
    }

    func testExplicitEmptyModifiersWouldBlockModalAllHandlers() throws {
        let window = makeWindow()
        let owner = Owner()
        let overlayOwner = Owner()
        var overlayHit = false

        window.set(handler: { _ in .invoked }, with: owner, for: .DownArrow, priority: .modal, modifierFlags: [])
        window.set(handler: { _ in
            overlayHit = true
            return .invoked
        }, with: overlayOwner, for: .All, priority: .modal)

        try send(.DownArrow, to: window)
        XCTAssertFalse(overlayHit)

        window.removeAllHandlers(for: owner)
        window.removeAllHandlers(for: overlayOwner)
        window.close()
    }

    func testStoryInteractionReplyValidityAndPauseInvariants() {
        let interaction = StoryInteraction(presentation: .init(isMuted: false))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(101))
        interaction.update(animated: false) { current in
            current.windowIsKey = true
            current.entryId = peerId
            current.focusedStoryId = StoryId(peerId: peerId, id: 1)
        }
        XCTAssertFalse(interaction.presentation.isPaused)

        let validity = interaction.captureReplyValidity()
        let oneShot = interaction.captureReplyAction()
        XCTAssertTrue(validity())
        XCTAssertTrue(oneShot())
        XCTAssertFalse(oneShot())

        interaction.update(animated: false) { current in
            current.focusedStoryId = StoryId(peerId: peerId, id: 2)
        }
        XCTAssertFalse(validity())

        interaction.update(animated: false) { current in
            current.lock = true
        }
        XCTAssertTrue(interaction.presentation.isPaused)
        XCTAssertTrue(interaction.presentation.inTransition)

        interaction.update(animated: false) { current in
            current.lock = false
        }
        XCTAssertFalse(interaction.presentation.isPaused)
    }

    func testKeyBindingsTableUsesNilModifiersForArrowsAndDeleteAndRoutesUnderModalAllOverlay() throws {
        let unmodified: Set<KeyboardKey> = [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete]
        for binding in StoryViewerLoomLibrary.keyBindings where unmodified.contains(binding.key) {
            XCTAssertNil(binding.modifiers, "Key \(binding.name) must use nil modifiers so modal .All handlers run first")
        }
        let window = makeWindow()
        let owner = Owner()
        let overlayOwner = Owner()
        var viewerHits: [String] = []
        var overlayHits: [KeyboardKey] = []

        for binding in StoryViewerLoomLibrary.keyBindings {
            window.set(handler: { _ in
                viewerHits.append(binding.name)
                return .invoked
            }, with: owner, for: binding.key, priority: .modal, modifierFlags: binding.modifiers)
        }
        window.set(handler: { event in
            if let key = KeyboardKey(rawValue: event.keyCode) { overlayHits.append(key) }
            return .invoked
        }, with: overlayOwner, for: .All, priority: .modal)

        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }
        XCTAssertEqual(overlayHits, [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete])
        XCTAssertEqual(viewerHits, [])

        window.removeAllHandlers(for: overlayOwner)
        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }
        XCTAssertEqual(viewerHits, ["left", "right", "up", "down", "delete"])

        window.removeAllHandlers(for: owner)
        window.close()
    }

    func testMediaTooltipFactsAndSaveableMediaHelpers() {
        let resource = LocalFileMediaResource(fileId: 1)
        let image = TelegramMediaImage(
            imageId: MediaId(namespace: 0, id: 1),
            representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let video = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 2), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let gif = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 3), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 2, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .Animated], alternativeRepresentations: [])
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 4), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        let audio = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 5), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [.Audio(isVoice: false, duration: 10, title: "Song", performer: "Artist", waveform: nil)], alternativeRepresentations: [])

        func facts(_ medias: [Media]) -> [String: Value] {
            guard case let .record(fields) = StoryViewerLoomLibrary.mediaFacts(medias) else { return [:] }
            return fields.dictionary
        }
        let none: [String: Value] = ["count": .int(0), "image": .bool(false), "sticker": .bool(false), "video": .bool(false), "animated": .bool(false), "music": .bool(false)]
        XCTAssertEqual(facts([]), none)
        XCTAssertEqual(facts([image, video]), none.merging(["count": .int(2), "image": .bool(true)]) { $1 })
        XCTAssertEqual(facts([image]), none.merging(["count": .int(1), "image": .bool(true)]) { $1 })
        XCTAssertEqual(facts([video]), none.merging(["count": .int(1), "video": .bool(true)]) { $1 })
        XCTAssertEqual(facts([gif]), none.merging(["count": .int(1), "video": .bool(true), "animated": .bool(true)]) { $1 })
        XCTAssertEqual(facts([sticker]), none.merging(["count": .int(1), "sticker": .bool(true)]) { $1 })
        XCTAssertEqual(facts([audio]), none.merging(["count": .int(1), "music": .bool(true)]) { $1 })

        let ownImageStory = EngineStoryItem(id: 1, timestamp: 1_700_000_000, expirationTimestamp: 1_700_086_400, media: EngineMedia(image), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: true, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil)
        let savedOwn = StoryViewerLoomLibrary.saveableMediaFile(for: ownImageStory, isOwn: true)
        let savedOther = StoryViewerLoomLibrary.saveableMediaFile(for: ownImageStory, isOwn: false)
        XCTAssertTrue(savedOwn?.fileName?.hasPrefix("My Story ") == true)
        XCTAssertTrue(savedOther?.fileName?.hasPrefix("Story ") == true)

        let videoStory = EngineStoryItem(id: 2, timestamp: 1_700_000_000, expirationTimestamp: 1_700_086_400, media: EngineMedia(video), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil)
        XCTAssertEqual(StoryViewerLoomLibrary.saveableMediaFile(for: videoStory, isOwn: false)?.fileId, video.fileId)
    }
}
