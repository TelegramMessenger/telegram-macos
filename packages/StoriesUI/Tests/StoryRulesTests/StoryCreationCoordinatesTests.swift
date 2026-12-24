import Foundation
import XCTest
@testable import StoryRules

final class StoryCreationCoordinatesTests: XCTestCase {
    func testVideoCoordinatesIgnoreAltitudeAndAcceptTheGeographicLimits() throws {
        let values: [String?] = [nil, "broken", "+91-10/", " +12.5-34.25+15.0/\n", "+1+2/"]
        var reads = 0
        let location = try XCTUnwrap(StoryCreationSourceLocation.video(values.lazy.map { value in reads += 1; return value }))
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(location.latitude, 12.5)
        XCTAssertEqual(location.longitude, -34.25)
        XCTAssertNotNil(StoryCreationSourceLocation(iso6709: "-90+180/"))
        for value in ["12.5-34.25/", "+12.5/", "+91+0/", "+0-181/", "+nan+1/"] {
            XCTAssertNil(StoryCreationSourceLocation(iso6709: value), value)
        }
    }

    func testPhotoMetadataRequiresBothCoordinatesAndAppliesHemisphereReferencesOnce() {
        func photo(_ gps: [String: Any]) -> StoryCreationSourceLocation? { .init(photoProperties: ["{GPS}": gps]) }
        XCTAssertEqual(photo(["Latitude": 12.5, "Longitude": 34.25, "LatitudeRef": "s", "LongitudeRef": "w"]), .init(latitude: -12.5, longitude: -34.25))
        XCTAssertEqual(photo(["Latitude": -12.5, "Longitude": 34.25, "LatitudeRef": "S"]), .init(latitude: -12.5, longitude: 34.25))
        XCTAssertNil(photo(["Latitude": 12.5]))
        XCTAssertNil(photo(["Latitude": Double.infinity, "Longitude": 0]))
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
