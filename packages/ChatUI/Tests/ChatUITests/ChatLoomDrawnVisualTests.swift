import AppKit
import AVFoundation
import XCTest
import LoomCore
import LoomCompiler
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TGUIKit
import LoomUI
@testable import ChatUI

final class ChatLoomDrawnVisualTests: XCTestCase {
    func testStatusMapsToTheLegacyRadialProgressStates() {
        XCTAssertNil(ChatLoomVisualBubble.progress(nil))
        XCTAssertNil(ChatLoomVisualBubble.progress(.Local))
        XCTAssertEqual(ChatLoomVisualBubble.progress(.Remote(progress: 0.3)), .init(state: "remote", value: 0))
        XCTAssertEqual(ChatLoomVisualBubble.progress(.Fetching(isActive: true, progress: 0.25)), .init(state: "fetching", value: 0.25))
        XCTAssertEqual(ChatLoomVisualBubble.progress(.Paused(progress: 0.5)), .init(state: "fetching", value: 0.5))
        XCTAssertEqual(ChatLoomVisualBubble.progress(.Fetching(isActive: true, progress: 1), sentGrouped: true), .init(state: "success", value: 1))
        XCTAssertEqual(ChatLoomVisualBubble.progress(.Fetching(isActive: true, progress: 1), sentGrouped: false), .init(state: "fetching", value: 1))
    }

    func testVideoAndAlbumStatusFollowTheLegacyProgressRules() {
        typealias Status = ChatLoomVisualBubble.Status
        XCTAssertEqual(ChatLoomVisualBubble.progress(Status(.Local), isVideo: true, grouped: false, sentGrouped: false), .init(state: "play", value: 0))
        XCTAssertNil(ChatLoomVisualBubble.progress(Status(.Local), isVideo: false, grouped: false, sentGrouped: false))
        XCTAssertEqual(ChatLoomVisualBubble.progress(Status(.Local, .Fetching(isActive: true, progress: 0.5)), isVideo: true, grouped: true, sentGrouped: false),
                       .init(state: "fetching", value: 0.5))
        XCTAssertEqual(ChatLoomVisualBubble.progress(Status(.Local, .Fetching(isActive: true, progress: 0.5)), isVideo: true, grouped: false, sentGrouped: false),
                       .init(state: "play", value: 0))
        XCTAssertEqual(ChatLoomVisualBubble.progress(Status(.Remote(progress: 0), .Remote(progress: 0)), isVideo: true, grouped: false, sentGrouped: false),
                       .init(state: "remote", value: 0))
    }

    func testStatusPhasesSeparateStateChangesFromProgressTicks() {
        XCTAssertEqual(ChatLoomVisualStore.phase(nil), 0)
        XCTAssertEqual(ChatLoomVisualStore.phase(.Fetching(isActive: true, progress: 0.1)), ChatLoomVisualStore.phase(.Fetching(isActive: false, progress: 0.9)))
        XCTAssertNotEqual(ChatLoomVisualStore.phase(.Local), ChatLoomVisualStore.phase(.Remote(progress: 0)))
        XCTAssertNotEqual(ChatLoomVisualStore.phase(.Paused(progress: 0.2)), ChatLoomVisualStore.phase(.Fetching(isActive: true, progress: 0.2)))
    }

    func testVideoProgressPublishesLatestValuesTogether() {
        let owner = ChatLoomDrawnRows(textOffset: 0)
        let firstRow = NSObject()
        let secondRow = NSObject()
        owner.begin(firstRow, key: 1, revision: 1, palette: 0, candidate: .hosted)
        owner.begin(secondRow, key: 2, revision: 1, palette: 0, candidate: .hosted)
        let store = owner.visual

        func status(_ progress: Float) -> ChatLoomVisualBubble.Status {
            .init(.Local, .Fetching(isActive: true, progress: progress))
        }

        let first = ValuePromise(status(0.1))
        let second = ValuePromise(status(0.2))
        XCTAssertEqual(store.watch("first", key: 1, updatesVideoProgress: true, status: first.get(), fetches: []), status(0.1))
        XCTAssertEqual(store.watch("second", key: 2, updatesVideoProgress: true, status: second.get(), fetches: []), status(0.2))

        let refreshed = expectation(description: "one refresh for both video rows")
        store.attach { [weak store] keys in
            XCTAssertEqual(keys, [1, 2])
            XCTAssertEqual(store?.status("first"), status(0.4))
            XCTAssertEqual(store?.status("second"), status(0.6))
            refreshed.fulfill()
        }
        first.set(status(0.3))
        first.set(status(0.4))
        second.set(status(0.5))
        second.set(status(0.6))
        wait(for: [refreshed], timeout: 1)
    }

    func testCountdownPieMatchesTimableProgressGeometry() {
        let live = ChatLoomVisualBubble.Countdown(frame: CGRect(x: 0, y: 0, width: 25, height: 25), background: .clear, foreground: .white,
                                                  border: 2, fraction: 0.5, duration: 1)
        XCTAssertEqual(live.pie(outer: ChatLoomVisualBubble.liveTimerOuter).diameter, 7.5)
        XCTAssertEqual(live.pie(outer: ChatLoomVisualBubble.liveTimerOuter).offset, 8.75)
        let secret = ChatLoomVisualBubble.Countdown(frame: CGRect(x: 0, y: 0, width: 40, height: 40), background: .black, foreground: .white,
                                                    border: 0, fraction: 1, duration: 1)
        XCTAssertEqual(secret.pie(outer: ChatLoomVisualBubble.secretTimerOuter).diameter, 17)
    }

    func testTimerOriginsResetOnlyForANewItem() {
        let store = ChatLoomVisualStore(owner: nil)
        let first = NSObject()
        let second = NSObject()
        let a = store.timerOrigin(1, item: ObjectIdentifier(first), start: 80)
        let b = store.timerOrigin(1, item: ObjectIdentifier(first), start: 20)
        XCTAssertEqual(a.start, 80)
        XCTAssertEqual(b.start, 80)
        XCTAssertEqual(a.time, b.time)
        XCTAssertEqual(store.timerOrigin(1, item: ObjectIdentifier(second), start: 20).start, 20)
    }

    func testStoreKeepsInteractiveTextsPerRow() {
        let store = ChatLoomVisualStore(owner: nil)
        store.commit(key: 2, regions: [], texts: [])
        XCTAssertEqual(store.texts[2]?.count, 0)
        XCTAssertNil(store.texts[3])
        XCTAssertFalse(store.isPlaying("chatvideo:x"))
    }

    func testVisualBubblesDrawTheSharedChrome() {
        XCTAssertTrue(ChatLoomVisualBubble.usesChrome)
    }

    func testPlayerSourcesBelongToTheStore() {
        let store = ChatLoomVisualStore(owner: nil)
        XCTAssertTrue(ChatLoomVisualStore.hostsLayer(ChatLoomVisualStore.playerPrefix + "missing"))
        XCTAssertTrue(ChatLoomVisualStore.hostsLayer(ChatLoomVisualBubble.livePrefix + "missing"))
        XCTAssertFalse(ChatLoomVisualStore.hostsLayer("chatreactions:1"))
        XCTAssertNil(store.hostedLayer(source: ChatLoomVisualStore.playerPrefix + "missing"))
        XCTAssertNil(store.hostedLayer(source: "chatreactions:1"))
        XCTAssertNil(store.playerStatus(ChatLoomVisualStore.playerPrefix + "missing"))
    }

    func testHistoryPlayersAreHostedLayersAndOtherMediaKeepTheirHost() throws {
        final class Still: LoomHostedLayer {
            let layer = CALayer()
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        }
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer(ChatLoomVisualStore.playerPrefix + "s/1/0"))
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer(ChatLoomVisualBubble.livePrefix + "s/1/0"))
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnAudioLive.prefix + "player:7"))
        XCTAssertFalse(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnAudioLive.prefix + "lottie:7:a:b"))
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnRich.mediaPrefix + "3:wp:live.t"))
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnRich.mediaPrefix + "3:wp:glive.t~1"))
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer("chat-reaction-emoji:chathost:e:42"))
        XCTAssertFalse(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnRich.mediaPrefix + "3:wp:gnode.t~1"))
        XCTAssertFalse(ChatLoomDrawnRows.hostsLayer(ChatLoomDrawnRich.mediaPrefix + "3:wp:node.t"))
        XCTAssertFalse(ChatLoomDrawnRows.hostsLayer("chathistory:4"))
        XCTAssertFalse(ChatLoomDrawnRows.hostsLayer("chatreactions:1"))

        let document = try Document(data: LoomCompiler.compile("""
        VStack {
            Media("chathistory:4").frame(width: 40, height: 40).id("row")
            Media("\(ChatLoomVisualStore.playerPrefix)missing").frame(width: 40, height: 40).id("player")
            Media("emoji:1").frame(width: 40, height: 40).id("emoji")
        }
        """).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 200, height: 200), rendersInitially: false)
        let still = Still()
        view.hostedLayerFilter = { $0.style.image.hasPrefix("emoji:") }
        view.hostedLayers = { $0.style.image.hasPrefix("emoji:") ? still : nil }
        let owner = ChatLoomDrawnRows(textOffset: 0)
        owner.installHostedLayers(on: view)
        owner.installHostedLayers(on: view)
        XCTAssertTrue(view.pacesHostedStartsWhileScrolling)
        let filter = try XCTUnwrap(view.hostedLayerFilter)
        let layers = try XCTUnwrap(view.hostedLayers)
        let row = try XCTUnwrap(view.element(id: "row"))
        let player = try XCTUnwrap(view.element(id: "player"))
        let emoji = try XCTUnwrap(view.element(id: "emoji"))
        XCTAssertFalse(filter(row))
        XCTAssertTrue(filter(player))
        XCTAssertTrue(filter(emoji))
        XCTAssertNil(layers(player))
        XCTAssertTrue(layers(emoji) === still)
    }

    func testPortraitPlaybackKeepsTheSameTopEdgeAcrossLayerOrientations() throws {
        let host = CALayer()
        let surface = MediaPlayerSurface()
        host.addSublayer(surface.layer)
        surface.bounds = CGRect(x: 0, y: 0, width: 108, height: 192)
        let video = try XCTUnwrap(surface.videoLayer)
        for direction: Double in [1, -1] {
            surface.setVideoGeometry(rotationAngle: direction * .pi / 2, aspect: 192.0 / 108)
            for flipped in [false, true] {
                host.isGeometryFlipped = flipped
                surface.updateLayout()
                let edge = CGPoint(x: direction > 0 ? 0 : 108, y: 96)
                let point = video.convert(edge, to: surface.layer)
                XCTAssertEqual(point.y, flipped ? 0 : 192, accuracy: 0.001)
            }
        }
    }

    func testLayerOnlyPlayerSurfaceProtectsItsVideoLayer() throws {
        let surface = MediaPlayerSurface()
        surface.preventsCapture = true
        let video = try XCTUnwrap(surface.layer.sublayers?.first as? AVSampleBufferDisplayLayer)
        if #available(macOS 10.15, *) { XCTAssertTrue(video.preventsCapture) }
        surface.bounds = CGRect(x: 0, y: 0, width: 120, height: 80)
        XCTAssertEqual(surface.layer.frame, surface.bounds)
        XCTAssertEqual(video.bounds.size, CGSize(width: 120, height: 80))
        surface.corners = ImageCorners(radius: 8)
        XCTAssertEqual(surface.layer.cornerRadius, 8)
        XCTAssertTrue(surface.layer.masksToBounds)
        let view = MediaPlayerView()
        view.preventsCapture = true
        view.frame = CGRect(x: 0, y: 0, width: 60, height: 40)
        XCTAssertTrue(view.surface.layer.superlayer === view.layer)
        XCTAssertEqual(view.surface.bounds.size, CGSize(width: 60, height: 40))
        if #available(macOS 10.15, *) { XCTAssertTrue((view.surface.layer.sublayers?.first as? AVSampleBufferDisplayLayer)?.preventsCapture == true) }
    }

    func testAlbumCellFlagsFollowTheLegacyGroupedView() {
        let all: LayoutPositionFlags = [.top, .bottom, .left, .right]
        XCTAssertEqual(ChatLoomVisualBubble.cellFlags(all, isBubbled: false, hasBubble: false, hasCaption: false, hasComments: false,
                                                      invertMedia: false, hasUpsideSomething: false), [])
        XCTAssertEqual(ChatLoomVisualBubble.cellFlags(all, isBubbled: true, hasBubble: false, hasCaption: true, hasComments: false,
                                                      invertMedia: false, hasUpsideSomething: true), all)
        XCTAssertEqual(ChatLoomVisualBubble.cellFlags(all, isBubbled: true, hasBubble: true, hasCaption: true, hasComments: false,
                                                      invertMedia: false, hasUpsideSomething: false), [.top, .left, .right])
        XCTAssertEqual(ChatLoomVisualBubble.cellFlags(all, isBubbled: true, hasBubble: true, hasCaption: true, hasComments: false,
                                                      invertMedia: true, hasUpsideSomething: false), [.bottom, .left, .right])
        XCTAssertEqual(ChatLoomVisualBubble.cellFlags(all, isBubbled: true, hasBubble: true, hasCaption: false, hasComments: true,
                                                      invertMedia: false, hasUpsideSomething: true), [.left, .right])
    }

    func testClipReadsEveryCornerInLegacyOrder() {
        let corners = ImageCorners(topLeft: .Corner(1), topRight: .Corner(2), bottomLeft: .Corner(3), bottomRight: .Corner(4))
        XCTAssertEqual(ChatLoomVisualBubble.clip(corners), [1, 2, 3, 4])
        let media = ImageCorners.chatMedia([.top, .left], bubble: nil, inner: 6)
        XCTAssertEqual(ChatLoomVisualBubble.clip(media), [20, 6, 6, 6])
    }

    func testProgressSitsInTheRoundedCentreOfItsCell() {
        let image = ChatLoomVisualBubble.Image(name: "chatvisual:x", media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []),
                                               arguments: TransformImageArguments(corners: ImageCorners(), imageSize: NSMakeSize(121, 91), boundingSize: NSMakeSize(121, 91), intrinsicInsets: NSEdgeInsets()),
                                               positionFlags: nil, signal: { _ in .complete() })
        let cell = ChatLoomVisualBubble.Cell(frame: CGRect(x: 10, y: 10, width: 121, height: 91), image: image, imageFrame: CGRect(x: 0, y: 0, width: 121, height: 91),
                                             clip: [0, 0, 0, 0], protected: false, spoiler: false, pin: nil, progress: .init(state: "remote", value: 0),
                                             diameter: ChatLoomVisualBubble.singleProgressDiameter, message: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: 0, id: 1))
        XCTAssertEqual(cell.progressFrame, CGRect(x: 41, y: 26, width: 40, height: 40))
        XCTAssertEqual(ChatLoomVisualBubble.groupedProgressDiameter, 30)
    }

    func testVisualFamilyCanBeSwitchedOffByName() {
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.visual))
        XCTAssertTrue(ChatLoomBubbleFamilies.all.list.split(separator: ",").contains("visual"))
        XCTAssertFalse(ChatLoomBubbleFamilies(list: "gradient,links,entities,groups,headers,reactions,status").contains(.visual))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "visual"), .visual)
    }

    func testStoreOwnsOnlyItsPrefixAndForgetsUnknownNames() {
        let store = ChatLoomVisualStore(owner: nil)
        XCTAssertTrue(store.handles(ChatLoomVisualStore.prefix + "a"))
        XCTAssertFalse(store.handles("peer:1"))
        XCTAssertFalse(store.appliesTransforms("peer:1"))
        var delivered: [CGImage?] = []
        XCTAssertNil(store.loadImage(ChatLoomVisualStore.prefix + "missing", size: NSMakeSize(10, 10), scale: 2) { image, _ in delivered.append(image) })
        XCTAssertEqual(delivered.count, 1)
        XCTAssertNil(delivered.first ?? nil)
    }

    func testTransformedPhotoRasterUsesTheLegacyCellBounds() throws {
        _ = NSApplication.shared
        let thumbnail = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 16),
                                                         resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)
        let full = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1120, height: 2560),
                                                    resource: LocalFileMediaResource(fileId: 2), progressiveSizes: [], immediateThumbnailData: nil)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [thumbnail, full],
                                       immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let size = ChatLayoutUtils.contentSize(for: photo, with: 500)
        XCTAssertEqual(size, CGSize(width: 140, height: 320))
        let document = Document(nodes: [Node(kind: .vstack, children: [1]), Node(kind: .image, props: [
            Prop(.image, .constant(.string("chatvisual:portrait"))),
            Prop(.contentMode, .constant(.string("stretch"))),
            Prop(.width, .constant(.double(Double(size.width)))),
            Prop(.height, .constant(.double(Double(size.height)))),
            Prop(.id, .constant(.string("photo")))
        ])])
        let store = ChatLoomVisualStore(owner: nil)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 400, height: 400), images: store)
        let image = try XCTUnwrap(view.element(id: "photo")?.renderObject as? CALayer)
        XCTAssertEqual(image.bounds.size, size)
        XCTAssertEqual(image.contentsGravity, .resize)
    }

    func testRowScopedSpecsDropOnlyTheSameCellsPreviousSize() {
        let store = ChatLoomVisualStore(owner: nil)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil,
                                       reference: nil, partialReference: nil, flags: [])
        func spec(_ media: String, width: Int) -> ChatLoomVisualBubble.Image {
            let size = CGSize(width: width, height: 90)
            return .init(name: ChatLoomVisualStore.prefix + "s/1_0_7/\(media)/\(Double(width))x90.0/c/f", media: photo,
                         arguments: TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()),
                         positionFlags: nil, signal: { _ in .never() }, rowScoped: true)
        }
        let album = ["0_1", "0_2", "0_3"].map { spec($0, width: 120) }
        album.forEach { store.register($0, key: 5) }
        XCTAssertTrue(album.allSatisfy { store.spec($0.name) != nil })
        let resized = spec("0_2", width: 160)
        store.register(resized, key: 5)
        XCTAssertNotNil(store.spec(album[0].name))
        XCTAssertNil(store.spec(album[1].name))
        XCTAssertNotNil(store.spec(album[2].name))
        XCTAssertNotNil(store.spec(resized.name))
        XCTAssertEqual(store.contentIdentity(album[1].name), store.contentIdentity(resized.name))
    }

    func testASentMessageKeepsItsCellKeyAndContentIdentityWhenItsIdsAndMediaChange() {
        let store = ChatLoomVisualStore(owner: nil)
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let local = MessageId(peerId: peer, namespace: Namespaces.Message.Local, id: 3)
        let cloud = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 900)
        let size = CGSize(width: 240, height: 180)
        func name(_ stableId: UInt32, _ ordinal: Int, _ id: MessageId, _ media: String, _ size: CGSize = size, blur: Bool = false) -> String {
            ChatLoomVisualBubble.mediaName(scope: store.scope, stableId: stableId, ordinal: ordinal, message: id, mediaKey: media, size: size, corners: "12.0,12.0,4.0,12.0", blur: blur)
        }
        let uploading = name(77, 0, local, "\(Namespaces.Media.LocalImage)_123")
        let sent = name(77, 0, cloud, "\(Namespaces.Media.CloudImage)_456")
        XCTAssertNotEqual(uploading, sent)
        XCTAssertEqual(store.contentIdentity(uploading), store.contentIdentity(sent))
        XCTAssertEqual(store.cellKey(uploading), store.cellKey(sent))
        XCTAssertEqual(store.cellKey(uploading + "/spoiler"), store.cellKey(sent))
        XCTAssertNotEqual(store.contentIdentity(uploading + "/spoiler"), store.contentIdentity(sent))
        XCTAssertEqual(store.cellKey(name(77, 0, cloud, "0_456", CGSize(width: 320, height: 240))), store.cellKey(sent))
        XCTAssertNotEqual(store.cellKey(name(78, 0, cloud, "0_456")), store.cellKey(sent))
        XCTAssertNotEqual(store.cellKey(name(77, 1, cloud, "0_789")), store.cellKey(sent))
        XCTAssertNotEqual(store.contentIdentity(name(77, 0, cloud, "0_456", blur: true)), store.contentIdentity(sent))

        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil,
                                       reference: nil, partialReference: nil, flags: [])
        func spec(_ name: String, rowScoped: Bool) -> ChatLoomVisualBubble.Image {
            .init(name: name, media: photo, arguments: TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()),
                  positionFlags: nil, signal: { _ in .never() }, rowScoped: rowScoped)
        }
        store.register(spec(uploading, rowScoped: true), key: 4)
        store.register(spec(sent, rowScoped: true), key: 4)
        XCTAssertNil(store.spec(uploading))
        XCTAssertNotNil(store.spec(sent))
    }

    func testCacheableLoadsFromTwoStoresShareOneDecode() {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 9_177_001), representations: [], immediateThumbnailData: nil,
                                       reference: nil, partialReference: nil, flags: [])
        let size = CGSize(width: 24, height: 16)
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        var subscriptions = 0
        let transformation = ImageDataTransformation(execute: { arguments, _ in
            DrawingContext(size: arguments.drawingSize, scale: 1, clear: true)
        })
        let decode = Signal<ImageDataTransformation, NoError> { subscriber in
            subscriptions += 1
            subscriber.putNext(transformation)
            return EmptyDisposable
        }
        let first = ChatLoomVisualStore(owner: nil)
        let second = ChatLoomVisualStore(owner: nil)
        func spec(_ store: ChatLoomVisualStore) -> ChatLoomVisualBubble.Image {
            .init(name: ChatLoomVisualStore.prefix + "\(store.scope)/shared", media: photo, arguments: arguments, positionFlags: nil,
                  signal: { _ in decode }, rowScoped: true)
        }
        let specs = [spec(first), spec(second)]
        first.register(specs[0], key: 1)
        second.register(specs[1], key: 1)
        var images: [Int: CGImage] = [:]
        let delivered = expectation(description: "both stores draw the decoded image")
        delivered.expectedFulfillmentCount = 2
        let requests = [first, second].enumerated().map { index, store in
            store.loadImage(specs[index].name, size: size, scale: 1) { image, _ in
                guard let image, images[index] == nil else { return }
                images[index] = image
                delivered.fulfill()
            }
        }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(subscriptions, 1)
        XCTAssertTrue(images[0] === images[1])
        requests.forEach { $0?.cancel() }
    }

    func testOnlyAnUncoveredIdleCellIsDrawnAsAStill() {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil,
                                       reference: nil, partialReference: nil, flags: [])
        let size = CGSize(width: 120, height: 90)
        let image = ChatLoomVisualBubble.Image(name: ChatLoomVisualStore.prefix + "s", media: photo,
                                               arguments: TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()),
                                               positionFlags: nil, signal: { _ in .never() }, rowScoped: true)
        let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: 0, id: 7)
        func cell(protected: Bool = false, spoiler: Bool = false, progress: ChatLoomVisualBubble.Progress? = nil) -> ChatLoomVisualBubble.Cell {
            .init(frame: CGRect(origin: CGPoint(x: 10, y: 4), size: size), image: image, imageFrame: CGRect(origin: .zero, size: size),
                  clip: spoiler ? [6, 6, 6, 6] : [0, 0, 0, 0], protected: protected, spoiler: spoiler, pin: nil, progress: progress,
                  diameter: ChatLoomVisualBubble.groupedProgressDiameter, message: id)
        }
        XCTAssertTrue(cell().isStill)
        XCTAssertFalse(cell(protected: true).isStill)
        XCTAssertFalse(cell(spoiler: true).isStill)
        XCTAssertFalse(cell(progress: .init(state: "remote", value: 0)).isStill)
        XCTAssertFalse(cell(progress: .init(state: "play", value: 0)).isStill)
        var played = cell()
        played.player = .init(source: ChatLoomVisualStore.playerPrefix + "s", frame: CGRect(origin: .zero, size: size))
        XCTAssertFalse(played.isStill)
    }

    func testStoreRegionsAnswerHitTestsForTheirRow() {
        let store = ChatLoomVisualStore(owner: nil)
        let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: 0, id: 7)
        store.commit(key: 3, regions: [
            .init(kind: .media, frame: CGRect(x: 0, y: 0, width: 100, height: 100), message: id, index: 0),
            .init(kind: .progress, frame: CGRect(x: 30, y: 30, width: 40, height: 40), message: id, index: 0)
        ])
        XCTAssertEqual(store.region(at: CGPoint(x: 50, y: 50), key: 3)?.kind, .progress)
        XCTAssertEqual(store.region(at: CGPoint(x: 5, y: 5), key: 3)?.kind, .media)
        XCTAssertNil(store.region(at: CGPoint(x: 5, y: 5), key: 4))
    }
}
