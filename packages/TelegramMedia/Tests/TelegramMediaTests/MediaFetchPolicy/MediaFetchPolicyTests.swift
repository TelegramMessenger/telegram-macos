import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import TelegramMedia

final class MediaFetchPolicyTests: XCTestCase {
    func testSavedCopyValidityAndMessageFetchCategory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        try Data(repeating: 1, count: 10).write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        let ts = Int32((try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)).timeIntervalSince1970)
        let id = MediaId(namespace: 0, id: 7)
        func paths(size: Int64, mod: Int32, path: String = url.path) -> DownloadedFilesPaths {
            DownloadedFilesPaths(paths: [DownloadedPath(id: id, downloadedPath: path, size: size, lastModified: mod)])
        }
        XCTAssertEqual(validDownloadedPath(paths(size: 10, mod: ts), id), url.path)
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts), MediaId(namespace: 0, id: 8)))
        XCTAssertNil(validDownloadedPath(paths(size: 11, mod: ts), id))
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts - 1), id))
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts, path: url.path + ".missing"), id))

        let messageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: 0, id: 10)
        let cases: [(TelegramMediaFile, MediaFetchCategory)] = [
            (makeTestFile(id: 1, namespace: Namespaces.Media.CloudFile, mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]), .voice),
            (makeTestFile(id: 2, namespace: Namespaces.Media.CloudFile, mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]), .voice),
            (makeTestFile(id: 3, namespace: Namespaces.Media.CloudFile, mimeType: "video/mp4", attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]), .animation),
            (makeTestFile(id: 4, namespace: Namespaces.Media.CloudFile, mimeType: "application/pdf", attributes: [.FileName(fileName: "doc.pdf")]), .file),
        ]
        for (file, exp) in cases {
            var queried: [MediaFetchCategory] = []
            _ = resolveChatMessageFileStatus(messageId: messageId, file: file, useVideoThumb: false) { cat, _, _ in queried.append(cat); return .single(.Fetching(isActive: false, progress: 0.5)) }.start()
            XCTAssertEqual(queried, [exp])
        }
    }

    func testExplicitSaveReachesDownloadsInLockdownAndKeepsEveryFile() throws {
        ensureTestTempBox()
        let keys = ["lockdown_mode_enabled", "lockdown_mode_rule_riskyFiles"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        UserDefaults.standard.set(true, forKey: keys[0]); UserDefaults.standard.set("ask", forKey: keys[1])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer {
            for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
            Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        }
        func read<T>(_ signal: Signal<T, NoError>) throws -> T {
            var value: T?
            let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
            defer { request.dispose() }
            XCTAssertTrue(waitUntil { value != nil })
            return try XCTUnwrap(value)
        }

        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let opened = openPostbox(basePath: root.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try read(opened |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) }; return .complete() })
        try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(downloads.path) })
        let file = makeTestFile(id: 21, mimeType: "image/jpeg", attributes: [.FileName(fileName: "photo.jpg")])
        let script = makeTestFile(id: 22, mimeType: "video/mp4", attributes: [.FileName(fileName: "run.sh")])
        for item in [file, script] { postbox.mediaBox.storeResourceData(item.resource.id, data: Data("photo".utf8), synchronous: true) }

        let destination = downloads.appendingPathComponent("photo.jpg").path
        XCTAssertNotEqual(try read(copyToDownloads(file, postbox: postbox)), destination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination))
        XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox, saveAnyway: true)), destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination))
        XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox)), destination)
        XCTAssertNotNil(try read(copyToDownloads(script, postbox: postbox, saveAnyway: true)))
        let savedScript = downloads.appendingPathComponent("run.sh")
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedScript.path))

        #if os(macOS)
        func isMarked(_ url: URL) throws -> Bool {
            try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil
        }
        #endif
        UserDefaults.standard.set(false, forKey: keys[0])
        XCTAssertEqual(try read(copyToDownloads(script, postbox: postbox, saveAnyway: true)), savedScript.path)
        XCTAssertEqual(try read(copyToDownloads(script, postbox: postbox)), savedScript.path)
        #if os(macOS)
        XCTAssertEqual(removexattr(savedScript.path, "com.apple.quarantine", 0), 0)
        #endif
        UserDefaults.standard.set(true, forKey: keys[0])
        let copy = URL(fileURLWithPath: try XCTUnwrap(read(copyToDownloads(script, postbox: postbox))))
        XCTAssertNotEqual(copy.path, savedScript.path)
        XCTAssertEqual(try Data(contentsOf: copy), Data("photo".utf8))
        #if os(macOS)
        XCTAssertTrue(try isMarked(copy))
        XCTAssertFalse(try isMarked(savedScript))
        #endif
        XCTAssertEqual(try read(copyToDownloads(script, postbox: postbox, automatic: true)), savedScript.path)
        UserDefaults.standard.set("never", forKey: keys[1])
        XCTAssertNil(try read(copyToDownloads(script, postbox: postbox)))
        UserDefaults.standard.set(false, forKey: keys[0])
        XCTAssertEqual(try read(copyToDownloads(script, postbox: postbox)), savedScript.path)

        postbox.mediaBox.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 7, key: Data(repeating: 5, count: 32)) }
        postbox.mediaBox.encryptWrites = true
        let present = try FileManager.default.contentsOfDirectory(atPath: downloads.path).count
        for round in 1...20 {
            let files = [0, 1].map { makeTestFile(id: Int64(100 + round * 2 + $0), attributes: [.FileName(fileName: "report.pdf")]) }
            for file in files { postbox.mediaBox.storeResourceData(file.resource.id, data: Data(repeating: UInt8(file.fileId.id), count: 300_000), synchronous: true) }
            let copies = try read(combineLatest(copyToDownloads(files[0], postbox: postbox), copyToDownloads(files[1], postbox: postbox, automatic: true)))
            for (file, path) in zip(files, [copies.0, copies.1]) {
                let copy = URL(fileURLWithPath: try XCTUnwrap(path))
                XCTAssertEqual(try Data(contentsOf: copy), Data(repeating: UInt8(file.fileId.id), count: 300_000))
                #if os(macOS)
                XCTAssertNotNil(try copy.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
                #endif
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path).count, present + round * 2)
        }
    }

    func testSaveAsKeepsAFileThatTakesTheNameMeanwhile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source"), own = Data("own".utf8), received = Data("received".utf8)
        try received.write(to: source)
        for round in 0..<200 {
            let url = folder.appendingPathComponent("\(round).pdf")
            let destination = try SaveMediaDestination(url: url)
            let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
            var created = false
            Thread.detachNewThread {
                started.signal()
                usleep(UInt32(round % 100) * 10)
                created = (try? own.write(to: url, options: .withoutOverwriting)) != nil
                finished.signal()
            }
            started.wait()
            let saved = (try? destination.copy(from: source.path)) != nil
            finished.wait()
            XCTAssertNotEqual(created, saved)
            XCTAssertEqual(try Data(contentsOf: url), created ? own : received)
        }
    }
}
