import SwiftSignalKit
import XCTest
@testable import ChatExportUI

final class ChatExportTimeoutTests: XCTestCase {
    func testTimeoutRestartsWhileProgressGrows() {
        let start = Date()
        let slow = Signal<Int, NoError>.single(1) |> delay(2.0, queue: Queue.concurrentDefaultQueue())
        XCTAssertEqual(exportBlockingFirst(slow, timeout: 0.8, isCancelled: { false }, progress: { Float(Date().timeIntervalSince(start)) }), 1)
    }

    func testTimeoutEndsAStalledWait() {
        XCTAssertNil(exportBlockingFirst(Signal<Int, NoError>.never(), timeout: 0.5, isCancelled: { false }, progress: { 0.5 }))
        XCTAssertNil(exportBlockingFirst(Signal<Int, NoError>.never(), timeout: 0.5, isCancelled: { false }))
    }
}
