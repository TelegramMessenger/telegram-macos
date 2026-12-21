import Postbox
import TelegramCore
import XCTest
@testable import TelegramMedia

final class FetchManagerTests: XCTestCase {
    private func key(_ id: Int32, elevated: Bool = false, index: Int32? = nil, ref: FetchManagerPriority? = .userInitiated) -> FetchManagerPriorityKey {
        FetchManagerPriorityKey(locationKey: .messageId(MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: id)), hasElevatedPriority: elevated, userInitiatedPriority: index, topReference: ref)
    }

    func testPriorityKeyOrderingTopEntryAndUserMapping() {
        XCTAssertTrue(key(9, index: 1) < key(1, index: 2))
        XCTAssertTrue(key(9, index: 1) < key(1, elevated: true))
        XCTAssertTrue(key(9, elevated: true) < key(1))
        XCTAssertTrue(key(9) < key(1, ref: nil))
        XCTAssertTrue(key(1) < key(2)); XCTAssertFalse(key(2) < key(2))
        XCTAssertEqual([FetchManagerPriority.userInitiated, .userInitiated].max(), .userInitiated)
        XCTAssertFalse(FetchManagerPriority.userInitiated < .userInitiated)

        let cases: [(String, Int?, Bool, (String, Int)?, String?, Int?)] = [
            ("paused", 1, true, nil, nil, nil), ("paused", 1, true, ("running", 5), "running", 5),
            ("running", 5, true, ("running", 5), nil, nil), ("new", 3, false, nil, "new", 3),
            ("urgent", 1, false, ("running", 5), "urgent", 1), ("running", 9, false, ("running", 5), nil, nil),
            ("later", 9, false, ("running", 5), "running", 5), ("running", nil, false, ("running", 5), nil, nil),
            ("other", nil, false, ("running", 5), "running", 5),
        ]
        for (id, prio, paused, current, expId, expPrio) in cases {
            let top = fetchTopEntry(afterUpdating: id, priority: prio, isPaused: paused, currentTop: current)
            XCTAssertEqual(top?.0, expId); XCTAssertEqual(top?.1, expPrio)
        }

        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))
        XCTAssertEqual(fetchUserLocation(.chat(peerId)), .peer(peerId))
        for (cat, type) in [(.image, .image), (.video, .video), (.file, .file), (.audio, .audio), (.generic, .other), (.call, .other), (.stickers, .other), (.voiceMessages, .other)] as [(MediaResourceStatsCategory, MediaResourceUserContentType)] {
            XCTAssertEqual(fetchUserContentType(cat), type)
        }
    }
}
