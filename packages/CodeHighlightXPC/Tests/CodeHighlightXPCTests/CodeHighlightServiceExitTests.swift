import XCTest
@testable import CodeHighlightServer

final class CodeHighlightServiceExitTests: XCTestCase {
    private final class Inert: NSXPCConnection {
        override func resume() {}
        override func invalidate() {}
    }

    func testHelperExitsOnlyAfterItsLastConnectionCloses() {
        let service = CodeHighlightService(requiresSandbox: false)
        service.exitsWhenUnused = true
        service.unusedGrace = 0.05
        let early = expectation(description: "still used")
        early.isInverted = true
        service.terminate = { early.fulfill() }
        let first = Inert(), second = Inert()
        XCTAssertTrue(service.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: first))
        XCTAssertTrue(service.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: second))
        first.invalidationHandler?()
        wait(for: [early], timeout: 0.2)
        let terminated = expectation(description: "exits once unused")
        service.terminate = { terminated.fulfill() }
        second.invalidationHandler?()
        wait(for: [terminated], timeout: 1)
    }

    func testHelperStaysWhenExitIsNotRequested() {
        let service = CodeHighlightService(requiresSandbox: false)
        service.unusedGrace = 0.01
        let terminated = expectation(description: "no exit")
        terminated.isInverted = true
        service.terminate = { terminated.fulfill() }
        let connection = Inert()
        XCTAssertTrue(service.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: connection))
        connection.invalidationHandler?()
        wait(for: [terminated], timeout: 0.1)
    }
}
