import AppKit
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import MediaRecorder
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class MediaRecorderUITests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testPreviewTransitions() throws {
        let preview = VideoRecorderLoomPreview(), media = VideoRecorderSession.mediaFactory(preview: preview)
        let pDoc = Document(nodes: [
            Node(kind: .media, props: [Prop(.id, .constant(.string("match"))), Prop(.image, .constant(.string("videoRecorder:preview"))), Prop(.width, .constant(.int(264))), Prop(.height, .constant(.int(264))), Prop(.cornerRadius, .constant(.int(132))), Prop(.corners, .constant(["curve": "continuous"]))]),
            Node(kind: .media, props: [Prop(.id, .constant(.string("other"))), Prop(.image, .constant(.string("videoRecorder:other")))]),
            Node(kind: .zstack, children: [0, 1]),
        ], root: 2)
        let host = LoomView(document: pDoc, frame: CGRect(x: 0, y: 0, width: 300, height: 300), media: media, trust: .app)
        let player = preview.view, container = try XCTUnwrap(player.layer)
        let matchEl = try XCTUnwrap(host.element(id: "match"))
        XCTAssertTrue(player.isDescendant(of: host) && host.nativeView(for: matchEl) === player && player.frame == CGRect(x: 18, y: 18, width: 264, height: 264) && container.masksToBounds && container.cornerRadius == 132)
        if #available(macOS 10.15, *) { XCTAssertEqual(container.cornerCurve, .continuous) }
        XCTAssertTrue(preview.finishedPlayer.sampleBufferLayer.isHidden)
        preview.showFinished("/nonexistent/video.mp4", thumbnail: nil); XCTAssertFalse(preview.finishedPlayer.sampleBufferLayer.isHidden)
        preview.showLive(); XCTAssertTrue(preview.finishedPlayer.sampleBufferLayer.isHidden && !player.isHidden)
        var elements: [String: Element] = [:]; host.runtime.root.forEachDescendant { if !$0.style.id.isEmpty { elements[$0.style.id] = $0 } }
        XCTAssertTrue(try media(XCTUnwrap(elements["match"]), { _ in }) === preview && media(XCTUnwrap(elements["other"]), { _ in }) == nil)
    }

    func testStatusCaseTrimParsingAndSeekClamping() throws {
        let img = try XCTUnwrap(NSImage(size: NSSize(width: 2, height: 2), flipped: false) { _ in true }.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let paused = ChatRecordingPreviewData(path: "/tmp/p.mp4", duration: 2, waveform: nil, thumb: nil)
        for (status, exp) in [(.idle, "idle"), (.startingRecording, "startingRecording"), (.recording, "recording"), (.paused(info: paused), "paused"), (.madeThumbnail(PlatformImage(img)), "madeThumbnail"), (.stoppingRecording, "stoppingRecording"), (.finishRecording(path: "/tmp/f.mp4", duration: 3, id: nil, thumb: nil), "finishRecording"), (.stopped(thumb: nil), "stopped"), (.failed, "failed")] as [(VideoCameraRecordingStatus, String)] {
            XCTAssertEqual(VideoRecorderSession.statusCase(of: status), exp)
        }
        XCTAssertTrue(VideoRecorderSession.parseTrimRange(.list([.double(1.5), .double(4.5)])) == 1.5 ..< 4.5 && VideoRecorderSession.parseTrimRange(.list([.double(2), .double(2)])) == 2.0 ..< 2.0)
        for bad: Value in [.null, .list([.double(5), .double(2)]), .list([.double(1)]), .list([.double(.nan), .double(3)]), .list([.double(0), .double(.infinity)])] { XCTAssertNil(VideoRecorderSession.parseTrimRange(bad)) }
        for (sec, dur, range, exp) in [(3, 10, nil, 3), (10, 10, nil, 9.95), (-1, 10, nil, 0), (4, .nan, nil, 4), (0.5, 10, 1.0 ..< 5.0, 1.0), (8.0, 10, 1.0 ..< 5.0, 4.95)] as [(Double, Double, Range<Double>?, Double)] {
            XCTAssertEqual(VideoRecorderLoomPreview.clampedSeekTime(sec, duration: dur, itemRange: range).seconds, exp, accuracy: 0.001)
        }
    }
}
