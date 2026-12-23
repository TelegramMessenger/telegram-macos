import Foundation
import PlatformServices
import XCTest

final class DesktopMapSnapshotsTests: XCTestCase {
    private final class Tiles: DesktopMapTileTransport {
        private let lock = NSLock()
        private var cancelled: Set<DesktopMapTile> = []
        var cancellationCount: Int { lock.withLock { cancelled.count } }
        var replies: [DesktopMapTile: ([UInt8]?) -> Void] = [:]
        var synchronous = false

        func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
            replies[tile] = completion
            if synchronous { completion(Self.image(tile)) }
            return PlatformBlockObservation {
                _ = self.lock.withLock { self.cancelled.insert(tile) }
                completion(nil)
            }
        }

        static func image(_ tile: DesktopMapTile) -> [UInt8] {
            var bytes = [UInt8]()
            bytes.reserveCapacity(256 * 256 * 4)
            for y in 0..<256 {
                for x in 0..<256 {
                    bytes.append(UInt8(truncatingIfNeeded: tile.x))
                    bytes.append(UInt8(truncatingIfNeeded: tile.y))
                    bytes.append(UInt8(x))
                    bytes.append(UInt8(y))
                }
            }
            return bytes
        }
    }

    private let jpeg = Data([255, 216, 1, 255, 217])
    private let tiles = Tiles()

    private func request(_ longitude: Double = 0, latitude: Double = 0, span: Double = 0.5, side: Double = 2.2) -> PlatformMapSnapshotRequest {
        PlatformMapSnapshotRequest(latitude: latitude, longitude: longitude, span: span, size: CGSize(width: side, height: side))!
    }

    private func provider() -> DesktopMapSnapshots {
        DesktopMapSnapshots(transport: tiles, encodeJPEG: { [jpeg] _, _, _, _ in jpeg }, deliver: { $0() })
    }

    func testAntimeridianCropAndBackgroundDelivery() {
        var grids: [Set<DesktopMapTile>] = []
        var firstColumns: [[UInt8]] = []
        for longitude in [-180.0, 180.0] {
            let source = Tiles()
            let service = DesktopMapSnapshots(transport: source) { pixels, width, height, quality in
                XCTAssertEqual(width, 2)
                XCTAssertEqual(height, 2)
                XCTAssertEqual(quality, 0.7)
                XCTAssertEqual(pixels, [
                    3, 1, 255, 255, 0, 1, 0, 255,
                    3, 2, 255, 0, 0, 2, 0, 0
                ])
                return self.jpeg
            }
            let done = expectation(description: "JPEG")
            done.assertForOverFulfill = true
            let observation = service.jpeg(request(longitude)) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result, self.jpeg)
                done.fulfill()
            }
            XCTAssertEqual(source.replies.count, 4)
            for (tile, reply) in source.replies {
                XCTAssertEqual(tile.zoom, 2)
                reply(Tiles.image(tile))
                reply(nil)
            }
            withExtendedLifetime(observation) { wait(for: [done], timeout: 5) }

            let wide = PlatformMapSnapshotRequest(latitude: 0, longitude: longitude, span: 0.003, size: CGSize(width: 641, height: 264))!
            let wideSource = Tiles()
            wideSource.synchronous = true
            let wideService = DesktopMapSnapshots(transport: wideSource, encodeJPEG: { pixels, width, height, _ in
                XCTAssertEqual(width, 641)
                XCTAssertEqual(height, 264)
                XCTAssertEqual(pixels[2], 192)
                firstColumns.append(stride(from: 0, to: pixels.count, by: width * 4).flatMap { pixels[$0..<($0 + 4)] })
                return self.jpeg
            }, deliver: { $0() })
            _ = wideService.jpeg(wide) { XCTAssertEqual($0, self.jpeg) }
            grids.append(Set(wideSource.replies.keys))
        }
        XCTAssertEqual(grids.first, grids.last)
        XCTAssertEqual(firstColumns.count, 2)
        XCTAssertEqual(firstColumns.first, firstColumns.last)
    }

    func testPolarRowsAndLatitudeLimitedZoom() {
        for latitude in [90.0, -90.0] {
            let source = Tiles()
            source.synchronous = true
            let service = DesktopMapSnapshots(transport: source, encodeJPEG: { pixels, _, _, _ in
                XCTAssertEqual(pixels[3], latitude > 0 ? 0 : 128)
                XCTAssertEqual(pixels.last, latitude > 0 ? 127 : 255)
                return self.jpeg
            }, deliver: { $0() })
            var results: [Data?] = []
            _ = service.jpeg(request(latitude: latitude, span: 10, side: 256)) { results.append($0) }
            XCTAssertEqual(results, [jpeg])
            XCTAssertEqual(source.replies.count, 2)
            for tile in source.replies.keys {
                XCTAssertEqual(tile.zoom, 5)
                XCTAssertEqual(tile.y, latitude > 0 ? 0 : 31)
            }
        }
        let observation = provider().jpeg(request(latitude: 80, span: 10, side: 256)) { _ in XCTFail() }
        XCTAssertEqual(Set(tiles.replies.keys.map(\.zoom)), [2])
        observation.cancel()
    }

    func testRepeatedWorldUsesOneTile() {
        tiles.synchronous = true
        let service = DesktopMapSnapshots(transport: tiles, encodeJPEG: { bytes, _, _, _ in
            XCTAssertEqual(bytes[2], 255)
            XCTAssertEqual(bytes[6], 0)
            XCTAssertEqual(bytes[257 * 4 + 2], 0)
            return self.jpeg
        }, deliver: { $0() })
        let wide = PlatformMapSnapshotRequest(latitude: 0, longitude: 0, span: 180, size: CGSize(width: 258, height: 2))!
        _ = service.jpeg(wide) { XCTAssertEqual($0, self.jpeg) }
        XCTAssertEqual(tiles.replies.count, 1)
        XCTAssertEqual(tiles.replies.keys.first?.zoom, 0)
    }

    func testFailedOrShortTileCancelsOthersAndIgnoresLateReplies() {
        for invalid: [UInt8]? in [nil, [1, 2, 3]] {
            let source = Tiles()
            let service = DesktopMapSnapshots(transport: source, encodeJPEG: { _, _, _, _ in XCTFail(); return nil }, deliver: { $0() })
            var results: [Data?] = []
            let observation = service.jpeg(request()) { results.append($0) }
            source.replies.values.first?(invalid)
            XCTAssertEqual(source.cancellationCount, 4)
            for reply in source.replies.values { reply(nil) }
            XCTAssertEqual(results, [nil])
            observation.cancel()
        }
    }

    func testCancelBeforeOrDuringReplies() {
        for count in [0, 1] {
            let source = Tiles()
            let service = DesktopMapSnapshots(transport: source, encodeJPEG: { _, _, _, _ in XCTFail(); return nil }, deliver: { $0() })
            let observation = service.jpeg(request()) { _ in XCTFail() }
            for (tile, reply) in source.replies.prefix(count) { reply(Tiles.image(tile)) }
            observation.cancel()
            observation.cancel()
            XCTAssertEqual(source.cancellationCount, 4)
            for reply in source.replies.values { reply(nil) }
        }
    }

    func testCancelWhileDeliveryQueued() {
        tiles.synchronous = true
        var queued: (() -> Void)?
        let service = DesktopMapSnapshots(transport: tiles, encodeJPEG: { _, _, _, _ in self.jpeg }, deliver: { queued = $0 })
        let observation = service.jpeg(request(span: 0.00000001)) { _ in XCTFail() }
        XCTAssertEqual(tiles.replies.keys.first?.zoom, 19)
        XCTAssertNotNil(queued)
        observation.cancel()
        queued?()
    }

    func testConcurrentRepliesAndEncoderFailure() {
        let service = DesktopMapSnapshots(transport: tiles, encodeJPEG: { _, _, _, _ in nil }, deliver: { $0() })
        var results: [Data?] = []
        let observation = service.jpeg(request()) { results.append($0) }
        let replies = Array(tiles.replies)
        DispatchQueue.concurrentPerform(iterations: replies.count) { i in
            let (tile, reply) = replies[i]
            reply(Tiles.image(tile))
        }
        XCTAssertEqual(results, [nil])
        observation.cancel()
    }
}
