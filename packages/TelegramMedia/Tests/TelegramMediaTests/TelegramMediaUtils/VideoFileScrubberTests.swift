import Foundation
import LoomCore
import MediaDecodeXPC
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class VideoFileScrubberTests: XCTestCase {
    private func strip(pictures: Int64) throws -> [[Int]] {
        let helpers = HeadlessIsolatedHelpers(), previous = Platform.current, film = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".webm")
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        try Data("a film".utf8).write(to: film)
        defer {
            Platform.install(previous)
            try? FileManager.default.removeItem(at: film)
        }
        let lock = NSLock()
        var second: Int64 = 0
        helpers.handle(IsolatedHelper.mediaDecode.name) { request, answer in
            guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else { return answer(.failure(.malformedInput)) }
            lock.lock()
            defer { lock.unlock() }
            var reply = MediaDecodeReply(.done), picture: MediaPlaneBuffer?
            switch command {
            case .open: reply = MediaDecodeReply(.opened, info: [16, 8, 0, 0, 10, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 8))
            case .read where second < pictures:
                second += 1
                reply = MediaDecodeReply(.frame, values: [second - 1, 1, 1, second, 1, 1, 1, 0, 0])
                picture = MediaPlaneBuffer(format: .videoRange, width: 16, height: 8, bytes: [UInt8](repeating: UInt8(16 + second * 20), count: 128) + [UInt8](repeating: 128, count: 64))
            case .read: reply = MediaDecodeReply(.ended)
            case let .seek(_, value, timescale, _): (second, reply) = (value / Int64(timescale), MediaDecodeReply(.sought))
            default: break
            }
            answer(.message(MediaDecodeFrames.message(reply, picture)))
        }
        let done = expectation(description: "strip")
        var strips: [[Int]] = []
        let disposable = videoFileScrubberThumbs(path: film.path, size: CGSize(width: 16, height: 8), count: 5).start(next: { images, _ in strips.append(images.map { Int($0.pixels[0]) }) }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 20)
        return strips
    }

    func testEveryPlaceOfTheStripHasItsOwnPictureAndAFilmThatEndsEarlyKeepsItsPictures() throws {
        let strips = try strip(pictures: 10), short = try strip(pictures: 5)
        XCTAssertEqual(strips.map(\.count), [5, 5, 5, 5, 5])
        XCTAssertEqual(strips.last?.sorted(), strips.last)
        XCTAssertEqual(strips.last.map { Set($0).count }, 5)
        XCTAssertEqual(short.last?.count, 5)
        XCTAssertEqual(short.last?.prefix(3), strips.last?.prefix(3))
    }
}
