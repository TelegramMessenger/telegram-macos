import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
@testable import TelegramStart
import XCTest

final class MapPictureHooksTests: XCTestCase {
    private let serverHash: Int64 = -7_000_000_000_000_001
    private let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])

    override func setUp() { StartMapPictures.forgetMisses() }

    override func tearDown() { StartMapPictures.now = { Date() } }

    private func place(serverHash: Int64? = nil, accuracyRadius: Int32? = nil, width: Int32 = 640, height: Int32 = 240) -> (MapSnapshotMediaResource, MapSnapshotServerPoint) {
        let point = MapSnapshotServerPoint(accessHash: serverHash ?? self.serverHash, accuracyRadius: accuracyRadius)
        return (MapSnapshotMediaResource(latitude: 52.52, longitude: 13.405, width: width, height: height, zoom: 15, serverPoint: point), point)
    }

    private func answer(_ signal: Signal<Data?, NoError>) -> Data?? {
        var result: Data??
        _ = (signal |> take(1)).start(next: { result = .some($0) })
        return result
    }

    func testTheHashOfAMapReachesThePlaceAndAMapWithoutOneGivesNone() {
        let with = TelegramMediaMap(latitude: 52.52, longitude: 13.405, heading: nil, accuracyRadius: 25, venue: nil, accessHash: serverHash)
        XCTAssertEqual(StartMapPictures.serverPoint(with), MapSnapshotServerPoint(accessHash: serverHash, accuracyRadius: 25))
        XCTAssertNil(StartMapPictures.serverPoint(TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)))
        XCTAssertNil(StartMapPictures.serverPoint(TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: 0.5, venue: nil, accessHash: serverHash)), "a radius that is not whole is not the one the hash was made for")
        let hooks = StartMapPictures.hooks()
        XCTAssertEqual(hooks.serverPoint(with), MapSnapshotServerPoint(accessHash: serverHash, accuracyRadius: 25))
    }

    func testTheRequestCarriesThePointTheHashAndTheSizeOfThePicture() throws {
        let (resource, point) = place(accuracyRadius: 25)
        let request = try XCTUnwrap(StartMapPictures.request(resource, point))
        XCTAssertEqual([request.latitude, request.longitude], [52.52, 13.405])
        XCTAssertEqual(request.accessHash, serverHash)
        XCTAssertEqual(request.accuracyRadius, 25)
        XCTAssertEqual([request.width, request.height, request.zoom, request.scale], [320, 120, 15, 2])
        XCTAssertNil(StartMapPictures.request(place(width: 0).0, point))
        let outside = MapSnapshotMediaResource(latitude: 95, longitude: 13.405, width: 640, height: 240, zoom: 15, serverPoint: point)
        XCTAssertNil(StartMapPictures.request(outside, point))
    }

    func testTheServerIsAskedOnceAndItsPictureIsPassedOn() {
        let (resource, point) = place()
        var asked: [TelegramMediaResource] = []
        let picture = answer(StartMapPictures.picture(resource, point) { request in
            asked.append(request)
            return .single(self.jpeg)
        })
        XCTAssertEqual(picture, .some(jpeg))
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual((asked.first as? MapGeoWebFileMediaResource)?.accessHash, serverHash)
    }

    func testARefusalIsNotAskedAgainForTenMinutes() {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        StartMapPictures.now = { clock }
        let (resource, point) = place()
        var asked = 0
        func ask(_ reply: Data?) -> Data?? { answer(StartMapPictures.picture(resource, point) { _ in asked += 1; return .single(reply) }) }
        XCTAssertEqual(ask(nil), .some(nil))
        clock.addTimeInterval(599)
        XCTAssertEqual(ask(jpeg), .some(nil), "ten minutes have not passed")
        XCTAssertEqual(asked, 1)
        clock.addTimeInterval(2)
        XCTAssertEqual(ask(jpeg), .some(jpeg), "after ten minutes it is asked again, and an answer ends the refusal")
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(ask(jpeg), .some(jpeg))
    }

    func testARefusalIsNotAskedAgainAndAnotherHashIsAskedForItself() {
        let (resource, point) = place()
        var asked = 0
        for _ in 0 ..< 5 {
            XCTAssertEqual(answer(StartMapPictures.picture(resource, point) { _ in asked += 1; return .single(nil) }), .some(nil))
        }
        XCTAssertEqual(asked, 1)
        let (other, otherPoint) = place(serverHash: 5)
        XCTAssertEqual(answer(StartMapPictures.picture(other, otherPoint) { _ in asked += 1; return .single(self.jpeg) }), .some(jpeg), "another account's hash is asked for itself")
        XCTAssertEqual(asked, 2)
    }

    func testAnEmptyOrAHugeAnswerIsARefusal() {
        let (resource, point) = place()
        XCTAssertEqual(answer(StartMapPictures.picture(resource, point) { _ in .single(Data()) }), .some(nil))
        let (second, secondPoint) = place(width: 800)
        XCTAssertEqual(answer(StartMapPictures.picture(second, secondPoint) { _ in .single(Data(count: StartMapPictures.largestAnswer + 1)) }), .some(nil))
    }

    func testAPlaceTheServerCannotDrawIsNotAsked() {
        var asked = false
        let broken = MapSnapshotMediaResource(latitude: 52.52, longitude: 13.405, width: 0, height: 240, zoom: 15, serverPoint: MapSnapshotServerPoint(accessHash: serverHash, accuracyRadius: nil))
        XCTAssertEqual(answer(StartMapPictures.picture(broken, broken.serverPoint!) { _ in asked = true; return .single(self.jpeg) }), .some(nil))
        XCTAssertFalse(asked)
    }
}
