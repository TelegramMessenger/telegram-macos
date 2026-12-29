import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMediaResources
import XCTest

final class MapServerPictureTests: XCTestCase {
    private static let folder: URL = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("map-server-picture-" + UUID().uuidString)
        EngineTempBox.initializeShared(basePath: root.path, processType: "tests", launchSpecificId: 2)
        return root
    }()

    private let point = MapSnapshotServerPoint(accessHash: -7_000_000_000_000_001, accuracyRadius: 25)
    private let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])

    override func setUp() {
        _ = Self.folder
        MapSnapshotMediaResource.server = nil
    }

    override func tearDown() {
        MapSnapshotMediaResource.server = nil
    }

    private func resource(width: Int32 = 640, height: Int32 = 240, zoom: Int32 = 15, point: MapSnapshotServerPoint?) -> MapSnapshotMediaResource {
        MapSnapshotMediaResource(latitude: 52.52, longitude: 13.405, width: width, height: height, zoom: zoom, serverPoint: point)
    }

    private func coded(_ resource: MapSnapshotMediaResource) -> MapSnapshotMediaResource {
        let encoder = EnginePostboxEncoder()
        resource.encode(encoder)
        return MapSnapshotMediaResource(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: encoder.makeData())))
    }

    func testThePictureIsAskedAtScaleTwoInHalfTheSize() {
        XCTAssertEqual(resource(point: point).serverPictureSize, MapServerPictureSize(width: 320, height: 120, zoom: 15, scale: 2))
        XCTAssertEqual(resource(width: 641, height: 241, point: point).serverPictureSize, MapServerPictureSize(width: 321, height: 121, zoom: 15, scale: 2))
        XCTAssertEqual(resource(width: 2048, height: 2048, point: point).serverPictureSize, MapServerPictureSize(width: 1024, height: 1024, zoom: 15, scale: 2))
        XCTAssertEqual(resource(width: 2049, height: 600, point: point).serverPictureSize, MapServerPictureSize(width: 683, height: 200, zoom: 15, scale: 3))
    }

    func testWhatTheServerDoesNotAllowIsBroughtIntoTheLimitsOrRefused() {
        XCTAssertEqual(resource(width: 4, height: 4, point: point).serverPictureSize, MapServerPictureSize(width: 16, height: 16, zoom: 15, scale: 2))
        XCTAssertEqual(resource(width: 9000, height: 3000, point: point).serverPictureSize, MapServerPictureSize(width: 1024, height: 341, zoom: 15, scale: 3))
        XCTAssertEqual(resource(zoom: 8, point: point).serverPictureSize?.zoom, 13)
        XCTAssertEqual(resource(zoom: 21, point: point).serverPictureSize?.zoom, 20)
        XCTAssertNil(resource(width: 0, point: point).serverPictureSize)
        XCTAssertNil(resource(height: -1, point: point).serverPictureSize)
        XCTAssertNotNil(resource(width: .max, height: .max, point: point).serverPictureSize)
        for width in stride(from: Int32(1), through: 10_000, by: 97) {
            for height in [Int32(1), 16, 240, 3333, 10_000] {
                for zoom in [Int32(-1), 0, 13, 15, 20, 30] {
                    let size = try! XCTUnwrap(resource(width: width, height: height, zoom: zoom, point: point).serverPictureSize)
                    XCTAssertTrue((16 ... 1024).contains(size.width) && (16 ... 1024).contains(size.height) && (13 ... 20).contains(size.zoom) && (1 ... 3).contains(size.scale), "\(width)x\(height) z\(zoom)")
                }
            }
        }
    }

    func testTheHashSurvivesEncodeAndDecodeAndAnOldRecordHasNone() {
        let decoded = coded(resource(point: point))
        XCTAssertEqual(decoded.serverPoint, point)
        XCTAssertEqual(coded(resource(point: MapSnapshotServerPoint(accessHash: 1, accuracyRadius: nil))).serverPoint, MapSnapshotServerPoint(accessHash: 1, accuracyRadius: nil))
        let old = EnginePostboxEncoder()
        old.encodeDouble(52.52, forKey: "lt")
        old.encodeDouble(13.405, forKey: "ln")
        old.encodeInt32(640, forKey: "w")
        old.encodeInt32(240, forKey: "h")
        old.encodeInt32(15, forKey: "z")
        XCTAssertNil(MapSnapshotMediaResource(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: old.makeData()))).serverPoint)
        let plain = EnginePostboxEncoder()
        resource(point: nil).encode(plain)
        XCTAssertEqual(plain.makeData(), old.makeData(), "a place without a hash is written as before")
    }

    func testTheHashIsNotPartOfTheCacheKey() {
        XCTAssertEqual(resource(point: point).id.stringRepresentation, "map-52.52-13.405-640x240-15")
        XCTAssertEqual(resource(point: nil).id.stringRepresentation, resource(point: point).id.stringRepresentation)
        XCTAssertFalse(resource(point: nil).isEqual(to: resource(point: point)))
        XCTAssertTrue(resource(point: point).isEqual(to: resource(point: point)))
    }

    func testWithoutHooksAPlaceNeverCarriesAHash() {
        let map = TelegramMediaMap(latitude: 52.52, longitude: 13.405, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertNil(MapSnapshotMediaResource(map: map, width: 640, height: 240, zoom: 15).serverPoint)
        MapSnapshotMediaResource.server = ({ [point] _ in point }, { _, _, _ in .single(nil) })
        let installed = MapSnapshotMediaResource(map: map, width: 640, height: 240, zoom: 15)
        XCTAssertEqual(installed.serverPoint, point)
        XCTAssertEqual(installed.latitude, 52.52)
        XCTAssertEqual(installed.id.stringRepresentation, "map-52.52-13.405-640x240-15")
    }

    private func fetched(_ resource: MapSnapshotMediaResource, server: ((MapSnapshotMediaResource, MapSnapshotServerPoint) -> Signal<Data?, NoError>)?, platformReply: Data?) -> (files: [Data], completed: Bool, platformAsked: Int) {
        var files: [Data] = [], completed = false, platformAsked = 0
        let finished = expectation(description: "completed")
        let disposable = fetchMapSnapshotResource(resource: resource, serverPicture: server) { _, completion in
            platformAsked += 1
            DispatchQueue.global().async { completion(platformReply) }
            return PlatformBlockObservation {}
        }.start(next: { value in
            guard case let .tempFile(file) = value else { return XCTFail("Expected a temporary file") }
            files.append((try? Data(contentsOf: URL(fileURLWithPath: file.path))) ?? Data())
            EngineTempBox.shared.dispose(file)
        }, completed: {
            completed = true
            finished.fulfill()
        })
        wait(for: [finished], timeout: 5)
        disposable.dispose()
        return (files, completed, platformAsked)
    }

    func testAPictureFromTheServerIsDeliveredOnceAndThePlatformIsNotAsked() {
        var asked = 0
        let result = fetched(resource(point: point), server: { resource, asked_ in
            asked += 1
            XCTAssertEqual(asked_, self.point)
            return .single(self.jpeg)
        }, platformReply: Data([1]))
        XCTAssertEqual(result.files, [jpeg])
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(result.platformAsked, 0)
    }

    func testARefusalLeavesTheFieldAsItWasAndAsksTheServerOnlyOnce() {
        var asked = 0
        let refused = fetched(resource(point: point), server: { _, _ in
            asked += 1
            return .single(nil)
        }, platformReply: nil)
        XCTAssertEqual(refused.files, [])
        XCTAssertTrue(refused.completed)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(refused.platformAsked, 1, "the platform is asked once, as for a place without a hash")
        let empty = fetched(resource(point: point), server: { _, _ in .single(Data()) }, platformReply: nil)
        XCTAssertEqual(empty.files, [])
        XCTAssertEqual(empty.platformAsked, 1)
    }

    func testAPlaceWithoutAHashOrWithoutHooksNeverAsksTheServer() {
        let fail: (MapSnapshotMediaResource, MapSnapshotServerPoint) -> Signal<Data?, NoError> = { _, _ in XCTFail("The server was asked"); return .single(nil) }
        let plain = fetched(resource(point: nil), server: fail, platformReply: jpeg)
        XCTAssertEqual(plain.files, [jpeg])
        XCTAssertEqual(plain.platformAsked, 1)
        let mac = fetched(resource(point: point), server: nil, platformReply: jpeg)
        XCTAssertEqual(mac.files, [jpeg], "the Mac path is the platform's picture alone")
        XCTAssertEqual(mac.platformAsked, 1)
        let invalid = fetched(resource(width: 0, point: point), server: fail, platformReply: jpeg)
        XCTAssertEqual(invalid.files, [])
        XCTAssertEqual(invalid.platformAsked, 0)
    }

    func testAServerThatNeverAnswersEndsWithTheDisposal() {
        let started = expectation(description: "started"), ended = expectation(description: "ended")
        let disposable = fetchMapSnapshotResource(resource: resource(point: point), serverPicture: { _, _ in
            Signal { _ in
                started.fulfill()
                return ActionDisposable { ended.fulfill() }
            }
        }) { _, _ in
            XCTFail("The platform was asked")
            return PlatformBlockObservation {}
        }.start(next: { _ in XCTFail("Unexpected file") }, completed: { XCTFail("Completed after disposal") })
        wait(for: [started], timeout: 5)
        disposable.dispose()
        wait(for: [ended], timeout: 5)
    }
}
