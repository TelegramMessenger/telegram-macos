import XCTest
@testable import WebAppUI

final class BrowserPageRequestTests: XCTestCase {
    private enum Phase {
        case waiting
        case finished
    }

    private final class Presenter {}

    private final class Request: BrowserRequestState<Phase, Presenter> {
        var onFinish: (() -> Void)?

        override func requestDidFinish() {
            onFinish?()
        }
    }

    func testFinishDismissesBeforeRespondingAndReleasesTheRequestAfterward() {
        let window = Presenter()
        var events: [String] = []
        let request = Request(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished,
                              dispose: { events.append("dispose") })
        request.dismissPrompt = { [weak request] in
            XCTAssertFalse(request?.isCurrent(.waiting) ?? true)
            events.append("dismiss")
        }
        request.onFinish = { events.append("release") }
        request.finish { respondingWindow in
            XCTAssertTrue(respondingWindow === window)
            events.append("respond")
        }
        request.finish { _ in XCTFail("A settled request responded twice") }
        XCTAssertEqual(events, ["dispose", "dismiss", "respond", "release"])
    }

    func testLossOfPresentationCancelsAndPreventsLateCallbacks() {
        let window = Presenter()
        defer { withExtendedLifetime(window) {} }
        var canPresent = true
        let request = Request(window: window, canPresent: { canPresent }, phase: .waiting, terminalPhase: .finished)
        var events: [String] = []
        request.dismissPrompt = { events.append("dismiss") }
        request.onFinish = { events.append("release") }
        XCTAssertTrue(request.isCurrent(.waiting))
        canPresent = false
        XCTAssertFalse(request.isCurrent(.waiting))
        XCTAssertTrue(request.cancelled)
        canPresent = true
        request.finish { _ in XCTFail("An invalidated request responded") }
        XCTAssertEqual(events, ["dismiss", "release"])
    }

    func testEmojiRequestRechecksItsPhaseAfterValidatingPresentation() {
        let window = Presenter()
        defer { withExtendedLifetime(window) {} }
        var cancelDuringCheck: (() -> Void)?
        let request = Request(window: window, canPresent: {
            cancelDuringCheck?()
            return true
        }, phase: .waiting, terminalPhase: .finished)
        cancelDuringCheck = { [weak request] in request?.cancel() }
        XCTAssertFalse(request.isCurrent(.waiting))
        request.finish { _ in XCTFail("A cancelled request responded") }
    }

    func testLocationRequestCanOptOutOfRecheckingAfterPresentation() {
        let window = Presenter()
        defer { withExtendedLifetime(window) {} }
        weak var current: Request?
        let request = Request(window: window, canPresent: {
            current?.cancel()
            return true
        }, phase: .waiting, terminalPhase: .finished, recheckAfterPresentation: false)
        current = request
        XCTAssertTrue(request.isCurrent(.waiting))
        XCTAssertFalse(request.isCurrent(.waiting))
        XCTAssertTrue(request.cancelled)
    }

    func testLossOfPresenterCancelsWithoutWaitingForAVisibilityChange() throws {
        var window: Presenter? = Presenter()
        let request = Request(window: try XCTUnwrap(window), canPresent: { true }, phase: .waiting, terminalPhase: .finished)
        weak var presenter = window
        window = nil
        XCTAssertNil(presenter)
        XCTAssertFalse(request.isCurrent(.waiting))
        XCTAssertTrue(request.cancelled)
        request.finish { _ in XCTFail("A released presenter received a response") }
    }

    func testDisposalAndDismissalAreOnceOnlyEvenWhenCancellationReenters() {
        let window = Presenter()
        var events: [String] = []
        weak var current: Request?
        var request: Request? = Request(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished,
                                        dispose: {
                                            events.append("dispose")
                                            current?.cancel()
                                        })
        current = request
        request?.dismissPrompt = { events.append("dismiss") }
        request?.cancel()
        request?.cancel()
        request = nil
        XCTAssertNil(current)
        XCTAssertEqual(events, ["dispose", "dismiss"])
    }

    func testDroppingAnUnfinishedRequestReleasesItsResourcesWithoutResponding() {
        let window = Presenter()
        var events: [String] = []
        var request: Request? = Request(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished,
                                        dispose: { events.append("dispose") })
        request?.dismissPrompt = { events.append("dismiss") }
        request?.onFinish = { XCTFail("Deinitialization must not finish a request") }
        request = nil
        XCTAssertEqual(events, ["dispose", "dismiss"])
    }

    func testReplacingARequestKeepsItsLateCompletionFromClearingTheNewOne() throws {
        final class Owner {
            var request: Request?
        }

        let owner = Owner()
        let window = Presenter()
        defer { withExtendedLifetime(window) {} }
        func makeRequest(_ release: @escaping (Request) -> Void) -> Request {
            let request = Request(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished)
            request.onFinish = { [weak request] in
                if let request { release(request) }
            }
            return request
        }

        XCTAssertNil(BrowserPageRequestSlot.begin(owner, at: \.request, canPresent: { false }) { finished in
            XCTFail("A request was created without a window that could present it")
            return makeRequest(finished)
        })

        let first = try XCTUnwrap(BrowserPageRequestSlot.begin(owner, at: \.request, canPresent: { true }, create: makeRequest))
        XCTAssertTrue(BrowserPageRequestSlot.remove(&owner.request) === first)
        first.cancel()
        let second = try XCTUnwrap(BrowserPageRequestSlot.begin(owner, at: \.request, canPresent: { true }, create: makeRequest))
        XCTAssertNil(BrowserPageRequestSlot.begin(owner, at: \.request, canPresent: {
            XCTFail("The current request must prevent another presentation check")
            return true
        }, create: makeRequest))

        first.requestDidFinish()
        XCTAssertTrue(owner.request === second)
        second.finish { _ in }
        XCTAssertNil(owner.request)
    }

}
