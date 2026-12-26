import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore
import XCTest

final class MapPictureTests: XCTestCase {
    private let serverHash: Int64 = -7_000_000_000_000_001

    private func coded(_ map: TelegramMediaMap) -> TelegramMediaMap {
        let encoder = PostboxEncoder()
        map.encode(encoder)
        return TelegramMediaMap(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    private func resource(width: Int32 = 320, height: Int32 = 120, zoom: Int32 = 15, scale: Int32 = 2, radius: Int32? = nil, latitude: Double = 52.52, longitude: Double = 13.405) -> MapGeoWebFileMediaResource? {
        MapGeoWebFileMediaResource(latitude: latitude, longitude: longitude, accuracyRadius: radius, accessHash: serverHash, width: width, height: height, zoom: zoom, scale: scale)
    }

    func testTheHashOfAPointFromTheServerIsKept() {
        let point = Api.GeoPoint.geoPoint(.init(flags: 1 << 0, long: 13.405, lat: 52.52, accessHash: serverHash, accuracyRadius: 50))
        let map = telegramMediaMapFromApiGeoPoint(point, title: nil, address: nil, provider: nil, venueId: nil, venueType: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil, heading: nil)
        XCTAssertEqual(map.accessHash, serverHash)
        XCTAssertEqual(map.latitude, 52.52)
        XCTAssertEqual(map.longitude, 13.405)
        XCTAssertEqual(map.accuracyRadius, 50)
        let empty = telegramMediaMapFromApiGeoPoint(.geoPointEmpty, title: nil, address: nil, provider: nil, venueId: nil, venueType: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil, heading: nil)
        XCTAssertNil(empty.accessHash)
    }

    func testTheHashSurvivesEncodeAndDecode() {
        let map = TelegramMediaMap(latitude: 52.52, longitude: 13.405, heading: nil, accuracyRadius: 50, venue: nil, accessHash: serverHash)
        let decoded = coded(map)
        XCTAssertEqual(decoded.accessHash, serverHash)
        XCTAssertEqual(decoded.latitude, 52.52)
        XCTAssertEqual(decoded.accuracyRadius, 50)
        XCTAssertEqual(coded(decoded).accessHash, serverHash)
    }

    func testARecordWrittenBeforeTheHashDecodesWithoutOne() {
        let old = PostboxEncoder()
        old.encodeDouble(48.85, forKey: "la")
        old.encodeDouble(2.35, forKey: "lo")
        old.encodeNil(forKey: "hdg")
        old.encodeNil(forKey: "acc")
        old.encodeNil(forKey: "ve")
        old.encodeNil(forKey: "adr")
        old.encodeNil(forKey: "bt")
        old.encodeNil(forKey: "pnr")
        let decoded = TelegramMediaMap(decoder: PostboxDecoder(buffer: MemoryBuffer(data: old.makeData())))
        XCTAssertNil(decoded.accessHash)
        XCTAssertEqual(decoded.latitude, 48.85)
        XCTAssertEqual(decoded.longitude, 2.35)
        let again = PostboxEncoder()
        decoded.encode(again)
        XCTAssertEqual(again.makeData(), old.makeData(), "a point without a hash is written exactly as before")
    }

    func testTheHashIsNotPartOfEquality() {
        let with = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil, accessHash: serverHash)
        let without = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertTrue(with.isEqual(to: without))
    }

    func testTheRequestCarriesThePointTheHashAndTheSize() throws {
        let picture = try XCTUnwrap(resource(width: 320, height: 120, zoom: 15, scale: 2, radius: 50))
        guard case let .inputWebFileGeoPointLocation(request) = picture.apiInputLocation else { return XCTFail("not a map location") }
        guard case let .inputGeoPoint(point) = request.geoPoint else { return XCTFail("no point") }
        XCTAssertEqual(point.lat, 52.52)
        XCTAssertEqual(point.long, 13.405)
        XCTAssertEqual(point.accuracyRadius, 50)
        XCTAssertEqual(point.flags & (1 << 0), 1 << 0)
        XCTAssertEqual(request.accessHash, serverHash)
        XCTAssertEqual([request.w, request.h, request.zoom, request.scale], [320, 120, 15, 2])
        let plain = try XCTUnwrap(resource())
        guard case let .inputWebFileGeoPointLocation(second) = plain.apiInputLocation, case let .inputGeoPoint(secondPoint) = second.geoPoint else { return XCTFail("not a map location") }
        XCTAssertNil(secondPoint.accuracyRadius)
        XCTAssertEqual(secondPoint.flags, 0)
    }

    func testTheRequestIsWrittenToTheWireAndReadBackWhole() throws {
        let picture = try XCTUnwrap(resource(width: 1024, height: 16, zoom: 20, scale: 3, radius: 7))
        let buffer = Buffer()
        picture.apiInputLocation.serialize(buffer, true)
        let reader = BufferReader(buffer)
        XCTAssertEqual(reader.readInt32(), -1625153079)
        guard case let .inputWebFileGeoPointLocation(read)? = Api.InputWebFileLocation.parse_inputWebFileGeoPointLocation(reader),
              case let .inputGeoPoint(point) = read.geoPoint else { return XCTFail("the request does not read back") }
        XCTAssertEqual([point.lat, point.long], [52.52, 13.405])
        XCTAssertEqual(point.accuracyRadius, 7)
        XCTAssertEqual(read.accessHash, serverHash)
        XCTAssertEqual([read.w, read.h, read.zoom, read.scale], [1024, 16, 20, 3])
    }

    func testWidthHeightZoomAndScaleStayInTheLimitsOfTheDocumentation() {
        XCTAssertNotNil(resource(width: 16, height: 16, zoom: 13, scale: 1))
        XCTAssertNotNil(resource(width: 1024, height: 1024, zoom: 20, scale: 3))
        XCTAssertNil(resource(width: 15))
        XCTAssertNil(resource(width: 1025))
        XCTAssertNil(resource(height: 15))
        XCTAssertNil(resource(height: 1025))
        XCTAssertNil(resource(zoom: 12))
        XCTAssertNil(resource(zoom: 21))
        XCTAssertNil(resource(scale: 0))
        XCTAssertNil(resource(scale: 4))
        XCTAssertNil(resource(latitude: 91))
        XCTAssertNil(resource(latitude: .nan))
        XCTAssertNil(resource(longitude: -181))
    }

    func testAPictureIsKnownByItsPlaceAndSizeNotByTheHash() throws {
        let one = try XCTUnwrap(resource()), same = try XCTUnwrap(resource())
        let other = try XCTUnwrap(MapGeoWebFileMediaResource(latitude: 52.52, longitude: 13.405, accuracyRadius: nil, accessHash: 5, width: 320, height: 120, zoom: 15, scale: 2))
        XCTAssertEqual(one.id, same.id)
        XCTAssertEqual(one.id, other.id)
        XCTAssertFalse(one.isEqual(to: other))
        XCTAssertNotEqual(one.id, try XCTUnwrap(resource(width: 321)).id)
        XCTAssertNotEqual(one.id, try XCTUnwrap(resource(zoom: 16)).id)
        XCTAssertNotEqual(one.id, try XCTUnwrap(resource(scale: 3)).id)
        XCTAssertNil(one.size)
    }

    func testTheResourceIsRegisteredAndComesBackFromTheDatabase() throws {
        initializeAccountManagement()
        let picture = try XCTUnwrap(resource(radius: 12))
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(picture)
        let decoded = try XCTUnwrap(PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())).decodeRootObject() as? MapGeoWebFileMediaResource)
        XCTAssertTrue(decoded.isEqual(to: picture))
        XCTAssertEqual(decoded.id, picture.id)
    }
}
