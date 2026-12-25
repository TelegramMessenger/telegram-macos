import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import HostedRows
import InputDataUI
import InputView
import LoomSignalBridge
import PlatformServices
import LoomTelegramAPI
@_spi(LoomBench) import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

// Needs the media decoder (FFmpeg) in the test process, which Linux does not have yet: named in `waitingTests` of Package.swift.
extension ChatHistoryMediaModeTests {
    func testASentVideoKeepsItsFirstFrame() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("tools/tests/video-playback/fixtures/h264-rotated.mp4").path
        var sent: Media?
        let finished = expectation(description: "generated"), account = try sharedCardAccount().account
        let sending = Sender.generateMedia(for: MediaSenderContainer(path: path), account: account, isSecretRelated: false).start(next: { sent = $0.0 }, completed: { finished.fulfill() })
        wait(for: [finished], timeout: 10)
        sending.dispose()
        let preview = try XCTUnwrap((sent as? TelegramMediaFile)?.previewRepresentations.first)
        XCTAssertEqual(preview.dimensions, PixelDimensions(width: 96, height: 128))
    }
}
