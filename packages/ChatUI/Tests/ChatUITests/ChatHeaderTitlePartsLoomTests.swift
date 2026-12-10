import XCTest
import ChatActivityGeometry
import TGUIKit
import TelegramTheme
import ShortPeerRow
import LoomCore
import LoomUI
@testable import ChatUI

final class ChatHeaderTitlePartsLoomTests: XCTestCase {
    private let legacy = [
        "ChatActivityIndicatorLayer samples 42 typing and recording frames over 0.7 s, 105 uploading frames over 1.75 s and 120 sticker frames over 2.0 s, played by linear CAKeyframeAnimations without keyTimes",
        "Typing dots are ellipses centred at (5 + 6i, 7) in the 26 x 20 y-up indicator, from 3.5 to 5 pt, alpha 0.75 + 0.25 * normalized radius",
        "Recording arcs are 3 pt round-capped strokes of ±18° around (4, 7) y-up, radius value * 5 + 5i",
        "Uploading bar slides a 13 x 5 rounded rect across the (7, 4, 13, 5) track, x = track.minX - track.width + 26 * value",
        "Sticker eyes are 6 pt wide stroked ellipses 11 - 2 * heightProgress tall, pupils 4 pt, in a 24 x 20 box",
        "ChatActivitiesView puts the indicator at (0, -4), (0, -1) for the sticker, and the text after the indicator width",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func layout(_ text: String) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: .systemBlue, font: .normal(.text)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    private func record(_ value: Value) -> LoomRecord? {
        if case let .record(record) = value { return record }
        return nil
    }

    private func numbers(_ value: Value?) -> [Double] {
        value?.asList?.compactMap { $0.asDouble } ?? []
    }

    private let activity = ActivitiesTheme(textColor: NSColor(rgb: 0x3390EC), backgroundColor: .clear)

    func testNoneAndMissingTextProduceNoActivity() {
        let none = record(ChatHeaderActivityLoom.value(animation: .none, layout: layout("typing"), theme: activity))
        XCTAssertEqual(none?["kind"]?.asString, "", legacy[5])
        let empty = record(ChatHeaderActivityLoom.value(animation: .text, layout: nil, theme: activity))
        XCTAssertEqual(empty?["kind"]?.asString, "", legacy[5])
    }

    func testTypingDotsMatchLegacyFrames() throws {
        let value = try XCTUnwrap(record(ChatHeaderActivityLoom.value(animation: .text, layout: layout("typing"), theme: activity)))
        XCTAssertEqual(value["kind"]?.asString, "typing")
        XCTAssertEqual(value["d"]?.asDouble, 0.7, legacy[0])
        XCTAssertEqual(value["iw"]?.asDouble, 26, legacy[5])
        XCTAssertEqual(value["iy"]?.asDouble, -4, legacy[5])
        let dots = value["dots"]?.asList ?? []
        XCTAssertEqual(dots.count, 3, legacy[1])
        for (index, dot) in dots.enumerated() {
            let fields = try XCTUnwrap(record(dot))
            let scales = numbers(fields["s"])
            let alphas = numbers(fields["o"])
            XCTAssertEqual(scales.count, 42, legacy[0])
            XCTAssertEqual(alphas.count, 42, legacy[0])
            let frames = (0 ..< 42).map { typingDotsFrame(CGFloat($0) / 42)[index] }
            for (sample, frame) in zip(scales, frames) {
                XCTAssertEqual(sample, Double(frame.rect.width / 5), accuracy: 1e-9, legacy[1])
            }
            for (sample, frame) in zip(alphas, frames) {
                XCTAssertEqual(sample, Double(frame.alpha), accuracy: 1e-9, legacy[1])
            }
            XCTAssertEqual(fields["x"]?.asDouble ?? 0, Double(5 + 6 * CGFloat(index) - 2.5), accuracy: 1e-9, legacy[1])
            XCTAssertEqual(fields["y"]?.asDouble ?? 0, Double(20 - 7 - 2.5), accuracy: 1e-9, legacy[1])
        }
    }

    func testRecordingArcsKeepStrokeAndCaps() throws {
        let value = try XCTUnwrap(record(ChatHeaderActivityLoom.value(animation: .recording, layout: layout("recording"), theme: activity)))
        let arcs = value["arcs"]?.asList ?? []
        XCTAssertEqual(arcs.count, 3, legacy[2])
        for (index, arc) in arcs.enumerated() {
            let fields = try XCTUnwrap(record(arc))
            let sizes = numbers(fields["w"])
            let xs = numbers(fields["cx"])
            let up = numbers(fields["cu"])
            let down = numbers(fields["cd"])
            XCTAssertEqual(sizes.count, 42, legacy[0])
            for sample in 0 ..< 42 {
                let radius = Double(recordingArcsFrame(CGFloat(sample) / 42)[index].radius)
                XCTAssertEqual(sizes[sample], radius * 2 + 3, accuracy: 1e-9, legacy[2])
                XCTAssertEqual(xs[sample], radius * cos(18 * .pi / 180), accuracy: 1e-6, legacy[2])
                XCTAssertEqual(up[sample], -radius * sin(18 * .pi / 180), accuracy: 1e-6, legacy[2])
                XCTAssertEqual(down[sample], radius * sin(18 * .pi / 180), accuracy: 1e-6, legacy[2])
            }
            let size = fields["size"]?.asDouble ?? 0
            XCTAssertEqual(size, (sizes.max() ?? 0), accuracy: 1e-9, legacy[2])
            XCTAssertEqual(fields["x"]?.asDouble ?? 0, 4 - size / 2, accuracy: 1e-9, legacy[2])
            XCTAssertEqual(fields["y"]?.asDouble ?? 0, 13 - size / 2, accuracy: 1e-9, legacy[2])
        }
    }

    func testUploadingBarSlidesLinearly() throws {
        let value = try XCTUnwrap(record(ChatHeaderActivityLoom.value(animation: .uploading, layout: layout("sending"), theme: activity)))
        XCTAssertEqual(value["d"]?.asDouble, 1.75, legacy[0])
        let bar = try XCTUnwrap(record(value["bar"] ?? .null))
        XCTAssertEqual(bar["x"]?.asDouble, -6, legacy[3])
        XCTAssertEqual(bar["y"]?.asDouble, 11, legacy[3])
        let xs = numbers(bar["xs"])
        XCTAssertEqual(xs.count, 2)
        XCTAssertEqual(xs[1], 26 * 104 / 105, accuracy: 1e-9, legacy[3])
        let track = try XCTUnwrap(record(value["track"] ?? .null))
        XCTAssertEqual(track["x"]?.asDouble, 7, legacy[3])
        XCTAssertEqual(track["y"]?.asDouble, 11, legacy[3])
        XCTAssertEqual(track["w"]?.asDouble, 13, legacy[3])
        XCTAssertEqual(track["h"]?.asDouble, 5, legacy[3])
    }

    func testStickerKeysFollowLegacySegments() throws {
        let value = try XCTUnwrap(record(ChatHeaderActivityLoom.value(animation: .choosingSticker, layout: layout("choosing"), theme: activity)))
        XCTAssertEqual(value["iw"]?.asDouble, 24, legacy[4])
        XCTAssertEqual(value["iy"]?.asDouble, -1, legacy[5])
        let times = numbers(value["t"])
        XCTAssertEqual(times.count, 5)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last ?? 0, 1, accuracy: 1e-9, legacy[0])
        XCTAssertEqual(times[1], 0.25 * 120 / 119, accuracy: 1e-9, legacy[0])
        XCTAssertEqual(numbers(value["ox"]).first ?? 0, -1, accuracy: 1e-9, legacy[4])
        XCTAssertEqual(numbers(value["ox"])[2], 1, accuracy: 1e-9, legacy[4])
        XCTAssertEqual(numbers(value["eo"])[1], 10.0 / 7.0, accuracy: 1e-9, legacy[4])
        XCTAssertEqual(numbers(value["ei"])[1], 0.8, accuracy: 1e-9, legacy[4])
        XCTAssertEqual(numbers(value["px"])[1], 1.5, accuracy: 1e-9, legacy[4])
        XCTAssertEqual(value["left"]?.asDouble, 5, legacy[4])
        XCTAssertEqual(value["right"]?.asDouble, 13, legacy[4])
    }

    func testAvatarElementIdCarriesTheDocumentKey() {
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: ""), "avatar", "The standalone title screen tags the drawn avatar avatar")
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: "title"), "title|avatar", "The header document draws HeaderTitle with ns title|, so the story transition anchors on title|avatar")
    }

    func testCompanionHoleMatchesCompanionMask() {
        let hole = ChatHeaderTitlePartsImages.hole(side: 32)
        XCTAssertEqual(hole.width, 51, "CompanionMask cuts the next avatar's rect, 17 pt to the right, outset by 2 pt")
        XCTAssertEqual(hole.height, 36)
        XCTAssertEqual(hole.y, -2)
        XCTAssertTrue(hole.path.hasPrefix("M0 2.0000 H32.0000 V34.0000 H0 Z M51.0000 18.0000 C"))
    }

    func testEmptyRecordsAreOff() {
        XCTAssertEqual(record(ChatHeaderTitleParts.emptyActivity)?["on"], .bool(false))
        XCTAssertEqual(record(ChatHeaderTitleParts.emptyMark)?["on"], .bool(false))
        XCTAssertEqual(record(ChatHeaderTitleParts.emptyTopic)?["on"], .bool(false))
        XCTAssertEqual(record(ChatHeaderTitleParts.hostedAvatar)?["mode"]?.asString, "hosted")
        let typing = record(ChatHeaderActivityLoom.value(animation: .text, layout: layout("typing"), theme: activity))
        XCTAssertEqual(typing?["on"], .bool(true))
    }

    private func ring(_ value: Value) -> LoomRecord? {
        record(value)
    }

    func testStoryRingSegmentsFollowLegacyCounters() throws {
        let value = try XCTUnwrap(ring(ChatHeaderStoryRingLoom.value(.init(hasUnseen: true, closeFriends: false, live: false, total: 3, unseen: 1), available: 26, loading: false)))
        XCTAssertEqual(value["size"]?.asDouble, 32, "The ring is the 26 pt avatar plus 3 pt on each side")
        let passes = value["passes"]?.asList ?? []
        XCTAssertEqual(passes.count, 2, "Seen segments draw in the inactive gradient, unseen ones in the active gradient")
        let seen = try XCTUnwrap(record(passes[0]))
        let unseen = try XCTUnwrap(record(passes[1]))
        XCTAssertEqual(seen["lw"]?.asDouble, 2, "hasUnseen strokes at the active 2 pt width")
        XCTAssertEqual(seen["path"]?.asString?.filter { $0 == "M" }.count, 2)
        XCTAssertEqual(unseen["path"]?.asString?.filter { $0 == "M" }.count, 1)
        XCTAssertEqual(unseen["colors"]?.asList?.compactMap { $0.asString }, [NSColor(rgb: 0x34C76F).loomSRGBHex, NSColor(rgb: 0x3DA1FD).loomSRGBHex])
    }

    func testStoryRingFullCircleCases() throws {
        let single = try XCTUnwrap(ring(ChatHeaderStoryRingLoom.value(.init(hasUnseen: false, closeFriends: false, live: false, total: 1, unseen: 0), available: 26, loading: false)))
        let full = try XCTUnwrap(record((single["passes"]?.asList ?? [])[0]))
        XCTAssertEqual(full["k"]?.asString, "full")
        XCTAssertEqual(full["lw"]?.asDouble, 1, "Seen stories stroke at the inactive 1 pt width")
        let x = try XCTUnwrap(full["x"]?.asDouble)
        let w = try XCTUnwrap(full["w"]?.asDouble)
        XCTAssertEqual(x, 0.5, accuracy: 0.01, "The full ring is the 32 pt ellipse inset by half the line width")
        XCTAssertEqual(w, 31, accuracy: 0.01)
        let live = try XCTUnwrap(ring(ChatHeaderStoryRingLoom.value(.init(hasUnseen: true, closeFriends: false, live: true, total: 4, unseen: 2), available: 26, loading: true)))
        XCTAssertEqual((live["passes"]?.asList ?? []).count, 1, "Live stories are never segmented")
        XCTAssertEqual(live["loading"], .bool(true))
        XCTAssertEqual(live["count"]?.asDouble, 30, "The loading replicator draws 30 dashes")
        XCTAssertEqual(live["step"]?.asDouble ?? 0, 360 * 0.0333, accuracy: 1e-9)
    }
}
