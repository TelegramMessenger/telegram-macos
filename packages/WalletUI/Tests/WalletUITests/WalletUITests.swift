import XCTest
import WalletContext
import TelegramCore
import Postbox
import InputDataUI
import LoomUI; import FoundationUtils; import Colors
import TelegramUtils
import SwiftSignalKit
import LoomCore
import WalletRules
@testable import WalletUI

final class WalletUITests: WalletUITestCase {
    private let address = "0:" + String(repeating: "0", count: 64)

    override func setUp() {
        super.setUp()
        applyMacEnglishStrings()
    }

    override func tearDown() {
        applyMacEnglishStrings([:])
        super.tearDown()
    }

    func testCollectiblesCannotBeTradedUntilTheAppAllowsIt() {
        XCTAssertTrue(walletRestrictsTrading)
        let gift = WalletContext.Collectible(address: "nft", name: "Gift", kind: .gift, giftSlug: "gift-1")
        XCTAssertNil(WalletRecipientMode.collectible(gift).giftForMove(restrictsTrading: walletRestrictsTrading))
        XCTAssertEqual(WalletRecipientMode.collectible(gift).giftForMove(restrictsTrading: false)?.slug, "gift-1")
    }

    private func state(_ phase: WalletContext.Phase = .empty, balance: WalletContext.Resource<Int64> = .idle, fiat: WalletContext.FiatState = .init(selectedCurrency: .usd, rates: .idle)) -> WalletContext.State {
        WalletContext.State(phase: phase, balance: balance, transactions: .init(items: [], offset: 0, canLoadMore: false, isLoadingMore: false, error: nil), pendingTransfers: [], activeOperation: nil, fiat: fiat)
    }

    private func transaction(_ id: String, direction: WalletContext.Transaction.Direction = .outgoing, amount: Int64 = 20_000_000, status: WalletContext.Transaction.Status = .completed, kind: WalletContext.Transaction.Kind = .transfer) -> WalletContext.Transaction {
        .init(id: id, logicalTime: id, timestamp: 0, direction: direction, amount: amount, fee: 0, peer: .unsupported, comment: nil, status: status, kind: kind)
    }

    private func peer(_ id: Int64, title: String) -> EnginePeer {
        .legacyGroup(TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: title, photo: [], participantCount: 1, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0))
    }

    private func sendState() -> WalletSendState {
        var state = WalletSendState()
        state.amount = 1_000_000_000
        state.balance = 2_000_000_000
        state.isLoading = false
        state.resolved = .init(address: address, displayName: "Recipient")
        return state
    }

    private func importState(_ count: Int = 12) -> WalletImportState {
        .init(words: Array(repeating: "", count: count))
    }

    func testHistoryFilteringPreservesOrderAndFailedTransfers() {
        let input = [transaction("deploy", kind: .deployContract), transaction("small", direction: .incoming, amount: 1), transaction("out"), transaction("failed", direction: .unknown, status: .failed), transaction("unknown", direction: .unknown), transaction("in", direction: .incoming)]
        let rows = input.map { Value.record(["tx": .string($0.id), "history": .bool($0.isVisibleInWalletHistory), "kind": .string($0.kind == .deployContract ? "deployContract" : "transfer")]) }
        let shown = WalletHomeTestRow().evaluate("lists", [.list(rows)])?["lists"]?.asList
        XCTAssertEqual(shown?.map(\.text), ["out", "failed", "in"])
    }

    func testWalletHistoryOpensTheTappedDuplicate() {
        let first = transaction("duplicate", amount: 20_000_000)
        let second = transaction("duplicate", amount: 30_000_000)
        let values = [first, second]
        let id = first.presentationId
        XCTAssertEqual(WalletHomeLoomSession.transaction(in: values, presentationId: id, at: 0), first)
        XCTAssertEqual(WalletHomeLoomSession.transaction(in: values, presentationId: id, at: 1), second)
        XCTAssertEqual(WalletHomeLoomSession.transaction(in: values, presentationId: id, at: 2), first)
        XCTAssertNil(WalletHomeLoomSession.transaction(in: values, presentationId: "missing", at: 0))
    }

    func testFiatRatesCarrySelectedAndUsd() {
        let usd = WalletContext.FiatRate(unitsPerUsd: 1, unitsPerGram: 2)
        let eur = WalletContext.FiatRate(unitsPerUsd: 0.9, unitsPerGram: 1.8)
        let balance: WalletContext.Resource<Int64> = .value(1_000_000_000, updatedAt: 0)
        let fallback = state(balance: balance, fiat: .init(selectedCurrency: .eur, rates: .value([.usd: usd], updatedAt: 0)))
        XCTAssertEqual(walletFiatRates(fallback), .record(["selected": .null, "usd": .record(["rate": .double(2), "symbol": .string(WalletContext.FiatCurrency.usd.symbol)])]))
        let selected = state(balance: balance, fiat: .init(selectedCurrency: .eur, rates: .value([.usd: usd, .eur: eur], updatedAt: 0)))
        XCTAssertEqual(walletFiatRates(selected), .record([
            "selected": .record(["rate": .double(1.8), "symbol": .string(WalletContext.FiatCurrency.eur.symbol)]),
            "usd": .record(["rate": .double(2), "symbol": .string(WalletContext.FiatCurrency.usd.symbol)]),
        ]))
        XCTAssertEqual(walletFiatRates(state(balance: balance)), .record(["selected": .null, "usd": .null]))
    }

    func testRecipientSearchShowsOnlySearchResultsAndDeduplicates() {
        let alice = peer(1, title: "Alice Example")
        let bob = peer(2, title: "Bob")
        var state = RecipientFixture()
        state.address = "ex"
        state.recentPeers = [alice, bob]
        XCTAssertEqual(try WalletRecipientTestTree(state).peers, [])
        state.localSearchResults = [bob, bob, alice]
        XCTAssertEqual(try WalletRecipientTestTree(state).peers, [bob.id, alice.id])
    }

    func testRecipientListShowsRecentPeersWithoutQueryAndCapsThirtyPeers() {
        let stale = peer(99, title: "Stale")
        var state = RecipientFixture()
        state.localSearchResults = [stale]
        state.recentPeers = (1...40).map { peer(Int64($0), title: "Peer \($0)") }
        XCTAssertEqual(try WalletRecipientTestTree(state).peers, (11...40).reversed().map { peer(Int64($0), title: "").id })
        state.resolved = .init(address: address, displayName: nil)
        XCTAssertEqual(try WalletRecipientTestTree(state).peers, [])
    }

    func testTonDomainRecipientDoesNotShowAnInvalidAddress() throws {
        var state = RecipientFixture()
        state.address = "alice.ton"
        XCTAssertFalse(try WalletRecipientTestTree(state).texts.contains("Wallet.RecipientController.InvalidAddress"))
    }

    func testAmountPrecisionLocaleAndOverflow() throws {
        let parser = try WalletAmountParser()
        XCTAssertEqual(parser.nanograms(text: "1.000000001", mode: .gram, rate: nil, decimalSeparator: "."), 1_000_000_001)
        XCTAssertEqual(parser.nanograms(text: "0,000000001", mode: .gram, rate: nil, decimalSeparator: ","), 1)
        XCTAssertNil(parser.nanograms(text: "1.0000000001", mode: .gram, rate: nil, decimalSeparator: "."))
        XCTAssertNil(parser.nanograms(text: "9223372037", mode: .gram, rate: nil, decimalSeparator: "."))
        XCTAssertNil(parser.nanograms(text: "-1", mode: .gram, rate: nil, decimalSeparator: "."))
        XCTAssertEqual(parser.nanograms(text: "", mode: .gram, rate: nil, decimalSeparator: "."), 0)
    }

    func testFiatAmountsRequireFinitePositiveRate() throws {
        let parser = try WalletAmountParser()
        XCTAssertEqual(parser.nanograms(text: "2", mode: .fiat, rate: 2, decimalSeparator: "."), 1_000_000_000)
        for rate in [0, -1, Double.infinity, Double.nan] {
            XCTAssertNil(parser.nanograms(text: "2", mode: .fiat, rate: rate, decimalSeparator: "."))
        }
        XCTAssertNil(parser.nanograms(text: "2", mode: .fiat, rate: nil, decimalSeparator: "."))
    }

    func testSendAmountConversionBoundaries() throws {
        let parser = try WalletAmountParser()
        XCTAssertEqual(parser.nanograms(text: "٩٢٢٣٣٧٢٠٣٦,٨٥٤٧٧٥٨٠٧", mode: .gram, rate: nil, decimalSeparator: ","), Int64.max)
        XCTAssertNil(parser.nanograms(text: "9223372036.854775808", mode: .gram, rate: nil, decimalSeparator: "."))
        XCTAssertEqual(parser.nanograms(text: ".", mode: .gram, rate: nil, decimalSeparator: "."), 0)
        XCTAssertNil(parser.nanograms(text: ".", mode: .fiat, rate: 1, decimalSeparator: "."))
        XCTAssertNil(parser.nanograms(text: "1", mode: .fiat, rate: .leastNonzeroMagnitude, decimalSeparator: "."))
    }


    func testSendValidationBlocksLoadingResolvingAndDuplicateSubmission() {
        var state = sendState()
        XCTAssertTrue(walletCanSend(state))
        state.isSending = true
        XCTAssertFalse(walletCanSend(state))
        state.isSending = false
        state.isResolvingSigningAccess = true
        XCTAssertFalse(walletCanSend(state))
        state.isResolvingSigningAccess = false
        state.isLoading = true
        XCTAssertFalse(walletCanSend(state))
        state.isLoading = false
        state.resolved = nil
        XCTAssertFalse(walletCanSend(state))
    }

    func testRetryAfterFailedSigningRestoreAllowsSendingAgain() {
        var state = sendState()
        state.isResolvingSigningAccess = true
        XCTAssertFalse(walletCanSend(state))
        let retried = walletSendStateForRestoreRetry(state)
        XCTAssertFalse(retried.isResolvingSigningAccess)
        XCTAssertTrue(walletCanSend(retried))
        XCTAssertEqual(retried.amount, state.amount)
    }

    func testSendAllIsOnlyForManualExactBalance() {
        var state = sendState()
        state.amount = state.balance!
        XCTAssertTrue(walletShouldSendAll(state))
        state.amountSource = .transferLink
        XCTAssertFalse(walletShouldSendAll(state))
        state.amountSource = .manual
        state.amount += 1
        XCTAssertFalse(walletCanSend(state))
    }

    func testSendAllIsSkippedWhenGaslessCoversFees() {
        var state = sendState()
        state.amount = state.balance!
        state.gaslessMinAmount = 1_000_000_000
        state.gaslessInfo = WalletGaslessInfo(available: true, left: 5, resetAt: 0, minAmount: 1_000_000_000, relayerAddress: address)
        XCTAssertFalse(walletShouldSendAll(state))
        state.gaslessInfo = WalletGaslessInfo(available: true, left: 0, resetAt: 0, minAmount: 1_000_000_000, relayerAddress: address)
        XCTAssertTrue(walletShouldSendAll(state))
        state.gaslessInfo = WalletGaslessInfo(available: true, left: 5, resetAt: 0, minAmount: 3_000_000_000, relayerAddress: address)
        XCTAssertTrue(walletShouldSendAll(state))
        state.gaslessInfo = WalletGaslessInfo(available: true, left: 5, resetAt: 0, minAmount: 1_000_000_000, relayerAddress: address)
        state.walletPhase = .wallet(WalletContext.WalletInfo(address: address, publicKey: "key"))
        state.walletAddress = address
        XCTAssertTrue(walletShouldSendAll(state))
    }

    func testImportReadinessFollowsWalletPhaseAndActiveOperation() {
        var input = importState()
        input.words = Array(repeating: "alpha", count: 12)
        for phase: WalletContext.Phase in [.empty, .wallet(.init(address: address, publicKey: "key")), .failed(.corrupted)] {
            XCTAssertTrue(walletCanSubmitImport(input, walletState: state(phase), isMnemonicWord: { _ in true }))
        }
        for phase: WalletContext.Phase in [.restoring, .creating] {
            XCTAssertFalse(walletCanSubmitImport(input, walletState: state(phase), isMnemonicWord: { _ in true }))
        }
        let busy = WalletContext.State(phase: .empty, balance: .idle, transactions: .init(items: [], offset: 0, canLoadMore: false, isLoadingMore: false, error: nil), pendingTransfers: [], activeOperation: .disablingBackup)
        XCTAssertFalse(walletCanSubmitImport(input, walletState: busy, isMnemonicWord: { _ in true }))
    }

    func testPromptClosedForARemovedPasswordRetryDoesNotReportCancelled() {
        let handle = WalletAuthorizedOperationHandle()
        let prompt = handle.beginPrompt()
        handle.finished = true
        handle.releasePrompt(prompt)
        handle.finished = false
        XCTAssertFalse(handle.promptDisappeared(prompt))
        XCTAssertFalse(handle.finished)
    }

    func testClosingThePromptReportsCancelledOnce() {
        let handle = WalletAuthorizedOperationHandle()
        let prompt = handle.beginPrompt()
        var disposals = 0
        handle.operationDisposable.set(ActionDisposable { disposals += 1 })
        XCTAssertTrue(handle.isPromptActive(prompt))
        XCTAssertTrue(handle.promptDisappeared(prompt))
        XCTAssertTrue(handle.finished)
        XCTAssertFalse(handle.isPromptActive(prompt))
        XCTAssertFalse(handle.promptDisappeared(prompt))
        XCTAssertEqual(disposals, 1)
    }

    func testClosingThePromptAfterTheOperationFinishedReportsNothing() {
        let handle = WalletAuthorizedOperationHandle()
        let prompt = handle.beginPrompt()
        handle.finished = true
        XCTAssertFalse(handle.promptDisappeared(prompt))
    }

    func testOnlyTheCurrentPromptCanCancel() {
        let handle = WalletAuthorizedOperationHandle()
        let first = handle.beginPrompt()
        handle.releasePrompt(first)
        let second = handle.beginPrompt()
        XCTAssertFalse(handle.isPromptActive(first))
        XCTAssertTrue(handle.isPromptActive(second))
        XCTAssertFalse(handle.promptDisappeared(first))
        XCTAssertTrue(handle.promptDisappeared(second))
    }

    func testAuthorizationDisposalStopsRequestBeforeQueuedPromptDismissal() {
        let handle = WalletAuthorizedOperationHandle()
        var events: [String] = []
        var pending: (() -> Void)?
        handle.operationDisposable.set(ActionDisposable { events.append("dispose request") })
        handle.dismissPrompt = {
            XCTAssertTrue(handle.finished)
            events.append("dismiss prompt")
        }
        handle.dispose(enqueue: { pending = $0 })
        XCTAssertEqual(events, ["dispose request"])
        XCTAssertFalse(handle.finished)
        pending?()
        XCTAssertEqual(events, ["dispose request", "dismiss prompt"])
        XCTAssertNil(handle.dismissPrompt)
        handle.dispose(enqueue: { $0() })
        XCTAssertEqual(events, ["dispose request", "dismiss prompt"])
    }

    func testAuthorizationErrorsKeepSpecificRecoveryAndSecurityMessages() {
        XCTAssertEqual(walletAuthorizationErrorMessage(.twoStepAuthMissing)?.title, "Two-Step Verification Required")
        XCTAssertEqual(walletAuthorizationErrorMessage(.passwordTooFresh(30))?.text, "Try again in \(timeIntervalString(30)).")
        XCTAssertEqual(walletAuthorizationErrorMessage(.keyRotationFailed)?.title, "Couldn’t Update Secret Phrase")
        XCTAssertEqual(walletAuthorizationErrorMessage(.commentEncryptionRecipientUnavailable)?.title, "Couldn’t Encrypt Comment")
        XCTAssertNil(walletAuthorizationErrorMessage(.authorizationCancelled))
        XCTAssertNil(walletAuthorizationErrorMessage(.network))
    }

    func testOnlyACancelledAuthorizationCountsAsCancellation() {
        XCTAssertTrue(WalletContext.WalletError.authorizationCancelled.isCancellation)
        XCTAssertFalse(WalletContext.WalletError.network.isCancellation)
        XCTAssertFalse(WalletContext.WalletError.requestPassword.isCancellation)
    }

    func testSendingToTheOwnWalletGetsNoFreeTransfer() {
        var state = sendState()
        state.gaslessInfo = WalletGaslessInfo(available: true, left: 5, resetAt: 0, minAmount: 0, relayerAddress: address)
        XCTAssertTrue(walletSendFeesAreCovered(state, amount: state.amount))
        XCTAssertNil(walletSendFeeRequest(state))
        state.walletPhase = .wallet(WalletContext.WalletInfo(address: address, publicKey: "key"))
        state.walletAddress = address
        XCTAssertFalse(walletSendFeesAreCovered(state, amount: state.amount))
        XCTAssertEqual(walletSendFeeRequest(state)?.walletPublicKey, "key")
    }
}
