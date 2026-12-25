import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsMapSnapshotsTests: XCTestCase {
    private final class Tiles: DesktopMapTileTransport {
        private let lock = NSLock()
        private var cancelled: Set<DesktopMapTile> = []
        var cancellationCount: Int { lock.withLock { cancelled.count } }
        var replies: [DesktopMapTile: ([UInt8]?) -> Void] = [:]

        func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
            replies[tile] = completion
            return PlatformBlockObservation {
                _ = self.lock.withLock { self.cancelled.insert(tile) }
                completion(nil)
            }
        }
    }

    private let jpeg = Data([255, 216, 1, 255, 217])

    private func request() -> PlatformMapSnapshotRequest? {
        PlatformMapSnapshotRequest(latitude: 0, longitude: 0, span: 0.5, size: CGSize(width: 2.2, height: 2.2))
    }

    private func image(_ tile: DesktopMapTile) -> [UInt8] {
        (0..<(256 * 256)).flatMap { _ in [UInt8(truncatingIfNeeded: tile.x), UInt8(truncatingIfNeeded: tile.y), 0, 255] }
    }

    func testSnapshotStitchesTheTilesAndIsDeliveredOffTheMainThread() throws {
        let tiles = Tiles()
        let snapshots = DesktopMapSnapshots(transport: tiles, encodeJPEG: { pixels, width, height, quality in
            XCTAssertEqual(width, 2)
            XCTAssertEqual(height, 2)
            XCTAssertEqual(quality, 0.7)
            XCTAssertEqual(pixels, [
                1, 1, 0, 255, 2, 1, 0, 255,
                1, 2, 0, 255, 2, 2, 0, 255
            ])
            return self.jpeg
        })
        let previous = Platform.current
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(mapSnapshots: snapshots))
        let done = expectation(description: "JPEG")
        done.assertForOverFulfill = true
        let observation = Platform.current.mapSnapshots.jpeg(try XCTUnwrap(request())) { result in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(result, self.jpeg)
            done.fulfill()
        }
        XCTAssertEqual(tiles.replies.count, 4)
        for (tile, reply) in tiles.replies {
            XCTAssertEqual(tile.zoom, 2)
            reply(self.image(tile))
            reply(nil)
        }
        withExtendedLifetime(observation) { wait(for: [done], timeout: 5) }
    }

    func testAFailedTileCancelsTheOthersAndAnswersNilOnce() throws {
        let tiles = Tiles()
        let snapshots = DesktopMapSnapshots(transport: tiles, encodeJPEG: { _, _, _, _ in
            XCTFail()
            return nil
        }, deliver: { $0() })
        var results: [Data?] = []
        let observation = snapshots.jpeg(try XCTUnwrap(request())) { results.append($0) }
        tiles.replies.values.first?(nil)
        XCTAssertEqual(tiles.cancellationCount, 4)
        for reply in tiles.replies.values { reply(image(tiles.replies.keys.first!)) }
        XCTAssertEqual(results, [nil])
        observation.cancel()
    }

    func testCancellingBeforeTheTilesArriveCancelsEveryRequest() throws {
        let tiles = Tiles()
        let snapshots = DesktopMapSnapshots(transport: tiles, encodeJPEG: { _, _, _, _ in
            XCTFail()
            return nil
        }, deliver: { $0() })
        let observation = snapshots.jpeg(try XCTUnwrap(request())) { _ in XCTFail() }
        observation.cancel()
        XCTAssertEqual(tiles.cancellationCount, 4)
        for (tile, reply) in tiles.replies { reply(image(tile)) }
    }
}
