import Foundation
import PlatformServices
import PlatformTestSupport
import TelegramMediaImages
import XCTest
@testable import ImageCanvasUI
@testable import TelegramMedia

final class EditVideoExportFilesTests: XCTestCase {
    final class Encoder: PlatformH264Encoder {
        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? { sampleBuffer as? StandInClip.Frame }
        func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
            completion(.frame(PlatformH264Frame(data: Data(count: 1024), decoderConfiguration: Data([1]), presentationTime: Int64(buffer.presentationTime * 90000), duration: 3000, isKeyFrame: true)))
            return true
        }
        func finish() {}
        func invalidate() {}
    }

    private let encoders = PlatformMovieEncoders(picture: { _ in Encoder() }, sound: { _ in nil }, sample: { _, time in StandInClip.Frame(time.seconds) })

    private func clip(_ count: Int = 40) -> StandInClip {
        StandInClip(count: count, frameRate: 30, oddFrameDelay: 0.001)
    }

    func testAnUploadMatchesTheFileEvenWhenTheIndexOutgrowsItsSpace() throws {
        let url = temporaryFolder().appendingPathComponent("stream.mp4"), done = expectation(description: "finished")
        let clip = clip(12000), format = PlatformMovieFormat(width: 64, height: 64, look: .init())
        var upload = VideoRenderUploadState(), bytes = Data()
        func receive(_ chunk: VideoRenderUploadChunk) {
            switch chunk {
            case let .data(offset, data, false):
                XCTAssertEqual(offset, Int64(bytes.count))
                bytes.append(data)
            case let .header(data): bytes.replaceSubrange(0 ..< data.count, with: data)
            case let .data(size, data, true):
                XCTAssertEqual(size, Int64(bytes.count))
                XCTAssertTrue(data.isEmpty)
                XCTAssertFalse(bytes.isEmpty, "upload did not start during encoding")
            }
        }
        let writer = try XCTUnwrap(PortableMovieWriter(url, format, encoders, growth: { size, header in
            do { try upload.update(.progress(path: url.path, size: size, headerSize: header), finalPath: url.path, emit: receive) }
            catch { XCTFail("\(error)") }
        }))
        XCTAssertTrue(writer.appendSamples(from: clip))
        writer.finish(at: try XCTUnwrap(PlatformVideoTime(seconds: Double(clip.count) / clip.frameRate, timescale: 90000))) {
            XCTAssertTrue($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        XCTAssertGreaterThan(upload.offset, 0)
        try upload.update(.completed(true), finalPath: url.path, emit: receive)
        XCTAssertTrue(upload.isComplete)
        XCTAssertEqual(bytes, try Data(contentsOf: url))
        XCTAssertGreaterThan(try XCTUnwrap(bytes.range(of: Data("moov".utf8))).lowerBound, clip.count * 1024)
    }

    func testAFinishedVideoIsDeliveredWhileItsUploadStillReadsIt() throws {
        let folder = temporaryFolder(), rendered = folder.appendingPathComponent("rendered.mp4"), output = folder.appendingPathComponent("output.mp4")
        let video = Data(repeating: 7, count: 3 * 1024 * 1024)
        try video.write(to: rendered)
        var upload = VideoRenderUploadState(minimumSize: 0), received = Data(), move: Result<Void, Error>?
        try upload.update(.progress(path: rendered.path, size: Int64(video.count), headerSize: 1024), finalPath: output.path) { chunk in
            if case let .data(_, data, false) = chunk { received.append(data) }
            if move == nil { move = Result { try FileManager.default.moveItem(at: rendered, to: output) } }
        }
        XCTAssertNoThrow(try XCTUnwrap(move).get())
        XCTAssertEqual(received, video)
        XCTAssertEqual(try Data(contentsOf: output), video)
    }

    func testCancellingARenderOnlyRemovesItsOwnFile() throws {
        let output = temporaryFolder().appendingPathComponent("output.mp4"), renders = PendingVideoRenders()
        let info = PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, frame: { nil })
        for finished in [false, true] {
            if finished { try Data([1]).write(to: output) }
            renders.add(path: output.path, info: info, rendering: finished ? .single(.completed(true)) : .never())
            try Data([2]).write(to: output, options: .atomic)
            renders.cancel(path: output.path)
            XCTAssertEqual(try Data(contentsOf: output), Data([2]))
        }
        renders.add(path: output.path, info: info, rendering: .never())
        renders.cancel(path: output.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testReusingTheSameInfoDoesNotLetAnOlderRenderFinish() throws {
        let folder = temporaryFolder(), output = folder.appendingPathComponent("output.mp4"), renders = PendingVideoRenders()
        let info = PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, source: "/input.mp4", frame: { nil })
        let first = folder.appendingPathComponent("first.mp4"), second = folder.appendingPathComponent("second.mp4")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        var deliveries: [(PlatformMovieFile) -> Bool] = []
        for _ in 0 ..< 2 {
            renders.add(path: output.path, info: info) { deliver in
                deliveries.append(deliver)
                return .never()
            }
        }
        let original = try XCTUnwrap(PlatformMovieFile(second))
        XCTAssertFalse(deliveries[0](try XCTUnwrap(PlatformMovieFile(first))))
        try Data().write(to: second)
        XCTAssertNil(PlatformMovieFile(second))
        XCTAssertFalse(deliveries[1](original))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        try Data([2]).write(to: second, options: .atomic)
        XCTAssertFalse(deliveries[1](original))
        XCTAssertTrue(deliveries[1](try XCTUnwrap(PlatformMovieFile(second))))
        XCTAssertEqual(try Data(contentsOf: output), Data([2]))
        renders.cancel(path: output.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertFalse(deliveries[1](try XCTUnwrap(PlatformMovieFile(first))))
        for replaced in [false, true] {
            try Data([1]).write(to: first)
            try Data([2]).write(to: second)
            renders.add(path: output.path, info: info) { deliveries.append($0); return .never() }
            XCTAssertTrue(try XCTUnwrap(deliveries.last)(XCTUnwrap(PlatformMovieFile(first))))
            if replaced { try Data([3]).write(to: output, options: .atomic) }
            renders.add(path: output.path, info: info) { deliveries.append($0); return .never() }
            XCTAssertEqual(try XCTUnwrap(deliveries.last)(XCTUnwrap(PlatformMovieFile(second))), !replaced)
            XCTAssertEqual(try Data(contentsOf: output), Data([replaced ? 3 : 2]))
            renders.cancel(path: output.path)
            XCTAssertEqual(FileManager.default.fileExists(atPath: output.path), replaced)
        }
    }

    func testARemovedVideoGoesWhileItsUploadStillReadsIt() throws {
        let output = temporaryFolder().appendingPathComponent("output.mp4")
        try Data(repeating: 7, count: 1024 * 1024).write(to: output)
        var upload = VideoRenderUploadState(minimumSize: 0), removal: Result<Void, Error>?
        try upload.update(.progress(path: output.path, size: 1024 * 1024, headerSize: 1024), finalPath: output.path) { _ in
            if removal == nil { removal = Result { try FileManager.default.removeItem(at: output) } }
        }
        XCTAssertNoThrow(try XCTUnwrap(removal).get())
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testACancelledExportLeavesNoFile() throws {
        let output = temporaryFolder().appendingPathComponent("stream.mp4"), opened = expectation(description: "file opened")
        opened.assertForOverFulfill = false
        let configuration = PlatformMovieFormat(width: 64, height: 64, look: .init(), videoKilobits: 100, expectedSeconds: 2)
        let writer = try XCTUnwrap(PortableMovieWriter(output, configuration, encoders, growth: { _, _ in opened.fulfill() }))
        let clip = clip()
        XCTAssertTrue(writer.appendSamples(from: clip))
        XCTAssertEqual(clip.position, 40)
        wait(for: [opened], timeout: 10)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        writer.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        withExtendedLifetime(writer) {}
        let cancelled = expectation(description: "cancel on first upload")
        weak var active: PortableMovieWriter?
        let upload = try XCTUnwrap(PortableMovieWriter(output, configuration, encoders, growth: { _, _ in
            active?.cancel()
            cancelled.fulfill()
        }))
        active = upload
        _ = upload.appendSamples(from: self.clip())
        wait(for: [cancelled], timeout: 10)
        let deadline = Date().addingTimeInterval(5)
        while FileManager.default.fileExists(atPath: output.path), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        withExtendedLifetime(upload) {}
    }

    func testAPhotoIsSavedInAFolderWithAnyName() throws {
        let photo = try canvasBitmap(24, 12), directory = temporaryFolder("Имя 文件 100% #1 ")
        let saved = try XCTUnwrap(editImageExportToTemp(photo, directory: directory)), address = try XCTUnwrap(URL(string: saved.absoluteString))
        XCTAssertEqual(try Data(contentsOf: address).prefix(2), Data([0xff, 0xd8]))
        let standard = try XCTUnwrap(editImageExportToTemp(photo))
        defer { try? FileManager.default.removeItem(at: standard) }
        XCTAssertEqual(standard.deletingLastPathComponent().standardizedFileURL.path, FileManager.default.temporaryDirectory.standardizedFileURL.path)
    }
}
