@_spi(Testing) import AccountTestSupport
import ChatModeTypes
import ColorPalette
import Colors
import InputDataUI
import LoomCore; import LoomUI
import NetworkPrimitives
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import UITestSupport
import XCTest
@testable import GalleryUI

extension XCTestCase {
    func waits(_ seconds: TimeInterval = 5, until isDone: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return isDone()
    }

    func image(_ id: Int64, reference: TelegramMediaImageReference? = nil) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: LocalFileMediaResource(fileId: 1, size: 4), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: reference, partialReference: nil, flags: [])
    }
}

private final class PhotoServer: OfflineServer {
    let requests = Atomic<[NetworkEngineRequest]>(value: [])
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        if request.shortMetadata.description.contains("photos.") { _ = requests.modify { $0 + [request] } }
        return EmptyDisposable
    }
    func refuse(_ index: Int) {
        requests.with { $0[index] }.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "PHOTO_ID_INVALID"), info: .init(timestamp: 0, networkType: 0, duration: 0))))
    }
}

final class GalleryEntryTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private lazy var user = TelegramUser(id: peerId, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private func message(_ id: Int32, peerId: EnginePeer.Id? = nil) -> EngineRawMessage {
        EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId ?? self.peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: id, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [image(1)], peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func instant(_ index: Int, namespace: Int32 = Namespaces.Media.CloudWebpage) -> GalleryInstantMedia {
        let page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: namespace, id: 5), content: .Pending(0, nil))
        return GalleryInstantMedia(index: index, media: image(1), webpage: page)
    }

    func testAttachedStickerSetsOpenTogetherInServerOrder() {
        let first = StickerPackReference.id(id: 7, accessHash: 1)
        let second = StickerPackReference.id(id: 3, accessHash: 2)
        XCTAssertNil(galleryStickerPacks([]))
        XCTAssertEqual(galleryStickerPacks([first]), [.stickers(first)])
        XCTAssertEqual(galleryStickerPacks([first, second]), [.stickers(first), .stickers(second)])
    }

    func testEntryComparisonKeepsTheExistingIdentityAndOrderingRules() {
        let first = message(1)
        let second = message(2)
        let media = GalleryEntry.media(image(1), 3, first)
        XCTAssertEqual(media, .media(image(1), 3, second))
        XCTAssertNotEqual(media, .media(image(2), 3, first))
        XCTAssertLessThan(media, .media(image(1), 4, first))

        let instantMedia = GalleryEntry.instantMedia(instant(3), first)
        XCTAssertEqual(instantMedia, .instantMedia(instant(3, namespace: Namespaces.Media.LocalWebpage), second))
        XCTAssertLessThan(instantMedia, .instantMedia(instant(4), first))
        XCTAssertNotEqual(instantMedia, media)
        XCTAssertFalse(instantMedia < media)
        XCTAssertFalse(media < instantMedia)
    }

    func testAnItemGivesItsLayerThePixelsOfThePhoto() throws {
        let pixels = try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 255, count: 64), width: 4, height: 4, bytesPerRow: 16, space: LoomRasterSpace.sRGB))
        let item = MGalleryItem(TestAccountContext(), .media(image(1), 0, message(1)), CGSize(width: 600, height: 400)), view = item.singleView()
        item.view.set(.single(view))
        for turn in [nil, .right] as [GalleryTurn?] {
            item.image.set(.single(.image(LoomImage(pixels, size: CGSize(width: 2, height: 2)), turn)))
            XCTAssertTrue((view as? LoomPlatformView)?.layer?.contents as AnyObject === pixels)
        }
        item.releaseDisplayedImage()
        XCTAssertNil((view as? LoomPlatformView)?.layer?.contents)
    }

    func testSaveControlFactsUseTheSaveProtectionRule() {
        let secret = EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(7))
        for (parent, expected) in [(message(1), false), (message(2, peerId: secret), true)] {
            guard case let .record(facts) = GalleryControls.entryFacts(.instantMedia(instant(0), parent), cachedData: nil) else { return XCTFail() }
            XCTAssertEqual(facts["protected"]?.isTruthy, expected)
        }
    }

    func testEmbeddedImageReferencesPreferTheParentOnlyForNonCloudPages() {
        let photo = image(1)
        let parent = message(1)
        let cloud = instant(3)
        let local = instant(3, namespace: Namespaces.Media.LocalWebpage)
        XCTAssertEqual(GalleryEntry.media(photo, 3, parent).reference(for: photo).abstract, .message(message: MessageReference(parent), media: photo))
        XCTAssertEqual(GalleryEntry.instantMedia(cloud, parent).reference(for: photo).abstract, .webPage(webPage: WebpageReference(cloud.webpage), media: photo))
        XCTAssertEqual(GalleryEntry.instantMedia(local, parent).reference(for: photo).abstract, .message(message: MessageReference(parent), media: photo))
        XCTAssertEqual(GalleryEntry.instantMedia(local, nil).reference(for: photo).abstract, .webPage(webPage: WebpageReference(local.webpage), media: photo))
    }

    func testEntryAndPreviewExposeMediaIndependentlyOfTheirContainer() {
        let photo = image(1)
        let attached = GalleryEntry.media(photo, 3, message(1))
        let embedded = GalleryEntry.instantMedia(instant(3), nil)
        for entry in [attached, embedded] {
            XCTAssertEqual(entry.mediaId, photo.id)
            XCTAssertNil(entry.file)
            XCTAssertNil(entry.publicPhoto)
        }
        XCTAssertTrue(attached.canShare(cachedData: nil))
        XCTAssertFalse(embedded.canShare(cachedData: nil))
        XCTAssertNil(embedded.interfaceState)
        XCTAssertNil(GalleryEntry.instantMedia(instant(3), message(1)).interfaceState)
        XCTAssertEqual(attached.interfaceState?.0, peerId)

        let image = LoomImage(size: CGSize(width: 13, height: 17))
        XCTAssertTrue(GPreviewValue.image(image, nil).hasValue)
        XCTAssertFalse(GPreviewValue.image(nil, nil).hasValue)
        XCTAssertEqual(GPreviewValue.image(image, nil).size, image.size)
    }

    func testACaptionCanBeReadOnItsDarkGroundInEveryTheme() {
        let shown = theme, types: [MessageTextEntityType] = [.Code, .FormattedDate(format: nil, date: 1), .BlockQuote(isCollapsed: false), .Pre(language: nil)]
        defer { telegramUpdateTheme(shown, animated: false) }
        let entities = types.enumerated().map { MessageTextEntity(range: $0 * 5 ..< $0 * 5 + 4, type: $1) }
        let message = message(1).withUpdatedText("code date\ntold\nlet a").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)])
        for palette in [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette] {
            telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
            let item = MGalleryItem(TestAccountContext(), .media(image(1), 0, message), CGSize(width: 600, height: 400))
            let inks = item.caption?.sections.flatMap { $0.content.runs.compactMap(\.ink) + $0.content.blockData.map(\.colors.main) } ?? []
            XCTAssertGreaterThanOrEqual(inks.count, 6)
            XCTAssertEqual(inks.filter { PlatformColor($0).lightness < 0.35 }, [], palette.name)
        }
    }

    func testOnlyTheOriginalPreviewReusesRecognitionGeometry() {
        let id = EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 7)
        let preview = LoomImage(size: CGSize(width: 13, height: 17))
        XCTAssertEqual(GPreviewValue.image(preview, nil).recognitionCacheId(for: id), id)
        XCTAssertNil(GPreviewValue.image(preview, .right).recognitionCacheId(for: id))
        XCTAssertNil(GPreviewValue.image(preview, .down).recognitionCacheId(for: id))
        XCTAssertNil(GPreviewValue.image(preview, .left).recognitionCacheId(for: id))
    }

    func testPortraitAndLandscapeVideosOfferTheirQualitiesForDownload() {
        func file(_ id: Int64, _ mimeType: String, _ attributes: [TelegramMediaFileAttribute], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
            TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: 1024, attributes: attributes, alternativeRepresentations: alternatives)
        }
        func downloads(_ sizes: [PixelDimensions]) -> [[Int64]] {
            let alternatives = sizes.enumerated().flatMap { index, size -> [TelegramMediaFile] in
                let id = Int64(index + 10)
                return [
                    file(id, "video/mp4", [.Video(duration: 60, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: "h264")]),
                    file(id + 10, "application/x-mpegurl", [.FileName(fileName: "mtproto:\(id)")]),
                ]
            }
            let video = file(1, "video/mp4", [], alternatives: alternatives)
            return galleryQualityDownloads(.standalone(media: video), available: [720, 480]).map { [Int64($0.quality), $0.file.fileId.id] }
        }
        XCTAssertEqual(downloads([PixelDimensions(width: 1280, height: 720), PixelDimensions(width: 854, height: 480)]), [[720, 10], [480, 11]])
        XCTAssertEqual(downloads([PixelDimensions(width: 720, height: 1280), PixelDimensions(width: 480, height: 854)]), [[720, 10], [480, 11]])
    }

    func testCopyProtectedPrivateChatAndCreatorGroupsRestrictShareAndProtection() {
        let userMessage = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "", attributes: [], media: [image(1)], peers: EngineSimpleDictionary([peerId: user]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let userEntry = GalleryEntry.media(image(1), 0, userMessage)
        XCTAssertTrue(userEntry.canShare(cachedData: nil))
        XCTAssertFalse(userEntry.isProtected(cachedData: nil))
        for flag in [CachedUserFlags.copyProtectionEnabled, .myCopyProtectionEnabled] {
            let locked = CachedUserData().withUpdatedFlags(flag)
            XCTAssertFalse(userEntry.canShare(cachedData: locked))
            XCTAssertTrue(userEntry.isProtected(cachedData: locked))
        }

        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9))
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let groupMessage = EngineRawMessage(stableId: 2, stableVersion: 0, id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 2), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 2, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "", attributes: [], media: [image(2)], peers: EngineSimpleDictionary([groupId: group]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let groupEntry = GalleryEntry.media(image(2), 0, groupMessage)
        XCTAssertEqual(groupEntry.interfaceState?.0, user.id)
        XCTAssertEqual(groupEntry.interfaceState?.1, TimeInterval(groupMessage.timestamp))
        XCTAssertFalse(groupEntry.canShare(cachedData: nil))
        XCTAssertTrue(groupEntry.isProtected(cachedData: nil))
    }

    func testTheViewerLaysItselfOutAgainWhenItsWindowChangesSize() throws {
        let gallery = GalleryViewer(context: GalleryAdReportTests.Context(window: TestWindow.make(CGSize(width: 1000, height: 700))), media: [image(1)], firstIndex: 0, parent: message(1), cachedPeerData: nil, nil, nil)
        gallery.pager.prepareForShow(direct: false)
        gallery.observeKeyWindow()
        defer { gallery.close(false) }
        gallery.window.setFrame(CGRect(x: 0, y: 0, width: 700, height: 500), display: true, animate: false)
        XCTAssertEqual(try XCTUnwrap(gallery.pager.selectedMagnifyView).view.frame.midX, 350, accuracy: 1)
    }

    func testTheNameInTheViewerKeepsTheBoxesOfOtherWindows() throws {
        let windows = (0 ..< 2).map { _ in TestWindow.make(CGSize(width: 900, height: 600)) }, environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        defer { windows.forEach { LoomModals.closeAll(in: $0) } }
        try windows.forEach { XCTAssertTrue(LoomScreens.present(LoomScreenModal(try LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: environment)), for: $0, style: .overlay.animated(false))) }
        GalleryViewer(context: GalleryAdReportTests.Context(window: windows[0]), media: [image(1)], firstIndex: 0, parent: message(1), cachedPeerData: nil).openInfo(peerId)
        XCTAssertEqual(windows.map { LoomModals.has(in: $0) }, [false, true])
    }

    private func viewer(_ server: PhotoServer = PhotoServer()) -> (GalleryViewer, GalleryAdReportTests.Context) {
        TestTheme.install()
        let context = GalleryAdReportTests.Context(window: TestWindow.make(CGSize(width: 900, height: 600)))
        context.server = server
        return (GalleryViewer(context: context, media: [], firstIndex: 0, parent: message(1), cachedPeerData: nil), context)
    }

    func testTheFullListOpensTheChosenPhotoButLeavesTheOneThatWasPagedTo() {
        let (gallery, context) = viewer()
        let photos = (0 ..< 3).map { MGalleryPhotoItem(context, .media(image(Int64($0)), $0, message(1)), CGSize(width: 900, height: 600)) }
        func shown(_ list: [Int], selected: Int) -> Int? {
            gallery.showPhotos(list.map { photos[$0] }, selected: selected)
            return photos.firstIndex { $0 === gallery.pager.selectedItem }
        }
        XCTAssertEqual(shown([0], selected: 0), 0)
        XCTAssertEqual(shown([0, 1, 2], selected: 1), 1)
        var ends: [Bool] = []
        gallery.pager.boundaryReached = { ends.append($0) }
        for turn in [gallery.pager.prev, gallery.pager.prev, gallery.pager.next, gallery.pager.next] { turn() }
        gallery.pager.next()
        XCTAssertEqual(ends, [true, false])
        XCTAssertEqual(shown([0, 1, 2], selected: 1), 2)
        XCTAssertEqual(shown([0, 2], selected: 0), 2)
        XCTAssertEqual(shown([0], selected: 0), 0)
    }

    private func page(_ index: Int, _ id: Int, reference: UInt8 = 1, in context: GalleryAdReportTests.Context) -> MGalleryItem {
        MGalleryPeerPhotoItem(context, .photo(index: index, stableId: id, photo: image(Int64(id)), reference: .cloud(imageId: Int64(id), accessHash: 0, fileReference: Data([reference])), peer: user, message: nil, date: 0, caption: nil, publicPhoto: nil), CGSize(width: 900, height: 600))
    }

    func testALateListKeepsWhatWasChangedInTheViewer() {
        let (gallery, context) = viewer()
        func shown(_ list: [Int], reference: UInt8 = 2) -> [Int] {
            gallery.showPhotos(list.enumerated().map { page($0, $1, reference: reference, in: context) }, selected: 0)
            return gallery.pager.items.compactMap { $0.stableId.base as? Int }
        }
        func item(_ id: Int) -> MGalleryItem? { gallery.pager.items.first { $0.stableId == AnyHashable(id) } }
        XCTAssertEqual(shown([0, 1, 2, 3], reference: 1), [0, 1, 2, 3])
        gallery.pager.next()
        gallery.deletePhoto(item(1))
        XCTAssertEqual(shown([0, 1, 2, 3]), [0, 2, 3])
        XCTAssertTrue(gallery.pager.selectedItem === item(2))
        XCTAssertEqual(shown([0, 2, 3]), [0, 2, 3])
        XCTAssertEqual(shown([4, 0, 1, 3]), [4, 0, 3])
        gallery.updateMainPhoto(item(3))
        XCTAssertEqual(shown([4, 0, 1, 3], reference: 3), [3, 4, 0])
        XCTAssertEqual(shown([3, 4, 0]), [3, 4, 0])
        XCTAssertEqual(shown([5, 4, 0]), [5, 4, 0])
        [5, 4].forEach { gallery.deletePhoto(item($0)) }
        XCTAssertEqual(shown([5, 4, 0], reference: 3), [0])
    }

    func testADeletedPublicPhotoLeavesTheStoredProfile() throws {
        let history = [5, 4].enumerated().map { TelegramPeerPhoto(image: image(Int64($1)), reference: nil, date: 0, index: $0, totalCount: 2, messageId: nil) }
        for photos in [[], history] {
            let server = PhotoServer(), (gallery, context) = viewer(server), me = OfflineAccount.ownId
            let photo = image(7, reference: .cloud(imageId: 7, accessHash: 0, fileReference: Data([1])))
            let profile = CachedUserData().withUpdatedFallbackPhoto(.known(photo))
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { OfflineAccount.removeAccountDirectory(root) }
            context.offline = try OfflineAccount.open(at: root.path, server: server) { $0.updatePeerCachedData(peerIds: [me]) { _, _ in profile } }.account
            let stored = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PublicPhoto(id: me))
            let list = buildPeerPhotoGalleryEntries(photos: photos, peer: user.withUpdatedPhoto(image(5).representations), cachedData: profile, peerId: me, firstStableId: 0, isLoading: false, opened: photos.isEmpty ? nil : 4)
            let pages = list.entries.map { MGalleryPeerPhotoItem(context, $0, CGSize(width: 900, height: 600)) }
            gallery.showPhotos(pages, selected: list.selected, fallbackId: list.publicPhoto?.imageId)
            XCTAssertEqual(list.selected, photos.isEmpty ? 0 : 1)
            XCTAssertEqual(list.entries.allSatisfy { $0.publicPhoto == nil }, !photos.isEmpty)
            gallery.pager.next()
            XCTAssertTrue(gallery.pager.selectedItem === pages.last)
            gallery.deletePhoto(gallery.pager.selectedItem)
            if photos.isEmpty { XCTAssertTrue(pages[0].isPublicPhotoDeleted) }
            XCTAssertTrue(waits { !server.requests.with(\.isEmpty) })
            XCTAssertEqual(try XCTUnwrap(OfflineAccount.first(stored, timeout: 5).knownValue)?.imageId.id, 7)
            let request = try XCTUnwrap(server.requests.with { $0.first })
            let deleted = Data([0x15, 0xC4, 0xB5, 0x1C, 1, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0])
            request.completed(.success(.init(result: try XCTUnwrap(request.parse(deleted)), info: .init(timestamp: 0, networkType: 0, duration: 0))))
            XCTAssertEqual(try OfflineAccount.first(stored |> filter { $0 == .known(nil) }, timeout: 5), .known(nil))
        }
    }

    func testAPhotoThatTheServerKeepsGoesBackToItsPlace() {
        let server = PhotoServer(), (gallery, context) = viewer(server), ask = LoomAsk.presentProvider
        var notices: [PlatformWindow] = []
        LoomAsk.presentProvider = { window, _, _, _, _, _, _, _ in notices.append(window) }
        defer { LoomAsk.presentProvider = ask }
        let photos = (0 ..< 4).map { page($0, $0, in: context) }
        gallery.showPhotos(photos, selected: 3)
        func order(after request: Int) -> [Int] {
            let count = notices.count
            XCTAssertTrue(waits(10) { server.requests.with { $0.count > request } })
            server.refuse(request)
            XCTAssertTrue(waits(10) { notices.count > count })
            return shown()
        }
        func shown() -> [Int] { gallery.pager.items.compactMap { item in photos.firstIndex { $0.stableId == item.stableId } } }

        gallery.deletePhoto(photos[2])
        gallery.deletePhoto(photos[1])
        XCTAssertEqual(shown(), [0, 3])
        XCTAssertEqual(order(after: 1), [0, 1, 3])
        gallery.showPhotos((0 ..< 4).map { page($0, $0, reference: 2, in: context) }, selected: 3)
        XCTAssertEqual(shown(), [0, 1, 3])
        XCTAssertEqual(order(after: 0), [0, 1, 2, 3])
        XCTAssertTrue(gallery.pager.selectedItem === photos[3])

        gallery.updateMainPhoto(photos[2])
        gallery.updateMainPhoto(photos[3])
        gallery.deletePhoto(photos[0])
        XCTAssertEqual(shown(), [3, 2, 1])
        XCTAssertEqual(order(after: 4), [3, 2, 0, 1])
        XCTAssertEqual(order(after: 2), [3, 0, 1, 2])
        XCTAssertEqual(order(after: 3), [0, 1, 2, 3])
        XCTAssertTrue(gallery.pager.selectedItem === photos[3])

        gallery.deletePhoto(photos[1])
        gallery.close()
        XCTAssertEqual(order(after: 5), [0, 2, 3])
        XCTAssertTrue(notices.dropLast().allSatisfy { $0 === gallery.window } && notices.last === context.window)
        XCTAssertEqual(notices.count, 6)
    }

    func testTheViewerKnowsAProtectedPrivateChatFromEveryDoor() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        for (message, isProtected) in [(chats.open, false), (chats.locked, true)] {
            let photo = message.media[0], page = TelegramMediaWebpage(webpageId: photo.id!, content: .Pending(0, nil))
            let doors: [GalleryOpening] = [.message(message), .media([photo], parent: message), .instant([.init(index: 0, media: photo, webpage: page)], index: 0, parent: message)]
            for door in doors {
                let cachedData = try chats.value(galleryCachedData(for: door, of: message.id.peerId, engine: chats.engine))
                XCTAssertEqual(GalleryEntry.media(photo, 0, message).isProtected(cachedData: cachedData), isProtected)
            }
        }
        let resource = LocalFileMediaResource(fileId: 1, size: 4)
        chats.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: Data([1, 2, 3, 4]), synchronous: true)
        for message in [chats.open, chats.locked] {
            _ = chats.engine.resources.addRecentDownloadItem(RecentDownloadItem(messageId: message.id, resourceId: resource.id.stringRepresentation, timestamp: 1, isSeen: false)).start()
        }
        let downloads = try chats.value(chats.engine.downloadedGalleryMessages() |> filter { $0.count == 2 })
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: downloads.map { ($0.id, GalleryEntry.media(image(1), 0, $0).isProtected(cachedData: nil)) }), [chats.open.id: false, chats.locked.id: true])
        XCTAssertNil(try chats.value(galleryCachedData(for: .message(chats.locked, type: .recentDownloaded), of: chats.locked.id.peerId, engine: chats.engine)))
    }

    func testARemovedPhotoLeavesNothingBehindAfterTheViewer() throws {
        let context = GalleryAdReportTests.Context(), files = context.engine.resources, resource = LocalFileMediaResource(fileId: 1, size: 4), id = EngineMediaResource.Id(resource.id)
        files.storeResourceData(id: id, data: Data([1, 2, 3, 4]), synchronous: true)
        let item = MGalleryItem(context, .media(image(1), 0, message(1)), .zero)
        item.bindResourcePath(resource, extension: "jpg")
        XCTAssertEqual(try OfflineAccount.first(item.path.get()).name, "telegram-local-file-1.jpg")
        _ = try OfflineAccount.first(files.removeCachedResources(ids: [id]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.mediaBasePath).filter { $0.hasPrefix("telegram-") }, [])
    }
}
