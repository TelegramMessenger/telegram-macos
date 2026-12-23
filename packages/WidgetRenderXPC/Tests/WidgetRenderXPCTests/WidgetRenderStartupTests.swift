import Foundation
import XCTest
@testable import WidgetRenderServer

final class WidgetRenderStartupTests: XCTestCase {
    private func drainMain() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    func testEmptyRendererAndConfigurationDoNotSpendTheFirstContentFrameInterval() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        XCTAssertTrue(session.waitsForContent)
        session.load()
        session.send("{\"type\":\"theme\",\"theme\":\"dark\"}")
        session.send("{\"type\":\"beginTask\"}")
        drainMain()
        XCTAssertTrue(session.waitsForContent)
    }

    func testFirstOperationsReleaseTheStartupFrame() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        XCTAssertTrue(session.waitsForContent)
        session.send("{\"type\":\"ops\",\"ops\":[{\"op\":\"el\",\"id\":1,\"tag\":\"p\",\"attrs\":[]}]}")
        drainMain()
        XCTAssertFalse(session.waitsForContent)
    }

    func testQueryReleasesTheFrameForAnEmptyWidgetOrAScriptWaitingOnLayout() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        XCTAssertTrue(session.waitsForContent)
        session.send("{\"type\":\"query\",\"qid\":-1,\"query\":{\"q\":\"viewport\"}}")
        drainMain()
        XCTAssertFalse(session.waitsForContent)
    }

    func testWhitespaceAndKeyOrderingPreserveTheFirstOperationsFrame() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        session.send("invalid")
        drainMain()
        XCTAssertTrue(session.waitsForContent)
        session.send(" { \"ops\" : [], \"type\" : \"ops\" }")
        drainMain()
        XCTAssertFalse(session.waitsForContent)
    }

    func testTaskOperationsWaitForTheLayoutAtTheOuterTaskBoundary() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        session.send("{\"type\":\"beginTask\"}")
        session.send("{\"type\":\"beginTask\"}")
        session.send("{\"type\":\"ops\",\"ops\":[]}")
        session.send("{\"type\":\"endTask\"}")
        drainMain()
        XCTAssertTrue(session.waitsForContent)
        session.send("{\"type\":\"endTask\"}")
        drainMain()
        XCTAssertFalse(session.waitsForContent)
    }

    func testLayoutQueriesInsideATaskCanProduceTheFrameNeededForItsReply() {
        let session = WidgetRenderSession(client: nil, permitted: false)
        session.send("{\"type\":\"beginTask\"}")
        session.send("{\"type\":\"ops\",\"ops\":[]}")
        drainMain()
        XCTAssertTrue(session.waitsForContent)
        session.send("{\"type\":\"query\",\"qid\":1,\"query\":{\"q\":\"rect\",\"id\":1}}")
        drainMain()
        XCTAssertFalse(session.waitsForContent)
    }
}
