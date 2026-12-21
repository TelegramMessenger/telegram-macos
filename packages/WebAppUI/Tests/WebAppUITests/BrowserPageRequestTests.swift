import AppKit
import SwiftSignalKit
import LoomAppKit; import Colors
import XCTest
@testable import WebAppUI

final class BrowserPageRequestTests: XCTestCase {
    private enum Phase {
        case waiting
        case finished
    }

    private final class Request: BrowserPageRequest<Phase> {
        var onFinish: (() -> Void)?

        override func requestDidFinish() {
            onFinish?()
        }
    }

    private func makeWindow() -> Window {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 160, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testFinishDismissesBeforeRespondingAndReleasesTheRequestAfterward() {
        let window = makeWindow()
        defer { window.close() }
        let request = Request(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished)
        var events: [String] = []
        request.disposable.set(ActionDisposable { events.append("dispose") })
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
        let window = makeWindow()
        defer { window.close() }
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
        let window = makeWindow()
        defer { window.close() }
        var cancelDuringCheck: (() -> Void)?
        let request = Request(window: window, canPresent: {
            cancelDuringCheck?()
            return true
        }, phase: .waiting, terminalPhase: .finished)
        cancelDuringCheck = { [weak request] in request?.cancel() }
        XCTAssertFalse(request.isCurrent(.waiting))
        request.finish { _ in XCTFail("A cancelled request responded") }
    }

    func testReplacingARequestKeepsItsLateCompletionFromClearingTheNewOne() throws {
        final class Owner {
            var request: Request?
        }

        let owner = Owner()
        let window = makeWindow()
        defer { window.close() }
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
