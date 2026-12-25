import ApiCredentials
@testable import AppWiring
import AvatarEditorUI
import ChatCore
import ChatListUI
import ChatModeTypes
import ChatUI
import FeatureNavigation
import Foundation
import HiddenChats
import ImageDecodeXPC
import InputDataUI
import IsolatedProcess
import LockdownMode
import LoomAssetHelperServer
import LoomCompilerServer
import LoomCompilerXPC
import LoomCore
import LoomNavigation
import LoomPlugins
import LoomTelegramAPI
import LoomUI
import MediaRecorder
import ModelPreviewGLTF
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
@testable import TelegramStart
import TelegramUtils
import ThemeTestSupport
import XCTest

private final class HiddenSpace: HiddenChatsSpaceSlot {
    let index = 0, directory = FileManager.default.temporaryDirectory
    private var files: [String: Data] = [:]

    func readPaddedSealedFile(name: String, label: String) -> Data? { files[name] }
    func writePaddedSealedFile(_ data: Data, name: String, label: String) { files[name] = data }
    func scrubFile(name: String) { files[name] = nil }
}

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

    private var contexts: [StartContext] = []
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

    func testEveryChatOfTheSampleTakesAMessage() throws {
        let peers = try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { transaction in transaction.chatListGetAllPeerIds().compactMap(transaction.getPeer) }).value)
        XCTAssertTrue(peers.contains { $0.id == Self.friend })
        XCTAssertTrue(peers.contains { $0 is TelegramChannel })
        for peer in peers { XCTAssertNotNil(PeerReference(peer), peer.debugDisplayTitle) }
    }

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

    func testAPageKeepsItsValuesForTheNextStartAndASensitivePageHasNoStore() throws {
        let recent = Value.record(["kind": "query", "id": "query:plush", "name": "Plush"])
        let open = { (id: String) throws -> (context: StartContext, page: LoomScreenController) in
            let environment = LoomUIEnvironment {
                var context = LoomUIContext(theme: .light, localize: { $0 })
                context.libraries = StartLibraries.registry { _, _ in nil }
                return context
            }
            let context = StartContext(Self.account, shared: Self.shared, window: PortableWindow(size: CGSize(width: 800, height: 600)), environment: environment)
            let page = try XCTUnwrap(LoomScreens.modal(id, context: context)).screen
            _ = page.view
            return (context, page)
        }
        StartTheme.install { .standart }
        StartStore.install()
        let first = try open("stars.marketplace")
        XCTAssertEqual(first.page.loomView?.runtime.value(of: "recents"), .list([]))
        first.page.set("data", .record(["ready": true, "market": true, "query": "Plush", "listingCount": 1]))
        first.page.set("query", "Plush")
        first.page.handle("rememberQuery")
        XCTAssertTrue(Self.wait { first.page.loomView?.runtime.value(of: "recents") == .list([recent]) })
        XCTAssertNil(LoomScreenController.storeLibraries?(try open("payments.card").page))

        try needs("LoomAssetService")
        NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)

        let next = try open("stars.marketplace")
        XCTAssertTrue(Self.wait { next.page.loomView?.runtime.value(of: "recents") == .list([recent]) })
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

    func testAPublicShareInTheStatisticsOpensItsPostOrItsStory() throws {
        StartTheme.install { .standart }
        let libraries = StartLibraries.registry { _, _ in nil }, post = "message:7:0:5", story = "story:7:9"
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        libraries.implementSource("stats.post") { _, _, update in
            update(.record(["ready": true, "charts": .list([]), "forwards": .list([post, story].map { .record(["id": .string($0)]) })]))
            return {}
        }
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: environment)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        var posts: [MessageId?] = [], stories: [StoryId] = [], hooks = ChatUIHooks()
        hooks.showSingleStory = { _, story, _, _, _ in stories.append(story) }
        ChatUIHooks.install(hooks)
        AppActions.register(.chatPush) { posts.append($1.0.focus?.messageId) }
        defer {
            AppActions.unregister(.chatPush)
            ChatUIHooks.install(.placeholder)
        }
        let page = try XCTUnwrap(LoomScreens.controller("statistics.message", environment: environment, account: context, state: ["postId": "message:1:0:1"]) as? LoomScreenController)
        _ = page.view

        page.handle("open", [.string(post)])
        XCTAssertEqual(posts, [MessageId(peerId: PeerId(7), namespace: 0, id: 5)])
        XCTAssertTrue(stories.isEmpty)
        page.handle("open", [.string(story)])
        XCTAssertEqual(stories, [StoryId(peerId: PeerId(7), id: 9)])
        XCTAssertEqual(posts.count, 1)

        let call = LoomCall(origin: page.loomView, send: { _, _ in })
        for wrong in ["", "message", "message:7:0", "message:x:0:5", "message:7:0:x", "message:7:0:5:1", "story:7:x", "story:7:5:1", "photo:7:5"] { libraries.callAction("navigate.forward", [.string(wrong)], call) }
        libraries.callAction("navigate.forward", [], call)
        XCTAssertEqual([posts.count, stories.count], [1, 1])
    }

    private func profilePhotoContext() -> (StartContext, PortableWindow) {
        AppHooks.install { nil }
        StartTheme.install { .standart }
        let window = PortableWindow(size: CGSize(width: 800, height: 600))
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        return (StartContext(Self.account, shared: Self.shared, window: window, environment: environment), window)
    }

    func testTheAvatarConstructorOpensFromTheProfilePhotoAction() throws {
        let (context, window) = profilePhotoContext()
        defer { LoomDocumentModal.presented.forEach { $0.close() } }
        XCTAssertFalse(LoomModals.has(in: window))
        XCTAssertNotNil(AppActions.perform(.settingsShowAvatarConstructor, context, (window, { _ in })))
        XCTAssertTrue(Self.wait(10) { LoomModals.has(in: window) })
    }

    func testAFilmForTheProfilePhotoIsCutInAnEditorAndAMissingOneEndsWithAnError() throws {
        let (context, window) = profilePhotoContext()
        defer { LoomDocumentModal.presented.forEach { $0.close() } }
        var states: [SettingsAvatarVideoState] = [], subscriptions = DisposableSet()
        defer { subscriptions.dispose() }
        let listen: (Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError>) -> Void = { subscriptions.add($0.start(next: { states.append($0.0) })) }

        XCTAssertNotNil(AppActions.perform(.settingsSelectVideoAvatar, context, (Self.folder.appendingPathComponent("missing.mp4").path, "", listen)))
        XCTAssertTrue(Self.wait(10) { states == [.error] }, "\(states)")
        XCTAssertFalse(LoomModals.has(in: window))

        try needs("ImageDecodeService", "MediaDecodeService")
        states = []
        XCTAssertNotNil(AppActions.perform(.settingsSelectVideoAvatar, context, (Self.film.path, "", listen)))
        XCTAssertTrue(Self.wait(10) { LoomModals.has(in: window) }, "\(states)")
        XCTAssertEqual(states, [])
    }

    func testTheStartInstallsTheRecorder() throws {
        let usual = VideoRecorderPresentationHooks.shared
        defer { VideoRecorderPresentationHooks.shared = usual }
        VideoRecorderPresentationHooks.shared = VideoRecorderPresentationHooks(present: { _, _, _, _, _ in nil }, closeModal: { XCTFail("the default is still there") }, currentModal: { nil })

        AppHooks.install { nil }
        VideoRecorderPresentationHooks.shared.closeModal()
    }

    private func useHelpers() -> HeadlessIsolatedHelpers {
        let usual = Platform.current, helpers = HeadlessIsolatedHelpers()
        addTeardownBlock { Platform.install(usual) }
        Platform.install(Platform.headless(isolatedHelpers: helpers, input: WindowInput.start()))
        return helpers
    }

    private final class Click: LoomInputEvent {
        let eventKind: LoomEventKind, eventWindow: LoomHostWindow?, locationInWindow: CGPoint
        let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
        let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        let timestamp: TimeInterval = 0, eventNumber = 1, clickCount = 1
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false, isARepeat = false
        let magnification: CGFloat = 0, rotation: Float = 0, keyCode: UInt16 = 0
        let characters: String? = nil, charactersIgnoringModifiers: String? = nil

        init(_ kind: LoomEventKind, in window: PortableWindow, at point: CGPoint) { (eventKind, eventWindow, locationInWindow) = (kind, window, point) }
    }

    func testAModelStaysAFileWithoutTheHelperThatReadsIt() {
        let helpers = useHelpers()
        AppHooks.install { nil }
        func isShown(_ name: String) -> Bool { ChatModelPreviewHooks.canPreview(Self.file(name, LocalFileMediaResource(fileId: 9_400), "")) }
        XCTAssertFalse(isShown("ring.stl"))
        helpers.handleChannels("ModelPreviewService", ModelPreviewGLTF.host)
        XCTAssertTrue(isShown("ring.stl"))
        XCTAssertFalse(isShown("ring.zip"))
    }

    private static func tile(in view: LoomHostView) -> LoomView? {
        if let view = view as? LoomView, view.runtime.value(of: "snapshot") != nil, view.runtime.value(of: "loaded") != nil { return view }
        return view.subviews.lazy.compactMap { tile(in: $0) }.first
    }

    func testAModelInAChatShowsItsPictureAndOpens() throws {
        useHelpers().handleChannels("ModelPreviewService", ModelPreviewGLTF.host)
        let pictures = LoomPictureBackends.current, missing = LoomScreenConfiguration.missingLibrary
        defer { (LoomPictureBackends.current, LoomScreenConfiguration.missingLibrary) = (pictures, missing) }
        LoomPictureBackends.current = BlankInkBackend()
        LoomScreenConfiguration.missingLibrary = { _ in }
        StartTheme.install { .standart }
        AppHooks.install { nil }
        let window = PortableWindow(size: CGSize(width: 1000, height: 900)), libraries = StartLibraries(Self.shared, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        installChatListActions()
        StartChat.install()

        let model = Data("solid ring\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 10 0 0\nvertex 0 10 0\nendloop\nendfacet\nendsolid ring\n".utf8), file = Self.file("ring.stl", LocalFileMediaResource(fileId: 9_400), "model/stl")
        let id = MessageId(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 9_400), postbox = Self.account.postbox
        box.storeResourceData(file.resource.id, data: model, synchronous: true)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [.file], globalTags: [], localTags: [], forwardInfo: nil,
                                   authorId: Self.friend, text: "", attributes: [], media: [file])
        _ = Self.outcome(postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
        defer { _ = Self.outcome(postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) }) }

        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: environment), main = MainWindow(context, window: window, first: nil)
        defer { main.close() }
        window.makeKeyAndOrderFront(nil)
        LoomScreens.open(try XCTUnwrap(LoomScreens.controller("chat.screen", environment: environment, account: context, state: ["peerId": .int(Int(Self.friend.toInt64()))]) as? LoomScreenHost), in: main.pages, animated: false)
        var tile: LoomView?
        XCTAssertTrue(Self.wait {
            tile = Self.tile(in: window.root)
            return tile?.runtime.value(of: "snapshot")?.asString?.isEmpty == false
        })
        XCTAssertEqual(tile?.frame.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(tile?.runtime.value(of: "loaded"), .bool(true))

        let middle = try XCTUnwrap(tile).convert(CGPoint(x: 160, y: 120), to: nil)
        for kind in [LoomEventKind.primaryDown, .primaryUp] { _ = window.send(Click(kind, in: window, at: middle)) }
        XCTAssertTrue(Self.wait { LoomModals.controllers(in: window).count == 1 })
        LoomPopovers.closeAll(in: window)
        for modal in LoomModals.controllers(in: window) { modal.modal?.close() }
    }

    private func pluginContext() -> (context: StartContext, pages: LoomNavigationHost) {
        StartTheme.install { .standart }
        StartStore.install()
        let window = PortableWindow(size: CGSize(width: 800, height: 600)), pages = LoomNavigationHost(LoomScreenHost(), window)
        let context = StartContext(Self.account, shared: Self.shared, window: window, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        contexts.append(context)
        return (context, pages)
    }

    private func plugins(_ context: StartContext) throws -> TelegramLoomPluginAccount {
        StartPlugins.activate(context, Self.shared)
        return try plugins(of: context)
    }

    private func plugins(of context: StartContext) throws -> TelegramLoomPluginAccount {
        addTeardownBlock { TelegramLoomPlugins.shutdown() }
        TelegramLoomPlugins.load(for: context) { _ in }
        XCTAssertTrue(Self.wait { TelegramLoomPlugins.existing(context) != nil })
        return try XCTUnwrap(TelegramLoomPlugins.existing(context))
    }

    private func installPlugin() throws {
        let helpers = useHelpers()
        helpers.handle(IsolatedHelper.loomCompile.name) { request, answer in
            switch LoomCompileService.answer(request) {
            case let .success(data): answer(.reply(data))
            case let .failure(code): answer(.failure(code))
            }
        }
        helpers.handle("LoomAssetService") { request, answer in
            switch LoomAssetHelperService.answer(request, isCancelled: { false }) {
            case let .success(data): answer(.reply(data))
            case let .failure(code): answer(.failure(code))
            }
        }
        StartStore.install()
        LoomPluginArchive.installAssetService()
        let manifest = #"{"format":1,"id":"test.clock","name":"Clock","version":"1.0.0","author":"Tests","minimumEngineVersion":"1.0.0","documents":{"main":"documents/main.loom"},"permissions":[{"id":"messages.read","required":true,"reason":"Counts them"}],"extensions":[{"id":"settings","point":"settings","document":"main","title":"Clock"}]}"#
        let files = ["plugin.json": Data(manifest.utf8), "documents/main.loom": Data("import telegram\nstate messages = [] from telegram.chats.lastMessages(\"\(TelegramLoomPlugins.pluginPeer(Self.friend).id)\", 5)\nText(\"Clock\")".utf8)]
        let folder = Self.folder.appendingPathComponent("clock"), root = URL(fileURLWithPath: Self.account.basePath).appendingPathComponent("loom-plugins"), postbox = Self.account.postbox
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        var installed: Result<Set<String>, Error>?
        DispatchQueue.global().async {
            let result = Result {
                let registry = try LoomPluginRegistry(root: root, store: { LoomStorePostbox.makeStore(postbox: postbox) })
                return try registry.installDevelopment(registry.prepare(LoomPluginPackage(files: files, development: true, compile: LoomPluginPackage.compileInProcess), developmentFolder: folder))
            }
            DispatchQueue.main.async { installed = result }
        }
        XCTAssertTrue(Self.wait { installed != nil })
        XCTAssertEqual(try installed?.get(), ["messages.read"])
    }

    private func photoMessage() throws -> Message {
        let id = MessageId(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 2)
        return try XCTUnwrap(Self.outcome(Self.account.postbox.transaction { $0.getMessage(id) }).value ?? nil)
    }

    private func setFlags(_ flags: MessageFlags, of message: Message) {
        _ = Self.outcome(Self.account.postbox.transaction { transaction in
            transaction.updateMessage(message.id) {
                .update(StoreMessage(id: $0.id, customStableId: nil, globallyUniqueId: $0.globallyUniqueId, groupingKey: $0.groupingKey, threadId: $0.threadId, timestamp: $0.timestamp, flags: StoreMessageFlags(flags), tags: $0.tags, globalTags: $0.globalTags, localTags: $0.localTags,
                                     forwardInfo: nil, authorId: $0.author?.id, text: $0.text, attributes: $0.attributes, media: $0.media))
            }
        })
    }

    func testAPluginSeesNoSecretChatNoHiddenChatAndNothingInTheHiddenSpace() throws {
        let context = pluginContext().context, runtime = try plugins(context).runtime, friend = TelegramLoomPlugins.pluginPeer(Self.friend), chats = HiddenChatsContext.context(for: Self.account), space = HiddenSpace()
        let backend = context.loomTelegramReadBackend(visibility: chats.visibility), arguments = try XCTUnwrap(TelegramReadArguments(validating: .chatsLastMessages, values: [.string(friend.id), 2]))
        func messages() -> Int? {
            Self.outcome(Signal<Int, NoError> { subscriber in
                ActionDisposable(action: backend.start(.chatsLastMessages, arguments: arguments, emit: { subscriber.putNext($0.asList?.count ?? 0) }, complete: { subscriber.putCompletion() }))
            }).value
        }
        XCTAssertTrue(Self.wait { runtime.isPeerVisible(friend) })
        XCTAssertTrue(Self.wait { messages() == 2 })
        XCTAssertFalse(runtime.isPeerVisible(LoomPluginPeer(namespace: Namespaces.Peer.SecretChat._internalGetInt32Value(), id: 7)))

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.hide([Self.friend]))
        XCTAssertTrue(chats.current.isVisible(Self.friend))
        XCTAssertFalse(runtime.isPeerVisible(friend))

        chats.leavePrivate()
        XCTAssertTrue(Self.wait { !chats.current.isVisible(Self.friend) })
        XCTAssertFalse(runtime.isPeerVisible(friend))
        XCTAssertNotEqual(messages(), 2)

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.unhide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { runtime.isPeerVisible(friend) })
    }

    func testPluginsPauseBehindAPasscodeInLockdownModeAndInTheHiddenSpace() throws {
        let context = pluginContext().context, chats = HiddenChatsContext.context(for: Self.account), isLocked = Promise<Bool>()
        TelegramLoomPlugins.activate(context, passcode: isLocked.get(), host: TelegramLoomPluginHost(publisherKey: nil, repositoryURL: nil))
        let runtime = try plugins(of: context).runtime
        XCTAssertTrue(Self.wait { chats.isLoaded })
        NotificationCenter.default.post(name: LockdownMode.changed, object: nil)
        XCTAssertFalse(runtime.available)
        isLocked.set(.single(false))
        XCTAssertTrue(Self.wait { runtime.available })

        let changes: [(pause: () -> Void, resume: () -> Void)] = [
            ({ isLocked.set(.single(true)) }, { isLocked.set(.single(false)) }),
            ({ LockdownMode.isEnabled = true }, { LockdownMode.isEnabled = false }),
            ({ chats.enterPrivate(slot: HiddenSpace()) }, { chats.leavePrivate() }),
        ]
        for (index, change) in changes.enumerated() {
            change.pause()
            XCTAssertTrue(Self.wait { !runtime.available }, "\(index)")
            change.resume()
            XCTAssertTrue(Self.wait { runtime.available }, "\(index)")
        }
    }

    func testAPluginHearsNothingOfProtectedMessages() throws {
        let account = try plugins(pluginContext().context), message = try photoMessage()
        XCTAssertTrue(Self.wait { account.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(Self.friend)) })
        let group = TelegramGroup(id: Self.friend, title: "", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertTrue(account.canDispatch(message))
        XCTAssertFalse(account.canDispatch(message.withUpdatedFlags([.Incoming, .CopyProtected])))
        XCTAssertFalse(account.canDispatch(message.withUpdatedPeers(SimpleDictionary([Self.friend: group]))))
        XCTAssertFalse(account.canDispatch(message.withUpdatedAttributes([AutoremoveTimeoutMessageAttribute(timeout: 5, countdownBeginTime: nil)])))
        XCTAssertFalse(account.canDispatch(message.withUpdatedId(id: MessageId(peerId: Self.friend, namespace: Namespaces.Message.Local, id: 1))))
        XCTAssertFalse(account.canDispatch(message.withUpdatedId(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 1))))
    }

    func testAPluginGetsThePhotoOfAMessageOnlyWhileItIsNotProtected() throws {
        try needs("ImageDecodeService")
        let account = try plugins(pluginContext().context), message = try photoMessage(), id = try XCTUnwrap(TelegramReadMessageID(TelegramLoomPlugins.pluginMessage(message.id).id))
        XCTAssertTrue(Self.wait { account.runtime.isPeerVisible(TelegramLoomPlugins.pluginPeer(Self.friend)) })
        func hasPhoto() -> Bool? {
            Self.outcome(Signal<Bool, NoError> { subscriber in
                let request = account.loadHostImage(.photo(id), maxPixelSize: 32) { subscriber.putNext($0 != nil) }
                return ActionDisposable { request?.cancel() }
            }).value
        }
        XCTAssertEqual(hasPhoto(), true)
        setFlags([.Incoming, .CopyProtected], of: message)
        XCTAssertEqual(hasPhoto(), false)
        setFlags(message.flags, of: message)
        XCTAssertEqual(hasPhoto(), true)
    }

    func testPluginsOfTheLastAccountEndWithIt() throws {
        let first = pluginContext().context, second = pluginContext().context, last = try plugins(first)
        XCTAssertTrue(Self.wait { last.runtime.available })

        StartPlugins.activate(second, Self.shared)
        XCTAssertFalse(last.runtime.available)
        XCTAssertNil(TelegramLoomPlugins.existing(first))
        var answers: [Bool] = [], hasSettled = false
        TelegramLoomPlugins.load(for: first) { answers.append($0 == nil) }
        for _ in 0 ..< 2 { TelegramLoomPlugins.load(for: second) { answers.append($0 == nil) } }
        StartPlugins.activate(nil, Self.shared)
        XCTAssertEqual(answers, [true, true, true])
        TelegramLoomPlugins.metadataQueue.async { DispatchQueue.main.async { hasSettled = true } }
        XCTAssertTrue(Self.wait { hasSettled })
        XCTAssertNil(TelegramLoomPlugins.service)
    }

    func testThePageShowsAnInstalledPluginAndAClickRemovesIt() throws {
        try installPlugin()
        let (context, pages) = pluginContext(), account = try plugins(context)
        TelegramLoomPlugins.openSettings(context)
        XCTAssertTrue(Self.wait { (pages.controller as? LoomScreenController)?.screenId == "plugin.settings" })
        let page = try XCTUnwrap(pages.controller as? LoomScreenController)
        let names = { page.loomView?.runtime.value(of: "plugins")?.asList?.map { plugin -> String? in if case let .record(plugin) = plugin { plugin["name"]?.asString } else { nil } } }
        let sheet = { (id: String) in LoomModals.controllers(in: context.window).compactMap { $0 as? LoomScreenModal }.first { $0.screen.screenId == id } }
        _ = page.view
        XCTAssertEqual(names(), ["Clock"])

        page.onEvent?("details", ["test.clock"])
        let details = try XCTUnwrap(sheet("plugin.details"))
        XCTAssertEqual(details.screen.loomView?.runtime.value(of: "selectedID"), "test.clock")
        details.screen.onEvent?("remove", ["test.clock"])
        let question = try XCTUnwrap(sheet("plugin.consent"))
        question.handlePrimary(directInput: true)
        XCTAssertEqual(names(), ["Clock"])

        let click = Click(.primaryUp, in: try XCTUnwrap(context.window as? PortableWindow), at: .zero)
        LoomView.input.handling(click) { question.handlePrimary(directInput: true) }
        XCTAssertTrue(Self.wait { names() == [] && sheet("plugin.details") == nil })
        XCTAssertNil(account.runtime.registry.record("test.clock"))
    }

    func testAnInstalledPluginReadsAChatAndNothingOfItWhenItIsHidden() throws {
        try needs("LoomCompileService")
        try installPlugin()
        let runtime = try plugins(pluginContext().context).runtime, chats = HiddenChatsContext.context(for: Self.account), space = HiddenSpace()
        XCTAssertTrue(Self.wait { !runtime.contributions(LoomPluginPoint.settings).isEmpty }, "\(runtime.registry.records.map(\.notice)) \(runtime.available)")
        func messages(_ isRead: (Value?) -> Bool) throws -> Bool {
            let session = try runtime.open(XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
            defer { session.cancel() }
            let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
            view.updateNow()
            return Self.wait { isRead(view.runtime.value(of: "messages")) }
        }
        XCTAssertTrue(try messages { $0?.asList?.isEmpty == false })

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.hide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { !chats.current.isVisible(Self.friend) && runtime.available })
        XCTAssertTrue(try messages { $0 == .null })

        chats.enterPrivate(slot: space)
        _ = Self.outcome(chats.unhide([Self.friend]))
        chats.leavePrivate()
        XCTAssertTrue(Self.wait { runtime.available })
        try runtime.registry.remove("test.clock")
    }

    func testTheAppTrustsThePublisherOfTheMacApp() throws {
        let settings = try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../Telegram-Mac/common.xcconfig").standardizedFileURL, encoding: .utf8).replacingOccurrences(of: "$(SIMPLE_SLASH)", with: "/")
        XCTAssertTrue(settings.contains("LOOM_PLUGIN_REPOSITORY_URL = " + StartPlugins.repositoryURL + "\n"))
        XCTAssertTrue(settings.contains("LOOM_PLUGIN_PUBLISHER_KEY = " + StartPlugins.publisherKey + "\n"))
    }
}
