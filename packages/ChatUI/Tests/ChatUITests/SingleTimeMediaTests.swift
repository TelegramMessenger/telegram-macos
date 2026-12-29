import AccountTestSupport
import Foundation
import LoomCore; import LoomTelegramAPI; import SwiftSignalKit; import TelegramCore; import TelegramEngineBackend
import XCTest
@testable import ChatUI

final class SingleTimeMediaTests: XCTestCase {
    func testALockedFileIsNotPlayedAndADeletedMessageClosesThePage() throws {
        let chats = try PrivateChats(), backend = LoomAppDataAccountBackend(engine: chats.engine, hooks: .init(visibility: .never())), call = LoomCall(trust: .app) { _, _ in }
        defer { chats.close() }
        var played = 0, allowed = false, shown: [LoomAppDataRead: Value] = [:]
        let page = SingleTimeMedia(chats.open, nil, LoomResourcePlayback(allowed: { allowed }, start: { _ in played += 1; return {} })) { _, _, _ in }
        let stops = try [.mediaInfo, .mediaExists].map { read in page.observe(try XCTUnwrap(LoomReadRequest(read, [])), call, backend) { shown[read] = $0.value } }
        defer { stops.forEach { $0?() } }
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in shown[.mediaExists] == true }, object: nil)], timeout: 5)
        XCTAssertEqual(shown[.mediaInfo], ["audioVoiceFlags": [], "incoming": true, "own": false, "supergroup": false, "authorized": false])
        for (rule, count) in [(false, 0), (true, 1), (true, 1)] {
            allowed = rule
            XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.playMedia, [])), call, backend))
            XCTAssertEqual(played, count)
        }
        _ = chats.engine.messages.deleteMessagesInteractively(messageIds: [chats.open.id], type: .forLocalPeer).startStandalone()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in shown[.mediaExists] == false }, object: nil)], timeout: 5)
    }
}
