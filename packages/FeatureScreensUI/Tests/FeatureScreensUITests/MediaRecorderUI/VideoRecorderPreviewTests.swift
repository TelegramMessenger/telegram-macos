import AppKit
import LoomCompiler
import LoomApp
import LoomTelegram
@testable import LoomUI
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class VideoRecorderPreviewTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testPreviewTransitions() throws {
        let preview = VideoRecorderLoomPreview(), media = VideoRecorderSession.mediaFactory(preview: preview)
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Sources/FeatureScreensUI/Loom/recorder.video.loom").standardized, encoding: .utf8)
        let host = LoomPlatformView.openPage(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app), frame: CGRect(x: 0, y: 0, width: 300, height: 300), media: media, trust: .app)
        let player = preview.view, container = try XCTUnwrap(player.layer)
        let pictures = host.controlElements.values.filter { $0.kind == .media }; XCTAssertEqual(host.elements(where: { $0.kind == .media }).count, 1)
        XCTAssertTrue(pictures.count == 1 && host.nativeView(for: pictures[0]) === player && player.frame == CGRect(x: 18, y: 18, width: 264, height: 264) && container.mask != nil)
        XCTAssertTrue(try media(pictures[0], { _ in }) === preview && media(XCTUnwrap(host.element(withId: "progress")), { _ in }) == nil && preview.finishedPlayer.sampleBufferLayer.isHidden)
        preview.showFinished("/nonexistent/video.mp4"); XCTAssertFalse(preview.finishedPlayer.sampleBufferLayer.isHidden)
        for cut in [false, true] {
            preview.showPaused("/nonexistent/paused.mp4", duration: 1)
            let paused = try XCTUnwrap(preview.finishedPlayer.layer.sublayers?.last)
            preview.showLive(in: host); XCTAssertTrue(preview.finishedPlayer.sampleBufferLayer.isHidden && !player.isHidden && paused.superlayer != nil)
            let fade = try XCTUnwrap(paused.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation)
            XCTAssertTrue(fade.values as? [Double] == [1, 0] && fade.duration == 0.3 && fade.timingFunctions == [CAMediaTimingFunction(name: .default)])
            fade.delegate?.animationDidStop?(fade, finished: !cut); XCTAssertNil(paused.superlayer)
        }
    }
}
