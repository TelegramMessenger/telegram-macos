import ApiCredentials
import AppWiring
@testable import FeatureNavigation
@testable import FeatureScreensUI
import Foundation
import ImageDecodeXPC
import InputDataUI
import IsolatedProcess
import LoomCore
import LoomUI
import MediaRecorder
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
@testable import TelegramStart
import TelegramUtils
import XCTest

final class AccountMediaTests: XCTestCase {
    enum Outcome<Value> {
        case value(Value), ended, waiting

        var value: Value? {
            guard case let .value(value) = self else { return nil }
            return value
        }
    }

    private static let files = FileManager.default
    private static let folder = files.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let root = folder.appendingPathComponent("root"), temporaryFolder = root.appendingPathComponent("temp/app")
    private static let leftFilm = temporaryFolder.appendingPathComponent("temp-1/0/40.mp4"), note = root.appendingPathComponent("temp/note.txt"), earlierPicture = root.appendingPathComponent("accounts-metadata/media/earlier")
    private static let ownCopies = URL(fileURLWithPath: MediaBoxPlaintextLeaseStore.shared.processDirectory), copies = ownCopies.deletingLastPathComponent()
    private static let copiesOfACrash = copies.appendingPathComponent("2147483647-1"), copiesOfARunningProcess = copies.appendingPathComponent("0" + ownCopies.lastPathComponent)
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let photo = compressImageToJPEG(LoomPixelImage(width: 64, height: 36, bytesPerRow: 256, pixels: .init(repeating: 255, count: 256 * 36))!, quality: 0.9)!
    private static let gif = Data(base64Encoded: "R0lGODlhBgADAIIAAAAAAP8AAAD/AAAA/////wAAAAAAAAAAACH5BAUCAAAALAAAAAAGAAMAAAMMGBGBEREYEYERERiRACH5BAUDAAAALAEAAQACAAEAAAMCKJIAIfkECQAAAAAsAwAAAAMAAgAAAwU4M4MwCQAh+QQNAQAAACwAAAIABgABAAADBUhEhEQJACH5BAUFAAAALAUAAAABAAIAAAMCSJQAIfkEBQoAAAAsAAAAAAYAAwAAAwwIAIAAMAgAgAAACJAAOw==")!
    private static let photoId = LocalFileMediaResource(fileId: 9_001)
    static let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_002))
    private static let subscriptions = DisposableSet()
    static var account: Account!, shared: StartShared!
    private static var usual: PlatformServicing!, logger: Logger!, settingsWereReady = false, usualDelay = MediaBox.migrationDelay, problem = "the account is not open"

    private var box: MediaBox { Self.account.postbox.mediaBox }

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs), capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted])))
        MediaBox.migrationDelay = 0
        do {
            let left = [leftFilm, note, copiesOfACrash.appendingPathComponent("1/opened.txt"), copiesOfARunningProcess.appendingPathComponent("1/opened.txt")]
            for (file, bytes) in left.map({ ($0, Data("left".utf8)) }) + [(earlierPicture, photo), (folder.appendingPathComponent("photo.jpg"), photo)] {
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: file)
            }
            let opened = try StartFolder(root, warn: { _ in })
            (shared, logger) = (StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true), Logger.shared)
            settingsWereReady = shared.accountManager.mediaBox.isEncryptionConfigured
            let accounts = shared.openAccounts!
            subscriptions.add(accounts.signIns.start(next: { request in
                if let account = request?.account { OfflineAccountSeed.run(folder.path, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.path) }
            }))
            subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { account = account ?? $0.primary }))
            accounts.start()
            _ = wait { account != nil }
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        subscriptions.dispose()
        if let usual { Platform.install(usual) }
        MediaBox.migrationDelay = usualDelay
        temporaryMediaFolder = NSTemporaryDirectory()
        for folder in [folder, copiesOfACrash, copiesOfARunningProcess] { try? files.removeItem(at: folder) }
    }

    override func setUpWithError() throws { _ = try XCTUnwrap(Self.account, Self.problem) }

    static func wait(_ seconds: Double = 60, until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    static func outcome<Value, Failure>(_ signal: Signal<Value, Failure>, _ seconds: Double = 60) -> Outcome<Value> {
        var outcome = Outcome<Value>.waiting, hasEnded = false
        let subscription = (signal |> take(1) |> deliverOnMainQueue).start(next: { outcome = .value($0) }, error: { _ in hasEnded = true }, completed: { hasEnded = true })
        defer { subscription.dispose() }
        _ = wait(seconds) { hasEnded }
        if hasEnded, outcome.value == nil { outcome = .ended }
        return outcome
    }

    private static func file(_ name: String, _ resource: TelegramMediaResource, _ type: String) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: .random(in: 1 ... .max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: type, size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    private static func send(_ name: String, _ resource: TelegramMediaResource, _ type: String) -> Signal<[MessageId?], NoError> {
        enqueueMessages(account: account, peerId: friend, messages: [.message(text: name, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file(name, resource, type)), threadId: nil, replyToMessageId: nil, replyToStoryId: nil,
                                                                              localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
    }

    private func message(_ name: String) -> Message? {
        Self.outcome(Self.account.postbox.transaction { transaction -> Message? in
            var found: Message?
            transaction.withAllMessages(peerId: Self.friend, namespace: Namespaces.Message.Local) { message in
                if message.text == name { found = message }
                return found == nil
            }
            return found
        }).value ?? nil
    }

    private func sent(_ name: String, _ resource: TelegramMediaResource, _ type: String, untilItFails: Bool = false) throws -> (file: TelegramMediaFile, hasFailed: Bool) {
        _ = Self.outcome(Self.send(name, resource, type))
        var last: Message?
        _ = Self.wait {
            last = self.message(name)
            return last?.flags.contains(.Failed) == true || !untilItFails && (last?.media.first as? TelegramMediaFile)?.size != nil
        }
        let message = try XCTUnwrap(last)
        _ = Self.outcome(Self.account.postbox.transaction { $0.deleteMessages([message.id], forEachMedia: nil) })
        return (try XCTUnwrap(message.media.first as? TelegramMediaFile), message.flags.contains(.Failed))
    }

    private func read(_ resource: MediaResource, _ seconds: Double = 60) -> Outcome<Data> {
        let box = box
        return Self.outcome(Signal<Data, FetchResourceError> { subscriber in
            let data = (box.resourceData(resource) |> filter { $0.complete }).start(next: { subscriber.putNext($0.read() ?? Data()) })
            let fetch = box.fetchedResource(resource, parameters: nil).start(error: subscriber.putError)
            return ActionDisposable {
                fetch.dispose()
                data.dispose()
            }
        }, seconds)
    }

    private func size(ofPicture data: Data?) -> CGSize? {
        guard let data else { return nil }
        return Self.outcome(Signal<CGSize?, NoError> { subscriber in
            isolatedImage(data: data) { image in
                subscriber.putNext(image.map { CGSize(width: $0.width, height: $0.height) })
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }).value ?? nil
    }

    private func picture(_ representation: CachedMediaResourceRepresentation, of resource: MediaResource) -> CGSize? {
        size(ofPicture: Self.outcome(box.cachedResourceRepresentation(resource, representation: representation, complete: true)).value?.read())
    }

    private func needs(_ helpers: String...) throws {
        for helper in helpers { try XCTSkipUnless(Self.files.isExecutableFile(atPath: Self.programs.appendingPathComponent(helper).path), "needs \(helper)") }
    }

    private func checksum(_ data: Data) -> Data {
        let sum = ~data.reduce(UInt32.max) { sum, byte in (0 ..< 8).reduce(sum ^ UInt32(byte)) { value, _ in value >> 1 ^ (value & 1) * 0xEDB8_8320 } }
        return Data((0 ..< 4).map { UInt8(truncatingIfNeeded: sum >> ($0 * 8)) })
    }

    private func temporary(_ name: String) -> [String] { ((try? Self.files.contentsOfDirectory(atPath: temporaryMediaFolder)) ?? []).filter { $0.contains(name) } }

    func testAFolderThatHeldOtherFilesIsNeverErased() { XCTAssertFalse(StartFolder.isOwn(Self.root)) }

    func testMediaThatWaitsToBeSentIsKnownAgainAfterItWasStored() throws {
        let path = Self.film.path, resources = [LocalFileVideoMediaResource(randomId: 1, path: path), LocalFileGifMediaResource(randomId: 1, path: path), LocalFileArchiveMediaResource(randomId: 1, path: path)] as [TelegramMediaResource]
        for resource in resources {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(Self.file("stored", resource, "video/mp4"))
            let stored = try XCTUnwrap(PostboxDecoder(buffer: encoder.makeReadBufferAndReset()).decodeRootObject() as? TelegramMediaFile).resource
            XCTAssertTrue(type(of: stored) == type(of: resource) && stored.isEqual(to: resource), "\(type(of: resource))")
        }
    }

    func testAFilmIsReadAgainAfterItsCopyWasRemoved() throws {
        let film = LocalFileVideoMediaResource(randomId: 19, path: Self.film.path), bytes = try Data(contentsOf: Self.film)
        XCTAssertEqual(read(film).value, bytes)
        _ = Self.outcome(box.removeCachedResources([film.id]))
        XCTAssertNil(box.completedResourcePath(film))
        XCTAssertEqual(read(film).value, bytes)
    }

    func testASentFilmGetsItsPreviewAndSize() throws {
        try needs("ImageDecodeService", "MediaDecodeService")
        let (film, hasFailed) = try sent("clip.mp4", LocalFileVideoMediaResource(randomId: 2, path: Self.film.path), "video/mp4")
        XCTAssertFalse(hasFailed)
        XCTAssertEqual(film.size, Int64(try Data(contentsOf: Self.film).count))
        XCTAssertEqual(size(ofPicture: film.previewRepresentations.first.flatMap { read($0.resource).value }), CGSize(width: 128, height: 96))
    }

    private func shareSample() throws -> (StartContext, LoomPixelImage) {
        try needs("ImageDecodeService")
        StartChat.install()
        let picture = try XCTUnwrap(LoomPixelImage(width: 64, height: 64, bytesPerRow: 256, pixels: .init(repeating: 255, count: 256 * 64)))
        return (showAccount(), picture)
    }

    private func queued(_ part: ShareDeliveryPart?, in context: StartContext) throws -> Message {
        let id = try XCTUnwrap(part?.messageIds.first)
        let message = Self.outcome(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))).value ?? nil
        return try XCTUnwrap(message?._asMessage())
    }

    func testInviteAndStudioPicturesGoToTheOutboxOnceWithASeparateComment() throws {
        let (context, picture) = try shareSample()
        let png = try XCTUnwrap(Platform.current.pngData(picture)), jpeg = try XCTUnwrap(Platform.current.jpegData(picture, quality: 0.92))
        let price = [Self.friend: StarsAmount(value: 3, nanos: 0)]
        for image in [png, jpeg] {
            var resources = Set<MediaResourceId>()
            let request = ShareImage(data: image, link: "https://t.me/+sample")
            let picker = try XCTUnwrap(ShareHost(.init(account: context, native: ["image": request])))
            let share = try XCTUnwrap(picker.share as? ShareImageObject)
            let results = try XCTUnwrap(Self.outcome(share.performWithResults(to: [Self.friend, context.peerId, Self.friend], threadId: nil, comment: .init(inputText: "Invite"), sendPaidMessageStars: price, analyticsContext: nil)).value)
            XCTAssertEqual(results.map(\.peerId), [Self.friend, context.peerId])
            for result in results {
                XCTAssertEqual(result.status, .accepted)
                let comment = try queued(result.comment, in: context), message = try queued(result.content, in: context)
                XCTAssertEqual(comment.text, "Invite")
                XCTAssertEqual(message.text, "")
                for part in [comment, message] {
                    XCTAssertEqual(part.id.peerId, result.peerId)
                    XCTAssertEqual(part.attributes.compactMap { ($0 as? PaidStarsMessageAttribute)?.stars }.first, price[result.peerId])
                }
                let photo = try XCTUnwrap(message.media.first as? TelegramMediaImage)
                let representation = try XCTUnwrap(photo.representations.first)
                XCTAssertTrue(resources.insert(representation.resource.id).inserted)
                XCTAssertEqual(size(ofPicture: read(representation.resource, 3).value), CGSize(width: 64, height: 64))
            }
        }
    }

    func testAnUnreadablePictureDoesNotQueueTheCommentAlone() throws {
        try needs("ImageDecodeService")
        StartChat.install()
        let share = ShareImageObject(showAccount(), image: Data([1]), link: "https://t.me/+sample")
        let result = Self.outcome(share.performWithResults(to: [Self.friend], threadId: nil, comment: .init(inputText: "Unsent"), sendPaidMessageStars: [:], analyticsContext: nil))
        guard case .ended = result else { return XCTFail("The picker accepted an unreadable picture") }
        XCTAssertNil(message("Unsent"))
    }

    func testPluginSendsTheCaptionWithItsPhotoAndCanAlsoSendTextAlone() throws {
        let (context, picture) = try shareSample()
        let small = try XCTUnwrap(LoomPixelImage(width: 32, height: 32, bytesPerRow: 128, pixels: .init(repeating: 255, count: 128 * 32)))
        for preview in [nil, picture, small] {
            let image = try preview.map { try XCTUnwrap(Platform.current.pngData($0)) }
            let share = ShareImageObject(context, png: image, caption: "Note", preview: preview, selected: nil)
            let results = try XCTUnwrap(Self.outcome(share.performWithResults(to: [context.peerId], threadId: nil, comment: .init(inputText: "Edited"), sendPaidMessageStars: [:], analyticsContext: nil)).value, "Width: \(preview?.width ?? 0)")
            let result = try XCTUnwrap(results.first)
            XCTAssertNil(result.comment)
            XCTAssertEqual(result.content.status, .accepted)
            XCTAssertEqual(result.content.messageIds.count, 1)
            guard let preview else { continue }
            let message = try queued(result.content, in: context)
            XCTAssertEqual(message.text, "Edited")
            if preview.width == 32 {
                let file = try XCTUnwrap(message.media.first as? TelegramMediaFile)
                XCTAssertEqual(file.mimeType, "image/png")
                XCTAssertEqual(read(file.resource, 3).value, image)
            } else {
                XCTAssertTrue(message.media.first is TelegramMediaImage)
            }
        }
    }

    func testImageSharingCountsTheMessagesAfterReplacingEmojis() throws {
        StartChat.install()
        let context = showAccount()
        let share = ShareImageObject(context, image: Data([1]), link: "https://t.me/+sample")
        let text = ShareImageObject(context, png: nil, caption: "Note", preview: nil, selected: nil)
        XCTAssertEqual(text.outgoingMessageCount(comment: .init(inputText: "   ")), 0)
        XCTAssertEqual(text.outgoingMessageCount(comment: .init(inputText: "Note")), 1)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: "   ")), 1)
        let long = String(repeating: "a", count: 4089)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: long + " :smile:")), 2)
        XCTAssertEqual(share.outgoingMessageCount(comment: .init(inputText: long + " :smile!")), 3)
    }

    func testPicturesSentAsFilesGetTheirPreview() throws {
        try needs("ImageDecodeService")
        for (name, type, picture, size) in [("sea.jpg", "image/jpeg", Self.photo, CGSize(width: 64, height: 36)), ("wave.gif", "image/gif", Self.gif, CGSize(width: 6, height: 3))] {
            let path = Self.folder.appendingPathComponent(name)
            try picture.write(to: path)
            let (file, hasFailed) = try sent(name, LocalFileReferenceMediaResource(localFilePath: path.path, randomId: .random(in: 1 ... .max), size: Int64(picture.count)), type)
            XCTAssertFalse(hasFailed, name)
            XCTAssertEqual(file.size, Int64(picture.count), name)
            XCTAssertEqual(self.size(ofPicture: file.previewRepresentations.first.flatMap { read($0.resource).value }), size, name)
        }
    }

    func testAnotherFileIsSentWithItsSizeAndNoPreview() throws {
        let notes = Self.folder.appendingPathComponent("notes.txt")
        try Data("Bread, milk".utf8).write(to: notes)
        let (file, hasFailed) = try sent("notes.txt", LocalFileReferenceMediaResource(localFilePath: notes.path, randomId: 5, size: 11), "text/plain")
        XCTAssertFalse(hasFailed)
        XCTAssertEqual(file.size, 11)
        XCTAssertTrue(file.previewRepresentations.isEmpty)
    }

    func testAFolderIsSentAsAZipOfItsFiles() throws {
        let folder = Self.folder.appendingPathComponent("Holiday"), texts = ["one.txt": "Море", "two.txt": String(repeating: "sun ", count: 9_000)]
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in texts { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let (file, hasFailed) = try sent("Holiday.zip", LocalFileArchiveMediaResource(randomId: 6, path: folder.path), "application/zip")
        XCTAssertFalse(hasFailed)
        let bytes = try XCTUnwrap(read(file.resource).value)
        XCTAssertEqual(file.size, Int64(bytes.count))
        XCTAssertTrue(Self.wait { temporary("tarchive-6-").isEmpty })
        XCTAssertEqual(bytes.prefix(4), Data([0x50, 0x4B, 3, 4]))
        for (name, text) in texts {
            XCTAssertNotNil(bytes.range(of: Data("Holiday/\(name)".utf8)), name)
            XCTAssertNotNil(bytes.range(of: checksum(Data(text.utf8))), name)
        }
    }

    func testAFolderThatIsBeingPackedIsNotStartedAgainByTheNextRead() throws {
        let folder = Self.folder.appendingPathComponent("large"), chunk = Data((0 ..< 65536).map { _ in UInt8.random(in: 0 ... 255) }), resource = LocalFileArchiveMediaResource(randomId: 7, path: folder.path)
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0 ..< 400 { try chunk.write(to: folder.appendingPathComponent("file\(index)")) }
        var zips: Set<String> = []
        let first = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertTrue(Self.wait { zips.formUnion(temporary("tarchive-7-")); return !zips.isEmpty })
        first.dispose()
        var size: Int64?
        let data = (box.resourceData(resource) |> filter { $0.complete } |> deliverOnMainQueue).start(next: { size = $0.size }), second = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertTrue(Self.wait { zips.formUnion(temporary("tarchive-7-")); return size != nil })
        data.dispose()
        second.dispose()
        XCTAssertEqual(zips.count, 1)
        XCTAssertGreaterThan(size ?? 0, 400 * 65536)
    }

    func testAFolderThatCouldNotBePackedIsPackedByTheNextTry() throws {
        let folder = Self.folder.appendingPathComponent("late"), resource = LocalFileArchiveMediaResource(randomId: 8, path: folder.path)
        guard case .ended = read(resource) else { return XCTFail("a folder that is gone must end the wait") }
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("here".utf8).write(to: folder.appendingPathComponent("file"))
        XCTAssertNotNil(read(resource).value)
    }

    func testOnlyTheFolderThatTheAppMadeIsRemovedAndAFolderCanBeReadAgain() throws {
        let own = Self.folder.appendingPathComponent("Own"), made = Self.folder.appendingPathComponent("tg_temp_archive_16"), resource = LocalFileArchiveMediaResource(randomId: 15, path: own.path)
        for folder in [own, made] {
            try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("text".utf8).write(to: folder.appendingPathComponent("file"))
        }
        XCTAssertNotNil(read(resource).value)
        _ = Self.outcome(box.removeCachedResources([resource.id]))
        XCTAssertNotNil(read(resource).value)
        XCTAssertNotNil(read(LocalFileArchiveMediaResource(randomId: 16, path: made.path)).value)
        XCTAssertTrue(Self.files.fileExists(atPath: own.appendingPathComponent("file").path))
        XCTAssertFalse(Self.files.fileExists(atPath: made.path))
    }

    func testAGIFIsSentAsAFilmWhereTheSystemCanMakeOne() throws {
        let gif = Self.folder.appendingPathComponent("sent.gif"), canMakeFilms = Platform.current.mediaEditing != nil
        try Self.gif.write(to: gif)
        let (film, hasFailed) = try sent("gif.mp4", LocalFileGifMediaResource(randomId: 9, path: gif.path), "video/mp4")
        XCTAssertEqual(hasFailed, !canMakeFilms)
        XCTAssertEqual(film.size != nil, canMakeFilms)
        XCTAssertEqual(temporary("9.mp4").filter { $0 == "9.mp4" }, [])
    }

    func testTheSoundOfAStickerIsRead() throws {
        let sound = Data("sound".utf8), encoder = PostboxEncoder()
        encoder.encodeInt64(10, forKey: "i")
        encoder.encodeData(sound, forKey: "d")
        XCTAssertEqual(read(LottieSoundMediaResource(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))).value, sound)
    }

    func testAPhotoIsScaledAndBlurred() throws {
        try needs("ImageDecodeService")
        let scale = System.backingScale
        XCTAssertEqual(picture(CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)), of: Self.photoId), CGSize(width: 32 * scale, height: 18 * scale))
        XCTAssertNotNil(picture(CachedBlurredWallpaperRepresentation(), of: Self.photoId))
    }

    func testAFilmShowsItsFirstFrame() throws {
        try needs("ImageDecodeService", "MediaDecodeService")
        let film = LocalFileVideoMediaResource(randomId: 11, path: Self.film.path)
        XCTAssertNotNil(read(film).value)
        XCTAssertEqual(picture(CachedVideoFirstFrameRepresentation(), of: film), CGSize(width: 128, height: 96))
        XCTAssertEqual(picture(CachedScaledVideoFirstFrameRepresentation(size: CGSize(width: 32, height: 24)), of: film), CGSize(width: 32 * System.backingScale, height: 24 * System.backingScale))
    }

    func testAPatternWallpaperIsDrawnFromItsSVG() throws {
        try needs("ImageDecodeService", "DocumentFastService")
        let pattern = LocalFileMediaResource(fileId: 12), scale = System.backingScale
        box.storeResourceData(pattern.id, data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><rect x="5" y="10" width="15" height="20" fill="red"/></svg>"#.utf8), synchronous: true)
        XCTAssertEqual(picture(CachedPatternWallpaperMaskRepresentation(), of: pattern), CGSize(width: 400 * scale, height: 800 * scale))
    }

    func testAStickerPictureIsMadeWithoutAFolderOutsideTheAccounts() throws {
        try needs("ImageDecodeService")
        let outside = try XCTUnwrap(ApiEnvironment.containerURL).appendingPathComponent(accountRecordIdPathName(Self.account.id))
        XCTAssertEqual(picture(CachedStickerAJpegRepresentation(size: nil), of: Self.photoId), CGSize(width: 64, height: 36))
        XCTAssertFalse(Self.files.fileExists(atPath: outside.path))
    }

    func testAReceivedPDFEndsTheWaitForItsPicture() throws {
        let report = HttpReferenceMediaResource(url: "https://example.org/report.pdf", size: nil), answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        box.storeResourceData(report.id, data: Data("%PDF-1.4".utf8), synchronous: true)
        if case .waiting = Self.outcome(answer(report, CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)))) { XCTFail("the wait must end") }
    }

    func testAnAnimatedStickerEndsTheWaitForItsPicture() throws {
        let sticker = LocalFileMediaResource(fileId: 19), answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        box.storeResourceData(sticker.id, data: Data([0x1F, 0x8B]), synchronous: true)
        guard case .ended = Self.outcome(answer(sticker, CachedAnimatedStickerRepresentation(thumb: false, size: CGSize(width: 32, height: 32)))) else { return XCTFail("the wait must end") }
    }

    func testAPictureThatWasStoredReadableStaysReadableHere() throws {
        let earlier = MediaResourceId("earlier")
        try Self.photo.write(to: URL(fileURLWithPath: box.storePathsForId(earlier).complete))
        XCTAssertEqual(MediaBoxContent.read(path: try XCTUnwrap(box.completedResourcePath(id: earlier))), Self.photo)
    }

    func testTheStartEncryptsAPictureOfAnEarlierStart() {
        XCTAssertTrue(Self.wait { Self.files.contents(atPath: Self.earlierPicture.path) != Self.photo }, "the picture lies readable on the disk")
        XCTAssertEqual(MediaBoxContent.read(path: Self.earlierPicture.path), Self.photo)
    }

    func testMediaOfTheAccountIsEncrypted() throws {
        let path = try XCTUnwrap(box.completedResourcePath(id: Self.photoId.id))
        XCTAssertNotEqual(Self.files.contents(atPath: path), Self.photo)
        XCTAssertEqual(MediaBoxContent.read(path: path), Self.photo)
        XCTAssertEqual(read(Self.photoId).value, Self.photo)
    }

    func testMediaOfTheSettingsIsEncryptedToo() throws {
        XCTAssertTrue(Self.settingsWereReady)
        let settings = Self.shared.accountManager.mediaBox, id = MediaResourceId("wallpaper")
        settings.storeResourceData(id, data: Self.photo, synchronous: true)
        let path = try XCTUnwrap(settings.completedResourcePath(id: id))
        XCTAssertNotEqual(Self.files.contents(atPath: path), Self.photo)
        XCTAssertEqual(MediaBoxContent.read(path: path), Self.photo)
    }

    func testTheStartClosesTheTemporaryFolderToOtherUsersAndRemovesWhatACrashLeft() throws {
        let attributes = try Self.files.attributesOfItem(atPath: Self.temporaryFolder.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: Self.leftFilm.path) })
        XCTAssertTrue(Self.files.fileExists(atPath: Self.note.path))
    }

    func testWhatHasToBeReadableForAMomentLiesInTheTemporaryFolder() throws {
        let folder = Self.folder.appendingPathComponent("Readable"), closed = Self.temporaryFolder.path + "/temp-"
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: folder.appendingPathComponent("file"))
        for resource in [LocalFileVideoMediaResource(randomId: 17, path: Self.film.path), LocalFileArchiveMediaResource(randomId: 18, path: folder.path)] as [MediaResource] {
            let fetch = try XCTUnwrap(telegramAccountAuxiliaryMethods.fetchResource(Self.account.postbox, resource, .single([]), nil))
            let path = Self.outcome(fetch |> mapToSignal { result -> Signal<String, MediaResourceDataFetchError> in
                guard case let .moveLocalFile(path) = result else { return .complete() }
                return .single(path)
            }).value
            XCTAssertTrue(try XCTUnwrap(path).hasPrefix(closed))
        }
        try needs("ImageDecodeService")
        let answer = try XCTUnwrap(box.fetchCachedResourceRepresentation)
        for representation in [CachedScaledImageRepresentation(size: CGSize(width: 32, height: 18)), CachedStickerAJpegRepresentation(size: nil)] as [CachedMediaResourceRepresentation] {
            guard case let .temporaryPath(path) = Self.outcome(answer(Self.photoId, representation)).value else { return XCTFail("no picture") }
            XCTAssertTrue(path.hasPrefix(closed))
        }
    }

    func testCopiesOfACrashedProcessGoAndThoseOfARunningOneStay() {
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: Self.copiesOfACrash.path) })
        XCTAssertTrue(Self.files.fileExists(atPath: Self.copiesOfARunningProcess.path + "/1/opened.txt"))
    }

    func testDamagedEmptyAndMissingFilesEndTheWait() throws {
        for (name, bytes, fails) in [("damaged.mp4", Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0 * 7) }), false), ("empty.mp4", Data(), true)] {
            let path = Self.folder.appendingPathComponent(name)
            try bytes.write(to: path)
            let (file, hasFailed) = try sent(name, LocalFileVideoMediaResource(randomId: .random(in: 1 ... .max), path: path.path), "video/mp4", untilItFails: fails)
            XCTAssertEqual(file.size, Int64(bytes.count), name)
            XCTAssertTrue(file.previewRepresentations.isEmpty, name)
            XCTAssertEqual(hasFailed, fails, name)
        }
        XCTAssertTrue(try sent("missing.mp4", LocalFileVideoMediaResource(randomId: 13, path: "/missing.mp4"), "video/mp4").hasFailed)
        XCTAssertTrue(try sent("missing.zip", LocalFileArchiveMediaResource(randomId: 14, path: "/missing"), "application/zip").hasFailed)
    }

    func testAReadThatIsCancelledLeavesNothingInTheTemporaryFolder() throws {
        for id in 100 ..< 150 { box.fetchedResource(LocalFileVideoMediaResource(randomId: Int64(id), path: Self.film.path), parameters: nil).start().dispose() }
        XCTAssertEqual(read(LocalFileVideoMediaResource(randomId: 149, path: Self.film.path)).value, try Data(contentsOf: Self.film))
        XCTAssertTrue(Self.wait(5) { (100 ..< 150).allSatisfy { !Self.files.fileExists(atPath: temporaryMediaFolder + "\($0).mp4") } })
    }

    private func showAccount() -> StartContext {
        StartTheme.install { .standart }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        return StartContext(Self.account, shared: Self.shared, window: PortableWindow(size: CGSize(width: 800, height: 600)), environment: environment)
    }

    func testTheShownAccountAsksForItsContacts() {
        let account = showAccount().account
        XCTAssertEqual(Self.outcome(account.importableContacts.get(), 5).value?.count, 0)
    }

    func testTheRecorderOfARoundVideoOpensAndEndsTheRecording() throws {
        let context = showAccount(), environment = context.loomUI
        let state = ChatRecordingVideoState(context: context, liveUpload: false, autohold: false)
        var opened: [LoomScreenModal] = [], values: [String: Any] = [:], finish: ((Value) -> Void)?, resets = 0
        let hooks = videoRecorderPresentationHooks { _, native, onResult in
            (values, finish) = (native, onResult)
            opened.append(LoomScreens.controller("sessions.renamedevice", environment: environment, account: self) as! LoomScreenModal)
            return opened.last
        }
        XCTAssertNil(hooks.currentModal())

        let first = hooks.present(context, state, { _ in }, { _, _ in }, { resets += 1 })
        XCTAssertNotNil(first)
        XCTAssertTrue(hooks.currentModal() === first)
        XCTAssertTrue(values["recording"] as? ChatRecordingVideoState === state)
        XCTAssertNotNil(values["send"])
        XCTAssertNotNil(values["sendRecorded"])

        finish?("stopped")
        XCTAssertEqual(resets, 0)
        finish?("cancelled")
        XCTAssertEqual(resets, 1)

        let second = hooks.present(context, state, { _ in }, nil, {})
        XCTAssertTrue(hooks.currentModal() === second)
        XCTAssertFalse(first === second)
        XCTAssertNil(values["sendRecorded"])
    }

    func testTheStartInstallsTheRecorder() throws {
        let usual = VideoRecorderPresentationHooks.shared
        defer { VideoRecorderPresentationHooks.shared = usual }
        VideoRecorderPresentationHooks.shared = VideoRecorderPresentationHooks(present: { _, _, _, _, _ in nil }, closeModal: { XCTFail("the default is still there") }, currentModal: { nil })

        AppHooks.install { nil }
        VideoRecorderPresentationHooks.shared.closeModal()
    }
}
