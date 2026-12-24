import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import AppAnalytics

final class ControllerAnalyticsStorageTests: AnalyticsFlowTestCase {
    func testContextAndScopeRemainIndependentAndLocalToEachController() throws {
        let analytics = hub(expectFlowEnd: false)
        let first = LoomController(), second = LoomController()
        let context = ordinary(analytics)
        let grant = try XCTUnwrap(scope(analytics))
        first.analyticsScope = grant
        first.analyticsContext = context
        second.analyticsContext = analytics.excludedContext()
        XCTAssertTrue(first.analyticsContext === context)
        XCTAssertTrue(first.analyticsScope === grant)
        XCTAssertNil(second.analyticsScope)
        first.analyticsContext = nil
        XCTAssertNil(first.analyticsContext)
        XCTAssertTrue(first.analyticsScope === grant)
        XCTAssertTrue(second.analyticsContext?.isExcluded == true)
        first.analyticsScope = nil
        XCTAssertNil(first.analyticsScope)
        XCTAssertFalse(first.isLoaded())
    }

    func testReplacingOrReleasingAControllerReleasesItsAttachments() {
        let analytics = hub(expectFlowEnd: false)
        var controller: LoomController? = LoomController()
        controller?.analyticsContext = ordinary(analytics)
        controller?.analyticsScope = scope(analytics)
        weak var previous = controller?.analyticsContext
        weak var grant = controller?.analyticsScope
        XCTAssertNotNil(previous)
        XCTAssertNotNil(grant)
        controller?.analyticsContext = analytics.excludedContext()
        XCTAssertNil(previous)
        weak var replacement = controller?.analyticsContext
        XCTAssertNotNil(replacement)
        controller = nil
        XCTAssertNil(grant)
        XCTAssertNil(replacement)
    }
}
