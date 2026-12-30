@testable import FeatureNavigation
import SwiftSignalKit
import TelegramCore
import XCTest

final class ChatPhotoTests: XCTestCase {
    func testHiddenChatsAndLoggedOutAccountsNeitherStartNorShowAnUpload() {
        for (visible, loggedOut) in [(false, false), (true, true)] {
            let upload = Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> { _ in XCTFail("started"); return EmptyDisposable }
            let done = expectation(description: "refused")
            let work = ChatPhoto.updates(upload, visible: .single(visible), loggedOut: .single(loggedOut))
                .start(next: { _ in XCTFail("visible") }, completed: { done.fulfill() })
            wait(for: [done], timeout: 2)
            work.dispose()
        }
    }

    func testHidingOrLoggingOutStopsAnUploadWithoutRestartingIt() {
        for hide in [true, false] {
            let visible = ValuePromise(true), loggedOut = ValuePromise(false)
            var starts = 0, stops = 0, progress: [Float] = []
            let upload = Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> { subscriber in
                starts += 1
                subscriber.putNext(.progress(0.5))
                return ActionDisposable { stops += 1 }
            }
            let done = expectation(description: "stopped")
            let work = ChatPhoto.updates(upload, visible: visible.get(), loggedOut: loggedOut.get()).start(next: {
                if case let .progress(value) = $0 { progress.append(value) }
            }, completed: { done.fulfill() })
            visible.set(true)
            if hide { visible.set(false) } else { loggedOut.set(true) }
            wait(for: [done], timeout: 2)
            visible.set(true)
            loggedOut.set(false)
            XCTAssertEqual(progress, [0, 0.5])
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(stops, 1)
            work.dispose()
        }
    }
}
