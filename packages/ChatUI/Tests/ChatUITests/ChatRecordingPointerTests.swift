import Foundation
import InputDataUI
import InputTextView
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import XCTest
@testable import ChatCore
@testable import ChatInputPanel
@testable import ChatUI
@testable import MediaRecorder

// The pointer of these two tests is read in the window's top-down space; the recording panel does that flip itself on the Mac and needs a shared way to ask the host before Linux can run them: named in `waitingTests` of Package.swift (branch recording-panel-pointer).
extension ChatHistoryMediaModeTests {
    func testAShortPressSendsOnceAndTheClosedRecorderHearsNothing() throws {
        try recording { stage, counts in
            try stage.point(at: 0)
            stage.recorder.levels.putNext(0)
            stage.settle()
            XCTAssertEqual(stage.level, 0)
            stage.recorder.levels.putNext(2)
            stage.settle()
            XCTAssertEqual(stage.level, 2)
            for _ in 0 ..< 2 {
                try stage.point(at: 0)
                stage.release()
            }
            XCTAssertEqual(counts().sent, 1)
            XCTAssertEqual(stage.recorder.stops, 1)
            stage.panel.animateOut {}
            stage.recorder.levels.putNext(4)
            stage.settle()
            XCTAssertEqual(stage.level, 2, "no microphone level reaches a dismissed recorder")
            stage.release()
            XCTAssertEqual(counts().sent, 1)
        }
    }

    func testReleasingAwayFromTheButtonDiscardsUntilTheRecordingIsLocked() throws {
        try recording { stage, counts in
            try stage.point(at: 160)
            stage.release()
            XCTAssertTrue(stage.recorder.isCancelled)
            XCTAssertEqual(counts().sent, 0)
            XCTAssertEqual(counts().cleared, 1)
        }
        try recording { stage, counts in
            try stage.point(at: 160)
            stage.panel.dragged(dx: 0, dy: 60)
            XCTAssertFalse(stage.recorder.isCancelled)
            stage.panel.dragged(dx: 0, dy: 120)
            stage.settle()
            stage.release()
            XCTAssertFalse(stage.recorder.isCancelled, "a locked recording survives the release")
            XCTAssertEqual(counts().sent, 0)
        }
    }
}
