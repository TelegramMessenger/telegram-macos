import ApiCredentials
import Foundation
import ImageDecodeXPC
import IsolatedProcess
import LoomCore
import LoomUI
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
    private enum Outcome<Value> {
        case value(Value), ended, waiting

        var value: Value? {
            guard case let .value(value) = self else { return nil }
            return value
        }
    }

    private struct Copy {
        let process: Process, folder: URL
        var root: URL { folder.appendingPathComponent("root") }
        var temporaryFolder: URL { root.appendingPathComponent("temporary-media") }
        var note: URL { root.appendingPathComponent("temp/note.txt") }
        var film: URL { temporaryFolder.appendingPathComponent("40.mp4") }
        var paths: [String] { ((try? String(contentsOf: folder.appendingPathComponent("paths"), encoding: .utf8)) ?? "").components(separatedBy: "\n") }
        var plainCopy: String { paths.first ?? "" }
        var photo: String { paths.last ?? "" }
    }

    private static let variable = "TELEGRAM_EARLIER_START", files = FileManager.default
    private static let folder = files.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let film = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
    private static let photo = compressImageToJPEG(LoomPixelImage(width: 64, height: 36, bytesPerRow: 256, pixels: .init(repeating: 255, count: 256 * 36))!, quality: 0.9)!
    private static let gif = Data(base64Encoded: "R0lGODlhBgADAIIAAAAAAP8AAAD/AAAA/////wAAAAAAAAAAACH5BAUCAAAALAAAAAAGAAMAAAMMGBGBEREYEYERERiRACH5BAUDAAAALAEAAQACAAEAAAMCKJIAIfkECQAAAAAsAwAAAAMAAgAAAwU4M4MwCQAh+QQNAQAAACwAAAIABgABAAADBUhEhEQJACH5BAUFAAAALAUAAAABAAIAAAMCSJQAIfkEBQoAAAAsAAAAAAYAAwAAAwwIAIAAMAgAgAAACJAAOw==")!
    private static let photoId = LocalFileMediaResource(fileId: 9_001)
    private static let me = peer(7_770_001), friend = peer(7_770_002)
    private static let subscriptions = DisposableSet()
    private static var usual: PlatformServicing!, crashed: Copy!, running: Copy!, account: Account!, shared: StartShared!
    private static var plainCopy = "", hadPlainCopy = false, settingsWereReady = false, photoOfTheEarlierStart: Data?

    private var box: MediaBox { Self.account.postbox.mediaBox }

    override class func setUp() {
        if let folder = ProcessInfo.processInfo.environment[variable] { runEarlierStart(in: URL(fileURLWithPath: folder)) }
        do {
            crashed = try start("crashed")
            running = try start("running")
            guard wait(until: { [crashed!, running!].allSatisfy { files.fileExists(atPath: $0.folder.appendingPathComponent("paths").path) } }) else { return XCTFail("the earlier starts are not ready") }
            crashed.process.terminate()
            crashed.process.waitUntilExit()
            (plainCopy, hadPlainCopy) = (crashed.plainCopy, [crashed.plainCopy, crashed.film.path].allSatisfy(files.fileExists))
            photoOfTheEarlierStart = files.contents(atPath: crashed.photo)
            try files.createDirectory(at: crashed.note.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("mine".utf8).write(to: crashed.note)
            usual = Platform.current
            Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)))
            MediaRenderHooks.install(MediaRenderHooks())
            MediaBox.migrationDelay = 0
            try open(crashed.root) { settingsWereReady = shared.accountManager.mediaBox.isEncryptionConfigured }
        } catch {
            XCTFail("\(error)")
        }
    }

    override class func tearDown() {
        subscriptions.dispose()
        running?.process.terminate()
        if let usual { Platform.install(usual) }
        try? files.removeItem(at: folder)
    }

    private static func peer(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)) }

    private static func start(_ name: String) throws -> Copy {
        let copy = Copy(process: Process(), folder: folder.appendingPathComponent(name))
        try files.createDirectory(at: copy.folder, withIntermediateDirectories: true)
        try photo.write(to: copy.folder.appendingPathComponent("photo.jpg"))
        copy.process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        copy.process.arguments = ["TelegramTests.AccountMediaTests"]
        copy.process.environment = ProcessInfo.processInfo.environment.merging([variable: copy.folder.path]) { $1 }
        try copy.process.run()
        return copy
    }

    private static func runEarlierStart(in folder: URL) -> Never {
        do {
            try open(folder.appendingPathComponent("root")) { MediaBox.encryptsNewMediaByDefault = false }
            _ = outcome(send("film", LocalFileVideoMediaResource(randomId: 1, path: film.path), "video/mp4", to: me))
            let copy = Copy(process: Process(), folder: folder)
            try files.createDirectory(at: copy.temporaryFolder, withIntermediateDirectories: true)
            try files.copyItem(at: film, to: copy.film)
            let settings = shared.accountManager.mediaBox, id = MediaResourceId("opened")
            settings.storeResourceData(id, data: Data("opened".utf8), synchronous: true)
            let opened = settings.completedResourcePath(id: id).flatMap { MediaBoxContent.lease(path: $0, fileName: "opened.txt") }
            try withExtendedLifetime(opened) {
                let paths = [opened?.path, account.postbox.mediaBox.completedResourcePath(id: photoId.id)].map { $0 ?? "" }
                try Data(paths.joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("paths"), options: .atomic)
                Thread.sleep(forTimeInterval: 600)
            }
        } catch {
            print(error)
        }
        exit(1)
    }

    private static func open(_ root: URL, beforeTheAccounts: () -> Void) throws {
        shared = try StartAccounts.open(in: root, usesTestServers: true, links: [], openLinks: { _ in }, warn: { _ in })
        beforeTheAccounts()
        let accounts = shared.openAccounts!, sample = root.deletingLastPathComponent().path
        subscriptions.add(accounts.signIns.start(next: { request in
            if let account = request?.account { OfflineAccountSeed.run(sample, account: account, accountManager: shared.accountManager, folder: sample) }
        }))
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { account = account ?? $0.primary }))
        accounts.start()
        XCTAssertTrue(wait { account != nil }, "the account is not open")
    }

    private static func wait(_ seconds: Double = 60, until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    private static func outcome<Value, Failure>(_ signal: Signal<Value, Failure>, _ seconds: Double = 60) -> Outcome<Value> {
        var outcome = Outcome<Value>.waiting, hasEnded = false
        let subscription = (signal |> take(1) |> deliverOnMainQueue).start(next: { outcome = .value($0) }, error: { _ in hasEnded = true }, completed: { hasEnded = true })
        defer { subscription.dispose() }
        _ = wait(seconds) { hasEnded }
        if hasEnded, outcome.value == nil { outcome = .ended }
        return outcome
    }

    private static func send(_ name: String, _ resource: TelegramMediaResource, _ type: String, to peer: PeerId = friend) -> Signal<[MessageId?], NoError> {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: .random(in: 1 ... .max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                     mimeType: type, size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
        return enqueueMessages(account: account, peerId: peer, messages: [.message(text: name, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
    }

    private func message(_ name: String, to peer: PeerId = friend) -> Message? {
        Self.outcome(Self.account.postbox.transaction { transaction -> Message? in
            var found: Message?
            transaction.withAllMessages(peerId: peer, namespace: Namespaces.Message.Local) { message in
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
            last = message(name)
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

    private func temporary(_ name: String) -> [String] { ((try? Self.files.contentsOfDirectory(atPath: Self.crashed.temporaryFolder.path)) ?? []).filter { $0.contains(name) } }

    func testAFilmThatWaitsToBeSentIsReadAfterARestart() throws {
        let film = try XCTUnwrap(message("film", to: Self.me)?.media.first as? TelegramMediaFile)
        XCTAssertEqual((film.resource as? LocalFileVideoMediaResource)?.path, Self.film.path)
        _ = Self.outcome(box.removeCachedResources([film.resource.id]))
        XCTAssertNil(box.completedResourcePath(film.resource))
        XCTAssertEqual(read(film.resource).value, try Data(contentsOf: Self.film))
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

    func testAFolderIsSentAsAZipThatOpensAgain() throws {
        let folder = Self.folder.appendingPathComponent("Holiday"), texts = ["one.txt": "Море", "two.txt": String(repeating: "sun ", count: 9_000)]
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in texts { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let (file, hasFailed) = try sent("Holiday.zip", LocalFileArchiveMediaResource(randomId: 6, path: folder.path), "application/zip"), zip = Self.folder.appendingPathComponent("Holiday.zip"), opened = Self.folder.appendingPathComponent("opened")
        XCTAssertFalse(hasFailed)
        let bytes = try XCTUnwrap(read(file.resource).value)
        XCTAssertEqual(file.size, Int64(bytes.count))
        XCTAssertTrue(Self.wait { temporary("tarchive-6-").isEmpty })
        try XCTSkipUnless(Self.files.isExecutableFile(atPath: "/usr/bin/unzip"), "needs unzip")
        try bytes.write(to: zip)
        let unzip = try Process.run(URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-q", zip.path, "-d", opened.path])
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        for (name, text) in texts { XCTAssertEqual(try String(contentsOf: opened.appendingPathComponent("Holiday/" + name), encoding: .utf8), text) }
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

    func testMediaOfTheEarlierStartStaysReadableAndEverythingBecomesEncrypted() throws {
        let fresh = MediaResourceId("fresh")
        XCTAssertEqual(Self.photoOfTheEarlierStart, Self.photo)
        XCTAssertEqual(read(Self.photoId).value, Self.photo)
        box.storeResourceData(fresh, data: Self.photo, synchronous: true)
        for id in [Self.photoId.id, fresh] {
            let path = try XCTUnwrap(box.completedResourcePath(id: id))
            XCTAssertTrue(Self.wait { Self.files.contents(atPath: path) != Self.photo }, "\(id.stringRepresentation) lies readable on the disk")
            XCTAssertEqual(MediaBoxContent.read(path: path), Self.photo)
        }
    }

    func testMediaOfTheSettingsIsEncryptedToo() throws {
        XCTAssertTrue(Self.settingsWereReady)
        let settings = Self.shared.accountManager.mediaBox, id = MediaResourceId("wallpaper")
        settings.storeResourceData(id, data: Self.photo, synchronous: true)
        let path = try XCTUnwrap(settings.completedResourcePath(id: id))
        XCTAssertNotEqual(Self.files.contents(atPath: path), Self.photo)
        XCTAssertEqual(MediaBoxContent.read(path: path), Self.photo)
    }

    func testTheTemporaryFolderIsEmptyAfterACrashAndClosedToOtherUsers() throws {
        let attributes = try Self.files.attributesOfItem(atPath: Self.crashed.temporaryFolder.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertFalse(Self.files.fileExists(atPath: Self.crashed.film.path))
        XCTAssertTrue(Self.files.fileExists(atPath: Self.crashed.note.path))
        XCTAssertTrue(Self.files.fileExists(atPath: Self.running.film.path))
    }

    func testWhatHasToBeReadableForAMomentLiesInTheTemporaryFolder() throws {
        let folder = Self.folder.appendingPathComponent("Readable"), closed = Self.crashed.temporaryFolder.path + "/"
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

    func testPlainCopiesOfACrashedStartGoAndThoseOfARunningCopyStay() {
        XCTAssertTrue(Self.hadPlainCopy)
        XCTAssertTrue(Self.wait { !Self.files.fileExists(atPath: Self.plainCopy) })
        XCTAssertTrue(Self.files.fileExists(atPath: Self.running.plainCopy))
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
        XCTAssertTrue(Self.wait(5) { (100 ..< 150).allSatisfy { !Self.files.fileExists(atPath: Self.crashed.temporaryFolder.path + "/\($0).mp4") } })
    }
}
