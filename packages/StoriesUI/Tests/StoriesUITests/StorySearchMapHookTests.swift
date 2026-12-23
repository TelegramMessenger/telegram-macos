import Foundation
import XCTest
import PlatformServices
import TelegramTheme
@testable import StoriesUI

final class StorySearchMapHookTests: XCTestCase {
    func testStorySearchMapHookDefaultsToNilAndForwardsCoordinateAndPresentation() throws {
        StoriesTestTheme.install()
        var hooks = StoriesHooks(executeInAppLink: { _, _ in })
        XCTAssertNil(hooks.makeStorySearchMap)
        var captured: (PlatformCoordinate, TelegramPresentationTheme)?
        hooks.makeStorySearchMap = { coordinate, presentation in
            captured = (coordinate, presentation)
            return nil
        }
        let coordinate = try XCTUnwrap(PlatformCoordinate(latitude: 55.75, longitude: 37.62))
        let presentation = try XCTUnwrap(PresentationTheme.current as? TelegramPresentationTheme)
        _ = hooks.makeStorySearchMap?(coordinate, presentation)
        XCTAssertEqual(captured?.0.latitude, 55.75)
        XCTAssertEqual(captured?.0.longitude, 37.62)
        XCTAssertTrue(captured?.1 === presentation)
    }

    func testPlatformCoordinateRejectsInvalidValuesAndMeasuresDistance() throws {
        XCTAssertNil(PlatformCoordinate(latitude: 90.1, longitude: 0))
        XCTAssertNil(PlatformCoordinate(latitude: 0, longitude: -180.1))
        let moscow = try XCTUnwrap(PlatformCoordinate(latitude: 55.7558, longitude: 37.6173))
        let nearby = try XCTUnwrap(PlatformCoordinate(latitude: 55.7568, longitude: 37.6183))
        XCTAssertGreaterThan(moscow.distance(to: nearby), 0)
        XCTAssertLessThan(moscow.distance(to: nearby), 200)
    }
}
