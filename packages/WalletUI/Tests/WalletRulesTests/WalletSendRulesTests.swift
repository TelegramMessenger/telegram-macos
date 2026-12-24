import WalletRules
import XCTest

final class WalletSendRulesTests: XCTestCase {
    private enum Failure: Error, Equatable {
        case network
        case unknown
    }

    private struct Draft: WalletSendDraft {
        var amount: Int64 = 1_000
        var amountSource = WalletSendAmountSource.manual
        var balance: Int64? = 2_000
        var comment: String?
        var isCommentPublic = false
        var isPeerMode = false
        var isLoading = false
        var isResolving = false
        var isResolvingSigningAccess = false
        var isSending = false
        var sender: WalletSendSender? = WalletSendSender(address: "own", publicKey: "key")
        var recipientAddress: String? = "other"
        var linkedPeer: WalletSendLinkedPeer<Int>?
        var feeEstimate: WalletSendFeeEstimate<Failure>?
        var isSelfTransfer = false
        var quota: Int64?

        func quotaCoversFees(amount: Int64) -> Bool {
            quota.map { amount >= $0 } ?? false
        }
    }

    private func draft(_ change: (inout Draft) -> Void) -> Draft {
        var draft = Draft()
        change(&draft)
        return draft
    }

    func testSendingNeedsAnAmountABalanceARecipientAndAnIdleForm() {
        XCTAssertTrue(walletCanSend(Draft()))
        XCTAssertTrue(walletCanSend(draft { $0.amount = 2_000 }))
        let refused: [(inout Draft) -> Void] = [
            { $0.amount = 0 },
            { $0.amount = -1 },
            { $0.amount = 2_001 },
            { $0.balance = nil },
            { $0.isLoading = true },
            { $0.isSending = true },
            { $0.isResolvingSigningAccess = true },
            { $0.recipientAddress = nil },
        ]
        for (index, change) in refused.enumerated() {
            XCTAssertFalse(walletCanSend(draft(change)), "case \(index)")
        }
    }

    func testRetryAfterAFailedRestoreOnlyUnlocksTheForm() {
        let locked = draft { $0.isResolvingSigningAccess = true; $0.comment = "hi" }
        let retried = walletSendStateForRestoreRetry(locked)
        XCTAssertTrue(walletCanSend(retried))
        XCTAssertEqual(retried.comment, "hi")
        XCTAssertEqual(retried.amount, locked.amount)
    }

    func testTheWholeBalanceIsSentOnlyWhenTypedAndTheFeeIsNotCovered() {
        XCTAssertFalse(walletShouldSendAll(Draft()))
        XCTAssertTrue(walletShouldSendAll(draft { $0.amount = 2_000 }))
        XCTAssertFalse(walletShouldSendAll(draft { $0.amount = 2_000; $0.amountSource = .transferLink }))
        XCTAssertFalse(walletShouldSendAll(draft { $0.amount = 2_000; $0.quota = 2_000 }))
        XCTAssertTrue(walletShouldSendAll(draft { $0.amount = 2_000; $0.quota = 2_001 }))
        XCTAssertTrue(walletShouldSendAll(draft { $0.amount = 2_000; $0.quota = 1; $0.isSelfTransfer = true }))
        XCTAssertFalse(walletShouldSendAll(draft { $0.amount = 0; $0.balance = 0 }))
    }

    func testFeeRequestDescribesTheCommentWithoutItsText() {
        func comment(_ change: (inout Draft) -> Void) -> WalletSendFeeComment? { walletSendFeeRequest(draft(change))?.comment }
        XCTAssertEqual(comment { $0.comment = " \n" }, WalletSendFeeComment.none)
        XCTAssertEqual(comment { $0.comment = " \u{43F}\u{440} " }, .plainText(byteCount: 4))
        XCTAssertEqual(comment { $0.comment = "hi"; $0.isPeerMode = true }, .encrypted)
        XCTAssertEqual(comment { $0.comment = "hi"; $0.isPeerMode = true; $0.isCommentPublic = true }, .plainText(byteCount: 2))
        XCTAssertNil(walletSendFeeRequest(draft { $0.sender = nil }))
        XCTAssertNil(walletSendFeeRequest(draft { $0.recipientAddress = nil }))
        XCTAssertNil(walletSendFeeRequest(draft { $0.recipientAddress = "" }))
    }

    func testAnEstimateCountsOnlyForTheRequestItAnswers() throws {
        var draft = Draft()
        let request = try XCTUnwrap(walletSendFeeRequest(draft))
        func readiness() -> WalletSendFeeReadiness<Failure> { walletSendFeeReadiness(draft, request: request, unknownFailure: .unknown) }
        XCTAssertEqual(readiness(), .estimating)
        XCTAssertNil(walletSendInitialFee(draft))
        draft.feeEstimate = .init(request: request, fee: 5)
        XCTAssertEqual(readiness(), .ready(5))
        XCTAssertEqual(walletSendInitialFee(draft), 5)
        draft.feeEstimate = .init(request: request, fee: nil, error: .network)
        XCTAssertEqual(readiness(), .failed(.network))
        draft.feeEstimate = .init(request: request, fee: nil)
        XCTAssertEqual(readiness(), .failed(.unknown))

        draft.feeEstimate = .init(request: request, fee: 5)
        draft.amount = 7
        XCTAssertEqual(readiness(), .ready(5))
        let changes: [(inout Draft) -> Void] = [
            { $0.recipientAddress = "third" },
            { $0.sender = WalletSendSender(address: "own", publicKey: "new") },
            { $0.comment = "hi" },
        ]
        for change in changes {
            var changed = draft
            change(&changed)
            XCTAssertEqual(walletSendFeeReadiness(changed, request: request, unknownFailure: .unknown), .changed)
            XCTAssertNil(walletSendInitialFee(changed))
            let next = try XCTUnwrap(walletSendFeeRequest(changed))
            XCTAssertEqual(walletSendFeeReadiness(changed, request: next, unknownFailure: .unknown), .estimating)
        }
    }

    func testALinkedPeerBelongsToTheResolvedAddress() {
        let linked = draft { $0.linkedPeer = .init(address: "other", peer: 3) }
        XCTAssertEqual(walletSendLinkedPeer(linked), 3)
        var other = linked
        other.recipientAddress = "third"
        XCTAssertNil(walletSendLinkedPeer(other))
        other = linked
        other.isResolving = true
        XCTAssertNil(walletSendLinkedPeer(other))
        other = linked
        other.isPeerMode = true
        XCTAssertNil(walletSendLinkedPeer(other))
    }

    func testTheRecipientLoadsOnlyWhileAPeerIsResolved() {
        XCTAssertTrue(walletSendRecipientIsLoading(draft { $0.isPeerMode = true; $0.isResolving = true; $0.recipientAddress = nil }))
        XCTAssertFalse(walletSendRecipientIsLoading(draft { $0.isResolving = true; $0.recipientAddress = nil }))
        XCTAssertFalse(walletSendRecipientIsLoading(draft { $0.isPeerMode = true; $0.isResolving = true }))
        XCTAssertFalse(walletSendCanOpenRecipientChat(draft { $0.isSending = true }))
        XCTAssertTrue(walletSendCanOpenRecipientChat(Draft()))
    }

    func testGiftNamesBecomeSlugs() {
        XCTAssertEqual(walletCollectibleGiftSlug(name: "Plush Pepe #12"), "PlushPepe-12")
        XCTAssertEqual(walletCollectibleGiftSlug(name: "Durov's Cap # 7 "), "DurovsCap-7")
        for name in ["Plush Pepe", "Plush Pepe #", "#12", "Plush Pepe #1a"] { XCTAssertNil(walletCollectibleGiftSlug(name: name)) }
    }

    func testCommentsPreserveContentButTrimEmptyEdges() {
        XCTAssertNil(walletTransactionComment(nil))
        XCTAssertNil(walletTransactionComment(" \n "))
        XCTAssertEqual(walletTransactionComment("  hello\nworld  "), "hello\nworld")
    }
}
