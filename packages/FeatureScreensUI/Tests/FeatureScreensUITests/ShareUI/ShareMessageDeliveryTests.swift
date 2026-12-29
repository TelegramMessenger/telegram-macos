import SwiftSignalKit
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class ShareMessageDeliveryTests: XCTestCase {
    private func id(_ value: Int32, peer: Int64 = 10) -> EngineMessage.Id { EngineMessage.Id(peerId: testPeerId(Namespaces.Peer.CloudUser, peer), namespace: Namespaces.Message.Local, id: value) }

    func testDeliveryStatePartsBatchingDedupEmptyAndDisposal() {
        guard case .failed(.slowmodeActive) = ShareMessageDeliveryState(flags: [.Failed, .Unsent], failureReason: .slowmodeActive),
              case .failed(nil) = ShareMessageDeliveryState(flags: [.Failed], failureReason: nil),
              case .pending = ShareMessageDeliveryState(flags: [.Unsent], failureReason: .flood),
              case .delivered = ShareMessageDeliveryState(flags: [], failureReason: nil),
              case .delivered = ShareMessageDeliveryState(flags: nil, failureReason: nil) else { return XCTFail() }

        let one = id(1), two = id(2), peerTwo = id(2, peer: 20)
        let comment = ShareDeliveryPart(expectedCount: 1, result: [one]), content = ShareDeliveryPart(expectedCount: 2, result: [two, nil])
        let delivery = ShareRecipientDelivery(peerId: one.peerId, comment: comment, content: content)
        XCTAssertTrue(comment.messageIds == [one] && content.messageIds == [two] && delivery.status == .partial && SharePickerResult(deliveries: [delivery]) == .partiallyAccepted && ShareDeliveryPart(expectedCount: 1, result: nil).status == .unknown)

        let a = ValuePipe<ShareMessageDeliveryState>(), b = ValuePipe<ShareMessageDeliveryState>()
        var outputs: [[ShareMessageDeliveryOutcome]] = []
        let d1 = shareAwaitMessageDelivery(ids: [one, peerTwo], status: { $0 == one ? a.signal() : b.signal() }).start(next: { outputs.append($0) })
        a.putNext(.pending); b.putNext(.pending); XCTAssertTrue(outputs.isEmpty)
        a.putNext(.failed(.flood)); XCTAssertTrue(outputs.isEmpty)
        b.putNext(.delivered)
        XCTAssertTrue(outputs.count == 1 && outputs[0].map(\.id) == [one, peerTwo] && outputs[0].filter(\.failed).map(\.id) == [one])
        guard case .flood? = outputs[0][0].failureReason else { return XCTFail() }
        a.putNext(.delivered); b.putNext(.failed(.slowmodeActive)); XCTAssertEqual(outputs.count, 1); d1.dispose()

        var requests: [EngineMessage.Id] = [], outcomes: [ShareMessageDeliveryOutcome] = []
        shareAwaitMessageDelivery(ids: [one, one], status: { requests.append($0); return .single(.delivered) }).start(next: { outcomes = $0 }).dispose()
        XCTAssertTrue(requests == [one] && outcomes.count == 1)

        var completed = false
        shareAwaitMessageDelivery(ids: [], status: { _ in XCTFail(); return .never() }).start(next: { XCTAssertTrue($0.isEmpty) }, completed: { completed = true }).dispose()
        XCTAssertTrue(completed)

        let pipe = ValuePipe<ShareMessageDeliveryState>(); var count = 0
        let d2 = shareAwaitMessageDelivery(ids: [one], status: { _ in pipe.signal() }).start(next: { _ in count += 1 })
        pipe.putNext(.pending); d2.dispose(); pipe.putNext(.delivered); XCTAssertEqual(count, 0)
    }

    func testEveryRefusingChatIsNamed() {
        func outcome(_ peer: Int64, _ failed: Bool, _ reason: PendingMessageFailureReason? = nil) -> ShareMessageDeliveryOutcome {
            ShareMessageDeliveryOutcome(id: id(Int32(peer), peer: peer), failed: failed, failureReason: reason)
        }
        let five = [outcome(1, false), outcome(2, true, .flood), outcome(3, false), outcome(4, true, .slowmodeActive), outcome(2, true, .flood)]
        let failures = five.filter(\.failed), refusal = shareRefusal(failures) { _ in true }
        XCTAssertEqual(refusal.peerIds, [five[1].id.peerId, five[3].id.peerId])
        XCTAssertNil(refusal.reason)
        XCTAssertEqual(shareRefusal([five[1], five[4]]) { _ in true }.reason, .flood)
        let visible = shareRefusal(failures) { $0 == five[1].id.peerId }
        XCTAssertEqual(visible.peerIds, [five[1].id.peerId])
        XCTAssertEqual(visible.reason, .flood)
        XCTAssertTrue(shareRefusal(failures) { _ in false }.peerIds.isEmpty)
    }
}
