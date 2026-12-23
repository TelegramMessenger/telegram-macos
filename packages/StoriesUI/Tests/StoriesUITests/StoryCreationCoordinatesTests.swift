import Foundation
import XCTest
@testable import StoriesUI

final class StoryCreationCoordinatesTests: XCTestCase {
    func testVideoCoordinatesIgnoreAltitudeAndAcceptTheGeographicLimits() throws {
        let location = try XCTUnwrap(StoryCreationSourceLocation(iso6709: " +12.5-34.25+15.0/\n"))
        XCTAssertEqual(location.latitude, 12.5)
        XCTAssertEqual(location.longitude, -34.25)
        XCTAssertNotNil(StoryCreationSourceLocation(iso6709: "-90+180/"))
        for value in ["12.5-34.25/", "+12.5/", "+91+0/", "+0-181/", "+nan+1/"] {
            XCTAssertNil(StoryCreationSourceLocation(iso6709: value), value)
        }
    }

    func testPhotoHemisphereReferencesDoNotDoubleNegateCoordinates() throws {
        let location = try XCTUnwrap(StoryCreationSourceLocation(latitude: 12.5, longitude: -34.25, latitudeRef: "s", longitudeRef: "w"))
        XCTAssertEqual(location.latitude, -12.5)
        XCTAssertEqual(location.longitude, -34.25)
        XCTAssertEqual(StoryCreationSourceLocation(latitude: -12.5, longitude: 34.25)?.latitude, -12.5)
        XCTAssertNil(StoryCreationSourceLocation(latitude: .infinity, longitude: 0))
    }

    func testPhotoUsesGPSPropertiesFromIsolatedDecode() throws {
        let gps: [String: Any] = ["Latitude": 33.4, "LatitudeRef": "S", "Longitude": 70.7, "LongitudeRef": "W"]
        let location = try XCTUnwrap(StoryCreationSourceLocation(photoProperties: ["{GPS}": gps]))
        XCTAssertEqual(location.latitude, -33.4)
        XCTAssertEqual(location.longitude, -70.7)
        XCTAssertNil(StoryCreationSourceLocation(photoProperties: ["Latitude": 33.4, "Longitude": 70.7]))
        XCTAssertNil(StoryCreationSourceLocation(photoProperties: ["{GPS}": ["Latitude": 91.0, "Longitude": 70.7]]))
    }

    func testDraftsKeepTheirCoordinateKeysAndIgnoreInvalidStoredPoints() throws {
        let valid = Data(#"{"latitude":12.5,"longitude":-34.25}"#.utf8)
        let location = try JSONDecoder().decode(StoryCreationSourceLocation.self, from: valid)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(location), valid)
        XCTAssertEqual(location.coordinate?.latitude, 12.5)
        XCTAssertEqual(location.coordinate?.longitude, -34.25)
        let invalid = Data(#"{"latitude":91,"longitude":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(StoryCreationSourceLocation.self, from: invalid).coordinate)
    }
}
