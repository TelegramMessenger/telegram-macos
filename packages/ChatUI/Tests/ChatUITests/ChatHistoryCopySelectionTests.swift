import Foundation
import InAppSettings
import InputDataUI
import LoomSignalBridge
import PlatformServices
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testTheCopyKeyTakesTheWordsSelectedInAMessage() throws {
        let text = "first line\nplain words\nlast line"
        try withHistory(text, links: []) { mouse in
            let start = mouse.point(1)
            try mouse.send(.mouseDown, start)
            for step in [20, 40] as [CGFloat] { try mouse.send(.mouseDragged, CGPoint(x: start.x + step, y: start.y)) }
            try mouse.send(.mouseUp, CGPoint(x: start.x + 40, y: start.y))
            let range = try XCTUnwrap(mouse.highlighted().first)

            DeviceSettings.enableRTF = false; defer { DeviceSettings.enableRTF = true }
            let platform = Platform.current, board = MemoryPasteboard()
            Platform.install(Platform.headless(pasteboard: board))
            defer { Platform.install(platform) }
            #if canImport(AppKit)
            _ = try XCTUnwrap(mouse.window.firstResponder).tryToPerform(NSSelectorFromString("copy:"), with: nil)
            #else
            mouse.window.makeKeyAndOrderFront(nil)
            mouse.window.sendEvent(UITestBootstrap.key(8, .command, characters: "c", in: mouse.window))
            #endif
            let deadline = Date(timeIntervalSinceNow: 2)
            while !board.hasString, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            XCTAssertEqual(board.string(forType: .string), (text as NSString).substring(with: range))
            XCTAssertEqual(board.types, [.string], "without formatting")
        }
    }
}
