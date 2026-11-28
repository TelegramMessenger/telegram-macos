import Foundation
import SwiftSignalKit
import XCTest

typealias CallSessionInternalId = UUID

enum PCallResult { case success(PCallSession), fail }

final class PCallSession {
    let id: UUID
    let account: Account
    let peerId: Int

    init(sharedContext: SharedContext, account: Account, isOutgoing: Bool, incomingConferenceSource: Int?, incomingParticipants: [Int], peerId: Int, id: UUID, initialState: Int?, startWithVideo: Bool, isVideoPossible: Bool, data: Int) {
        self.id = id
        self.account = account
        self.peerId = peerId
        sharedContext.currentCall = self
    }
}

enum DropReason { case disconnect }

final class CallSessionManager {
    private var completeRequest: (() -> Void)?
    private(set) var pendingId: UUID?
    private(set) var dropped: [UUID] = []

    func request(peerId: Int, isVideo: Bool, enableVideo: Bool, internalId: UUID = UUID()) -> Signal<UUID, NoError> {
        return Signal { subscriber in
            self.pendingId = internalId
            self.completeRequest = {
                subscriber.putNext(internalId)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func acknowledgeRequest() {
        completeRequest?()
        completeRequest = nil
    }

    func drop(internalId: UUID, reason: DropReason, debugLog: Signal<String?, NoError>) {
        dropped.append(internalId)
    }
}

final class Account {
    let id = UUID()
    let callSessionManager = CallSessionManager()
    let data = Promise<Int>()
}

final class SharedContext {
    var currentCall: PCallSession?
    var active: UUID? { currentCall?.id }
    var hasActiveCall: Bool { currentCall != nil }
    let accountManager = 0
    var confirmation = Signal<Bool, NoError>.single(true)

    func presentIncoming(account: Account, peerId: Int = 10) -> UUID {
        return PCallSession(sharedContext: self, account: account, isOutgoing: false, incomingConferenceSource: nil, incomingParticipants: [], peerId: peerId, id: UUID(), initialState: nil, startWithVideo: false, isVideoPossible: true, data: 0).id
    }

    func endCurrentCall() -> Signal<Bool, NoError> {
        currentCall = nil
        return .single(true)
    }
}

final class PhoneCallUIHooks {
    static let shared = PhoneCallUIHooks()
    func getCrossAccountCallSession(_ context: SharedContext) -> PCallSession? { context.currentCall }
    func getCrossAccountGroupCall(_ context: SharedContext) -> NSObject? { nil }
}

enum ConfirmationType { case call }

func makeNewCallConfirmation(sharedContext: SharedContext, account: Account, window: Int?, newPeerId: Int, newCallType: ConfirmationType, ignoreSame: Bool) -> Signal<Bool, NoError> {
    return ignoreSame ? .single(true) : sharedContext.confirmation
}

func getPrivateCallSessionData(_ account: Account, accountManager: Int, peerId: Int) -> Signal<Int, NoError> {
    account.data.get() |> take(1)
}

enum AnalyticsEvents {
    static func callStart(video: Bool) -> Int { 0 }
}

final class Analytics {
    static let shared = Analytics()
    func send(_ event: Int) {}
}

private func launch(account: Account, sharedContext: SharedContext, ignoreSame: Bool = false) -> Signal<PCallResult, NoError> {
    let peerId = 42
    let alertWindow: Int? = nil
    let isVideo = false
    let isVideoPossible = true
    __LAUNCH__
}

final class OutgoingCallTests: XCTestCase {
    func testIncomingCallThatWasPresentedWhileTheRequestWasQueuedKeepsItsSlot() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        var shown: [UUID] = []
        let disposable = launch(account: account, sharedContext: sharedContext).start(next: { result in
            if case let .success(session) = result { shown.append(session.id) }
        })
        let incoming = sharedContext.presentIncoming(account: account)
        account.callSessionManager.acknowledgeRequest()

        XCTAssertEqual(sharedContext.active, incoming)
        XCTAssertEqual(shown, [])
        XCTAssertEqual(account.callSessionManager.dropped, account.callSessionManager.pendingId.map { [$0] })
        disposable.dispose()
    }

    func testDisposingBeforeInitialDataDoesNotStartARemoteCall() {
        let account = Account()
        let disposable = launch(account: account, sharedContext: SharedContext()).start()
        disposable.dispose()
        account.data.set(.single(1))
        XCTAssertNil(account.callSessionManager.pendingId)
    }

    func testDisposingQueuedRequestDropsItsOwnIdEvenIfAcknowledgementArrivesLate() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        let disposable = launch(account: account, sharedContext: sharedContext).start()
        let id = account.callSessionManager.pendingId
        XCTAssertNotNil(id)
        disposable.dispose()
        account.callSessionManager.acknowledgeRequest()

        XCTAssertEqual(account.callSessionManager.dropped, id.map { [$0] })
        XCTAssertNil(sharedContext.active)
    }

    func testSuccessfulAcknowledgementTransfersOwnershipWithoutDroppingTheCall() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        var publishedId: UUID?
        let disposable = launch(account: account, sharedContext: sharedContext).start(next: { result in
            if case let .success(session) = result {
                XCTAssertEqual(sharedContext.active, session.id)
                publishedId = session.id
            }
        })
        account.callSessionManager.acknowledgeRequest()
        disposable.dispose()

        XCTAssertNotNil(publishedId)
        XCTAssertEqual(publishedId, account.callSessionManager.pendingId)
        XCTAssertEqual(account.callSessionManager.dropped, [])
    }

    func testConfirmationForOldCallCannotHangUpItsReplacement() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        _ = sharedContext.presentIncoming(account: account)
        let confirmation = Promise<Bool>()
        sharedContext.confirmation = confirmation.get()
        let disposable = launch(account: account, sharedContext: sharedContext).start()

        let replacement = sharedContext.presentIncoming(account: account)
        confirmation.set(.single(true))
        XCTAssertEqual(sharedContext.active, replacement)
        XCTAssertNil(account.callSessionManager.pendingId)
        disposable.dispose()
    }

    func testRecallOfTheSameCallCanReuseItsSlot() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        let old = sharedContext.presentIncoming(account: account, peerId: 42)
        sharedContext.confirmation = .single(false)

        let disposable = launch(account: account, sharedContext: sharedContext, ignoreSame: true).start()
        XCTAssertEqual(sharedContext.active, old)
        XCTAssertNotNil(account.callSessionManager.pendingId)
        account.callSessionManager.acknowledgeRequest()
        XCTAssertEqual(sharedContext.active, account.callSessionManager.pendingId)
        XCTAssertEqual(account.callSessionManager.dropped, [])
        disposable.dispose()
    }

    func testDeclinedReplacementKeepsTheOriginalCallAndMakesNoRequest() {
        let account = Account()
        account.data.set(.single(1))
        let sharedContext = SharedContext()
        let existing = sharedContext.presentIncoming(account: account)
        sharedContext.confirmation = .single(false)

        let disposable = launch(account: account, sharedContext: sharedContext).start()
        XCTAssertEqual(sharedContext.active, existing)
        XCTAssertNil(account.callSessionManager.pendingId)
        disposable.dispose()
    }
}
