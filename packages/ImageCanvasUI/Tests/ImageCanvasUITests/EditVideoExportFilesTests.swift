import Foundation
import MediaDecodeXPC
import PlatformServices
import PlatformTestSupport
import TelegramMediaImages
import XCTest
@testable import ImageCanvasUI
@testable import TelegramMedia

final class EditVideoExportFilesTests: XCTestCase {
    private final class Picture: PlatformVideoBuffer {
        let presentationTime: Double
        init(_ presentationTime: Double) { self.presentationTime = presentationTime }
    }

    private final class Encoder: PlatformH264Encoder {
        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? { sampleBuffer as? Picture }
        func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
            completion(.frame(PlatformH264Frame(data: Data(count: 1024), decoderConfiguration: Data([1]), presentationTime: Int64(buffer.presentationTime * 90000), duration: 3000, isKeyFrame: true)))
            return true
        }
        func finish() {}
        func invalidate() {}
    }

    private func folder(_ name: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAFinishedVideoIsDeliveredWhileItsUploadStillReadsIt() throws {
        let folder = try folder(), rendered = folder.appendingPathComponent("rendered.mp4"), output = folder.appendingPathComponent("output.mp4")
        let video = Data(repeating: 7, count: 3 * 1024 * 1024)
        try video.write(to: rendered)
        var upload = VideoRenderUploadState(minimumSize: 0), received = Data(), move: Result<Void, Error>?
        try upload.update(.progress(path: rendered.path, size: Int64(video.count), headerSize: 1024), finalPath: output.path) { chunk in
            if case let .data(_, data) = chunk { received.append(data) }
            if move == nil { move = Result { try FileManager.default.moveItem(at: rendered, to: output) } }
        }
        XCTAssertNoThrow(try XCTUnwrap(move).get())
        XCTAssertEqual(received, video)
        XCTAssertEqual(try Data(contentsOf: output), video)
    }

    func testARemovedVideoGoesWhileItsUploadStillReadsIt() throws {
        let output = try folder().appendingPathComponent("output.mp4")
        try Data(repeating: 7, count: 1024 * 1024).write(to: output)
        var upload = VideoRenderUploadState(minimumSize: 0), removal: Result<Void, Error>?
        try upload.update(.progress(path: output.path, size: 1024 * 1024, headerSize: 1024), finalPath: output.path) { _ in
            if removal == nil { removal = Result { try FileManager.default.removeItem(at: output) } }
        }
        XCTAssertNoThrow(try XCTUnwrap(removal).get())
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testACancelledExportLeavesNoFile() throws {
        let output = try folder().appendingPathComponent("stream.mp4"), opened = expectation(description: "file opened")
        opened.assertForOverFulfill = false
        let writer = EditVideoStreamingWriter(expectedDuration: 2) { _ in Encoder() }
        let configuration = EditVideoStreamingConfiguration(videoBitRate: 100_000, audioBitRate: 64000, audioChannels: 2, dimensions: CGSize(width: 64, height: 64), frameRate: 30)
        writer.setup(configuration: configuration, outputPath: output.path)
        writer.onFileGrowth = { _, _ in opened.fulfill() }
        XCTAssertTrue(writer.startWriting())
        writer.startSession(at: 0)
        for index in 0 ..< 40 { XCTAssertTrue(writer.appendVideoBuffer(Picture(Double(index) / 30))) }
        wait(for: [opened], timeout: 10)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: output)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !FileManager.default.fileExists(atPath: output.path) }, object: nil)], timeout: 5)
        withExtendedLifetime(writer) {}
    }

    func testACancelledExportStopsWaitingForItsEncoder() throws {
        let previous = Platform.current, helpers = HeadlessIsolatedHelpers(), films = StandInFilms(), times = try [0, 1].map { try XCTUnwrap(PlatformVideoTime(seconds: $0, timescale: 600)) }
        defer { Platform.install(previous) }
        films.film = PlatformMediaContents(duration: times[1], picture: .init(start: times[0], duration: times[1], size: CGSize(width: 64, height: 64), frameRate: 30))
        helpers.handle(IsolatedHelper.mediaDecode.name) { $1(.message(IsolatedInlineBulk.message(head: MediaDecodeReply(.busy).data, bulk: Data()))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers, films: films))
        let spec = EditVideoRenderSpec(url: URL(fileURLWithPath: "/film.mp4"), trimStart: 0, trimEnd: 1, isMuted: true, tools: [.contrast: 20])
        let export = EditVideoExport.exportProgressively(spec, to: try folder().appendingPathComponent("output.mp4")).start()
        let asked = { helpers.receivedPayloads(of: IsolatedHelper.mediaDecode.name).count }
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in asked() > 2 }, object: nil)], timeout: 10)
        export.dispose()
        Thread.sleep(forTimeInterval: 0.1)
        let before = asked()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(asked(), before)
    }

    func testAPhotoIsSavedInAFolderWithAnyName() throws {
        let photo = try canvasBitmap(24, 12), directory = try folder("Имя \(UUID().uuidString) 文件 100% #1")
        let saved = try XCTUnwrap(editImageExportToTemp(photo, directory: directory)), address = try XCTUnwrap(URL(string: saved.absoluteString))
        XCTAssertEqual(try Data(contentsOf: address).prefix(2), Data([0xff, 0xd8]))
        let standard = try XCTUnwrap(editImageExportToTemp(photo))
        defer { try? FileManager.default.removeItem(at: standard) }
        XCTAssertEqual(standard.deletingLastPathComponent().standardizedFileURL.path, FileManager.default.temporaryDirectory.standardizedFileURL.path)
    }
}
