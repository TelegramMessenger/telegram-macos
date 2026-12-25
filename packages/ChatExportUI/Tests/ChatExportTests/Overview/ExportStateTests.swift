import XCTest
@testable import ChatExport

final class ExportStateTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/exports/chat")
    private let failure = ExportFailure(.history)
    private var failedChat: ExportFailedChat { ExportFailedChat(peerId: 7, reason: failure) }

    private func account() -> ExportState { ExportState(kind: .account, downloadsMedia: true) }
    private func chat() -> ExportState { ExportState(kind: .chat(title: "Friends"), downloadsMedia: false) }

    func testProgressIsKeptWithoutEffects() {
        var state = account()
        XCTAssertNil(state.update)
        for update in [ExportUpdate.progress(ExportProgress(stage: .contacts, chatCount: 4)), .encrypting(0.5)] {
            XCTAssertEqual(state.apply(update), [])
            XCTAssertEqual(state.update, update)
            XCTAssertFalse(state.isFinished)
            XCTAssertNil(state.result)
        }
    }

    func testAPlainExportIsRevealedAndReported() {
        for var state in [chat(), account()] {
            XCTAssertEqual(state.apply(.completed(url, encrypted: false)), [.finish(success: true), .hideBanner, .reveal(url), .reportCompleted])
            XCTAssertEqual(state.result, url)
            XCTAssertTrue(state.isFinished)
        }
    }

    func testAnEncryptedExportShowsItsPasswordInsteadOfTheFolder() {
        for var state in [chat(), account()] {
            XCTAssertEqual(state.apply(.completed(url, encrypted: true)), [.showPassword(url), .finish(success: true), .hideBanner])
        }
    }

    func testAnAccountExportWithFailedChatsKeepsItsBanner() {
        var plain = account()
        XCTAssertEqual(plain.apply(.completed(url, failedChats: [failedChat], encrypted: false)), [.finish(success: false)])
        XCTAssertEqual(plain.result, url)
        var encrypted = account()
        XCTAssertEqual(encrypted.apply(.completed(url, failedChats: [failedChat], encrypted: true)), [.showPassword(url), .finish(success: false)])
    }

    func testAFailedChatExportIsReportedAndAFailedAccountExportStaysInTheBanner() {
        var single = chat()
        XCTAssertEqual(single.apply(.failed(failure)), [.reportFailure(failure), .finish(success: false), .hideBanner])
        var whole = account()
        XCTAssertEqual(whole.apply(.failed(failure)), [.finish(success: false)])
    }

    func testOnlyAChatThatCannotBeWrittenEndsAnAccountExport() {
        for kind in [ExportFailure.Kind.unverified, .history, .pagination] {
            var failures = ExportFailures()
            failures.add(ExportFailure(kind), peerId: 7)
            XCTAssertNil(failures.fatal)
            XCTAssertEqual(failures.result(url, writeError: nil), .completed(url, failedChats: [ExportFailedChat(peerId: 7, reason: ExportFailure(kind))], encrypted: false))
        }
        for reason in [ExportFailure(.files, detail: "full"), ExportFailure(.folder)] {
            var failures = ExportFailures(), state = account()
            failures.add(failure, peerId: 7)
            failures.add(reason, peerId: 8)
            XCTAssertEqual(failures.fatal, reason)
            XCTAssertEqual(state.apply(failures.result(url, writeError: nil)), [.finish(success: false)])
            XCTAssertNil(state.result)
        }
        guard case let .failed(reason) = ExportFailures().result(url, writeError: CocoaError(.fileWriteOutOfSpace)) else { return XCTFail("completed") }
        XCTAssertEqual(reason.kind, .files)
    }

    func testCancellingStopsTheExportOnceAndIgnoresLateUpdates() {
        for var state in [chat(), account()] {
            _ = state.apply(.progress(ExportProgress(processed: 3)))
            XCTAssertEqual(state.cancel(), [.finish(success: false), .hideBanner])
            XCTAssertEqual(state.cancel(), [])
            XCTAssertEqual(state.apply(.completed(url, encrypted: false)), [])
            XCTAssertNil(state.result)
        }
    }

    func testClosingAFinishedAccountExportHidesItsBanner() {
        for update in [ExportUpdate.failed(failure), .completed(url, failedChats: [failedChat], encrypted: false)] {
            var whole = account()
            _ = whole.apply(update)
            XCTAssertEqual(whole.cancel(), [.hideBanner])
        }
        var single = chat()
        _ = single.apply(.failed(failure))
        XCTAssertEqual(single.cancel(), [])
    }
}
