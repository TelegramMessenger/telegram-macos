import XCTest
import Cocoa
import WalletContext
import TelegramCore
import Postbox
import InputDataUI
import LoomAppKit; import FoundationUtils; import Colors
import TelegramUtils
import SwiftSignalKit
import LoomCore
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

    func testCommentsPreserveContentButTrimEmptyEdges() {
        XCTAssertNil(walletTransactionComment(nil))
        XCTAssertNil(walletTransactionComment(" \n "))
        XCTAssertEqual(walletTransactionComment("  hello\nworld  "), "hello\nworld")
    }

    func testRecoveryNormalization() {
        XCTAssertEqual(walletRecoveryWords("  ALPHA, beta\n\tGamma  "), ["alpha", "beta", "gamma"])
    }

    func testRecoveryPasteStripsNumberingBulletsAndQuotes() {
        let words = ["spirit", "sock", "salmon", "echo", "canvas", "gorilla", "bicycle", "frozen", "pencil", "orbit", "candy", "muffin"]
        let numbered: [(Int, String) -> String] = [
            { "\($0). \($1)" },
            { "\($0).\($1)" },
            { "\($0)) \($1)" },
            { "(\($0)) \($1)" },
            { "[\($0)] \($1)" },
            { "\($0): \($1)" },
            { "\($0) \($1)" }
        ]
        for format in numbered {
            let text = words.enumerated().map { format($0.offset + 1, $0.element) }.joined(separator: "\n")
            XCTAssertEqual(walletRecoveryWords(text), words)
        }
        XCTAssertEqual(walletRecoveryWords(words.map { "• \($0)" }.joined(separator: "\n")), words)
        XCTAssertEqual(walletRecoveryWords(words.map { "“\($0)”" }.joined(separator: "; ")), words)
        XCTAssertEqual(walletRecoveryWords("\"spirit\""), ["spirit"])
        XCTAssertEqual(walletRecoveryWords("• — 12. ;"), [])
        XCTAssertEqual(walletRecoveryWords("2"), [])
    }

    func testRecoveryPasteReordersOnlyCompleteNumberedLists() {
        let words = ["spirit", "sock", "salmon", "echo", "canvas", "gorilla", "bicycle", "frozen", "pencil", "orbit", "candy", "muffin"]
        let rowOrder = [1, 7, 2, 8, 3, 9, 4, 10, 5, 11, 6, 12]
        XCTAssertEqual(walletRecoveryWords(rowOrder.map { "\($0). \(words[$0 - 1])" }.joined(separator: " ")), words)
        let incomplete = rowOrder.dropLast().map { "\($0). \(words[$0 - 1])" }.joined(separator: " ") + " muffin"
        XCTAssertEqual(walletRecoveryWords(incomplete), rowOrder.dropLast().map { words[$0 - 1] } + ["muffin"])
    }

    func testRecoveryPasteKeepsMalformedNumberingInInputOrder() {
        let words = (1...24).map { "word\($0)" }
        let reversed = words.indices.reversed().map { "[\($0 + 1)]\(words[$0])" }.joined(separator: " ")
        XCTAssertEqual(walletRecoveryWords(reversed), words)
        for extra in ["1.", "[25]", "999999999999999999999:"] {
            XCTAssertEqual(walletRecoveryWords(extra + " " + reversed), Array(words.reversed()))
            XCTAssertEqual(walletRecoveryWords(reversed + " " + extra), Array(words.reversed()))
        }
        XCTAssertEqual(walletRecoveryWords("[2) (3] 4word ５. 6] 07:Word"), ["[2)", "(3]", "4word", "５.", "6]", "word"])
    }

    func testRecoveryPasteSelectsTwelveOrTwentyFourFields() {
        for count in [12, 24] {
            var state = importState()
            state.suggestions = .init(index: 0, words: ["old"])
            let words = (0..<count).map { "word\($0)" }
            let result = walletDistributeRecoveryWords(&state, index: 4, words: words, verification: false)
            XCTAssertEqual(result, .inserted(0..<count))
            XCTAssertEqual(state.words, words)
            XCTAssertNil(state.suggestions)
        }
    }

    func testInvalidRecoveryPasteLeavesWordsAndClearsSuggestions() {
        var state = importState()
        state.suggestions = .init(index: 0, words: ["old"])
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: ["one", "two"], verification: false), .invalidCount)
        XCTAssertEqual(state.words.count, 12)
        XCTAssertTrue(state.words.allSatisfy(\.isEmpty))
        XCTAssertNil(state.suggestions)
    }

    func testVerificationPasteTruncatesAndClearsMismatches() {
        var state = WalletImportState(words: ["", "", ""])
        state.mismatchedIndices = [1, 2]
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 1, words: ["a", "b", "c"], verification: true), .inserted(1..<3))
        XCTAssertEqual(state.words, ["", "a", "b"])
        XCTAssertTrue(state.mismatchedIndices.isEmpty)
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: ["first"], verification: true), .inserted(0..<1))
    }

    func testPhraseValidationDistinguishesVerificationFromImport() {
        var state = importState()
        XCTAssertFalse(walletIsPhraseValid(state, verification: true, isMnemonicWord: { _ in true }))
        state.words = [" alpha ", "beta"]
        XCTAssertTrue(walletIsPhraseValid(state, verification: true, isMnemonicWord: { _ in false }))
        XCTAssertFalse(walletIsPhraseValid(state, verification: false, isMnemonicWord: { $0 == "beta" }))
        state.words = ["alpha", "beta"]
        XCTAssertTrue(walletIsPhraseValid(state, verification: false, isMnemonicWord: { _ in true }))
        state.isImporting = true
        XCTAssertFalse(walletIsPhraseValid(state, verification: false, isMnemonicWord: { _ in true }))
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

    func testEmptyVerificationPasteDoesNotClearSuggestions() {
        var state = importState()
        state.suggestions = .init(index: 0, words: ["alpha"])
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: [], verification: true), .unchanged)
        XCTAssertEqual(state.suggestions?.words, ["alpha"])
    }

    func testAuthorizationCompletionIsSingleAndReentrantSafe() {
        var results: [Bool] = []
        var completion: WalletUICompletion<Bool>!
        completion = WalletUICompletion { result in
            results.append(result)
            completion.finish(false)
        }
        completion.finish(true)
        completion.finish(false)
        XCTAssertEqual(results, [true])
    }

    func testAuthorizationCancellationWinsIfItFinishesFirst() {
        var results: [Bool] = []
        let completion = WalletUICompletion<Bool> { results.append($0) }
        completion.finish(false)
        completion.finish(true)
        XCTAssertEqual(results, [false])
    }

    func testRemovedPasswordRetriesExactlyOnce() {
        var retry = WalletPasswordRetryState()
        XCTAssertTrue(retry.consumeRemovedPasswordRetry())
        XCTAssertFalse(retry.consumeRemovedPasswordRetry())
        XCTAssertFalse(retry.consumeRemovedPasswordRetry())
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

    func testTonConnectSuccessFinishesBeforeCloseAndConnectionNotification() {
        var events: [String] = []
        var approve: ((Result<Void, WalletContext.WalletError>) -> Void)?
        walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: false, setProcessing: { events.append("processing:\($0)") }, approve: { approve = $0; events.append("approve") }, finish: { events.append("finish") }, close: { events.append("close") }, connectionSucceeded: { events.append("notification") }, failure: { XCTFail() })
        XCTAssertEqual(events, ["processing:true", "approve"])
        approve?(.success(()))
        XCTAssertEqual(events, ["processing:true", "approve", "finish", "close", "notification"])
    }

    func testTonConnectDuplicateSubmitDoesNothing() {
        walletBeginTonConnectApproval(isProcessing: true, requiresAuthorization: false, setProcessing: { _ in XCTFail() }, approve: { _ in XCTFail() }, finish: { XCTFail() }, close: { XCTFail() }, connectionSucceeded: { XCTFail() }, failure: { XCTFail() })
    }

    func testTonConnectOperationApprovalOmitsConnectionToast() {
        var events: [String] = []
        walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: true, setProcessing: { _ in events.append("processing") }, approve: { callback in events.append("approve"); callback(.success(())) }, finish: { events.append("finish") }, close: { events.append("close") }, connectionSucceeded: { XCTFail() }, failure: { XCTFail() })
        XCTAssertEqual(events, ["processing", "approve", "finish", "close"])
    }

    func testTonConnectErrorsAllowRetryAndSuppressCancellationAlert() {
        for error: WalletContext.WalletError in [.network, .authorizationCancelled] {
            var processing: [Bool] = []
            var alerts = 0
            walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: false, setProcessing: { processing.append($0) }, approve: { $0(.failure(error)) }, finish: { XCTFail() }, close: { XCTFail() }, connectionSucceeded: { XCTFail() }, failure: { alerts += 1 })
            XCTAssertEqual(processing, [true, false])
            XCTAssertEqual(alerts, error == .network ? 1 : 0)
        }
    }

    func testTonConnectRejectionRunsOnceAndStillClosesAfterSuccess() {
        let completion = WalletTonConnectCompletion()
        var events: [String] = []
        completion.rejectAndClose(cancelled: { events.append("reject"); completion.finish() }, close: { events.append("close") })
        completion.rejectAndClose(cancelled: { XCTFail() }, close: { events.append("close") })
        XCTAssertEqual(events, ["reject", "close", "close"])
    }

    func testTonConnectExternalDismissalClosesOnceWithoutRejecting() {
        let completion = WalletTonConnectCompletion()
        var closes = 0
        completion.dismiss {
            closes += 1
            completion.rejectAndClose(cancelled: { XCTFail() }, close: {})
        }
        completion.dismiss { XCTFail() }
        XCTAssertEqual(closes, 1)
        let approved = WalletTonConnectCompletion()
        approved.finish()
        approved.dismiss { XCTFail() }
    }
}
