import AppKit
import InputDataUI
import LoomCompiler; import LoomCore
import LoomTelegram; import LoomUI
import MediaRecorder
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class MediaRecorderUITests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testPreviewTransitions() throws {
        let preview = VideoRecorderLoomPreview(), media = VideoRecorderSession.mediaFactory(preview: preview)
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Sources/FeatureScreensUI/Loom/recorder.video.loom").standardized, encoding: .utf8)
        let host = LoomView(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app), frame: CGRect(x: 0, y: 0, width: 300, height: 300), media: media, trust: .app)
        let player = preview.view, container = try XCTUnwrap(player.layer)
        var pictures: [Element] = []; host.runtime.root.forEachDescendant { if $0.kind == .media { pictures.append($0) } }
        XCTAssertTrue(pictures.count == 1 && host.nativeView(for: pictures[0]) === player && player.frame == CGRect(x: 18, y: 18, width: 264, height: 264) && container.mask != nil)
        XCTAssertTrue(try media(pictures[0], { _ in }) === preview && media(XCTUnwrap(host.element(id: "progress")), { _ in }) == nil && preview.finishedPlayer.sampleBufferLayer.isHidden)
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

    func testStatusCaseTrimParsingAndSeekClamping() throws {
        let img = try XCTUnwrap(NSImage(size: NSSize(width: 2, height: 2), flipped: false) { _ in true }.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let paused = ChatRecordingPreviewData(path: "/tmp/p.mp4", duration: 2, waveform: nil, thumb: nil)
        for (status, exp) in [(.idle, "idle"), (.startingRecording, "startingRecording"), (.recording, "recording"), (.paused(info: paused), "paused"), (.madeThumbnail(img), "madeThumbnail"), (.stoppingRecording, "stoppingRecording"), (.finishRecording(path: "/tmp/f.mp4", duration: 3, id: nil, thumb: nil), "finishRecording"), (.stopped(thumb: nil), "stopped"), (.failed, "failed")] as [(VideoCameraRecordingStatus, String)] {
            XCTAssertEqual(VideoRecorderSession.statusCase(of: status), exp)
        }
        XCTAssertTrue(VideoRecorderSession.parseTrimRange(.list([.double(1.5), .double(4.5)])) == 1.5 ..< 4.5 && VideoRecorderSession.parseTrimRange(.list([.double(2), .double(2)])) == 2.0 ..< 2.0)
        for bad: Value in [.null, .list([.double(5), .double(2)]), .list([.double(1)]), .list([.double(.nan), .double(3)]), .list([.double(0), .double(.infinity)])] { XCTAssertNil(VideoRecorderSession.parseTrimRange(bad)) }
        for (sec, dur, exp) in [(3, 10, 3), (10, 10, 9.95), (-1, 10, 0), (4, .nan, 4)] as [(Double, Double, Double)] {
            XCTAssertEqual(VideoRecorderLoomPreview.clampedSeekTime(sec, duration: dur), exp, accuracy: 0.001)
        }
    }
}
