import AppKit
import XCTest
import LoomCore
@testable import ChatUI

final class ChatInputSendModelTests: XCTestCase {
    private typealias State = ChatInputSendModel.State
    private typealias Part = ChatInputSendClusterLoomHost.Part

    private let behaviors = [
        "The active action follows ChatInputSendButton.update: stop wins, then inline loading shows the progress capsule, then the state kind",
        "Send and paid stars sit in the field; switching to or from them uses the field transition (0.08 s fade), everything else bounces in and fades out over 0.2 s",
        "The send slot is 40 x 40, slow mode is its timer width plus 20 (at least 40), paid stars is the provider's pill width",
        "Every part is centred in the slot: send 40 x 32, voice, stop and progress 40 x 40, cancel at its icon size, slow mode across the slot, paid stars at its width and 32 pt",
        "The dictation waveform keeps ChatDictationWaveform.iconPath's seven bars (3.5 pt apart, weights 0.5 to 1) drawn as 2 pt round-capped strokes",
        "The bubble path is pinned to its 56 x 48 box so Loom fits it without scaling",
        "The send icon morph runs only when an animated send-to-send update flips editing",
    ]

    private func state(_ kind: State.Kind, loading: Bool = false, editing: Bool = false) -> State {
        State(kind: kind, isEditing: editing, isSendEnabled: true, isInlineLoading: loading)
    }

    func testActivePart() {
        XCTAssertEqual(ChatInputSendModel.activePart(state(.voice)), .voice, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.send)), .send, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.stop, loading: true)), .stop, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.inlineCancel, loading: true)), .progress, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.inlineCancel)), .cancel, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.slowMode(text: "00:10", isBoost: false))), .slow, behaviors[0])
        XCTAssertEqual(ChatInputSendModel.activePart(state(.paidStars(amount: 5))), .paid, behaviors[0])
    }

    func testTransitions() {
        XCTAssertTrue(ChatInputSendModel.isField(.send), behaviors[1])
        XCTAssertTrue(ChatInputSendModel.isField(.paid), behaviors[1])
        XCTAssertFalse(ChatInputSendModel.isField(.voice), behaviors[1])
        let field = ChatInputSendModel.transitions(fieldInvolved: true, animated: true)
        XCTAssertEqual(field.appear, .fieldIn, behaviors[1])
        XCTAssertEqual(field.disappear, .fieldOut, behaviors[1])
        let other = ChatInputSendModel.transitions(fieldInvolved: false, animated: true)
        XCTAssertEqual(other.appear, .bounceIn, behaviors[1])
        XCTAssertEqual(other.disappear, .fadeOut, behaviors[1])
        XCTAssertNil(ChatInputSendModel.transitions(fieldInvolved: true, animated: false).appear, behaviors[1])
        XCTAssertEqual(ChatInputSendModel.hideDelay(fieldInvolved: true), 0.08, behaviors[1])
        XCTAssertEqual(ChatInputSendModel.hideDelay(fieldInvolved: false), 0.2, behaviors[1])
    }

    func testDesiredSize() {
        XCTAssertEqual(ChatInputSendModel.desiredSize(active: .voice, state: state(.voice), slowWidth: 70, paidWidth: 90), NSMakeSize(40, 40), behaviors[2])
        XCTAssertEqual(ChatInputSendModel.desiredSize(active: .slow, state: state(.slowMode(text: "1", isBoost: false)), slowWidth: 30, paidWidth: 90), NSMakeSize(40, 40), behaviors[2])
        XCTAssertEqual(ChatInputSendModel.desiredSize(active: .slow, state: state(.slowMode(text: "00:42", isBoost: false)), slowWidth: 62, paidWidth: 90), NSMakeSize(62, 40), behaviors[2])
        XCTAssertEqual(ChatInputSendModel.desiredSize(active: .paid, state: state(.paidStars(amount: 1)), slowWidth: 62, paidWidth: 90), NSMakeSize(90, 40), behaviors[2])
    }

    func testPartFrames() {
        let slot = NSMakeSize(40, 40)
        let cancel = NSMakeSize(18, 18)
        XCTAssertEqual(ChatInputSendModel.partFrame(.send, slot: slot, cancelIcon: cancel, paidWidth: 60), NSMakeRect(0, 4, 40, 32), behaviors[3])
        XCTAssertEqual(ChatInputSendModel.partFrame(.voice, slot: slot, cancelIcon: cancel, paidWidth: 60), NSMakeRect(0, 0, 40, 40), behaviors[3])
        XCTAssertEqual(ChatInputSendModel.partFrame(.cancel, slot: slot, cancelIcon: cancel, paidWidth: 60), NSMakeRect(11, 11, 18, 18), behaviors[3])
        XCTAssertEqual(ChatInputSendModel.partFrame(.slow, slot: NSMakeSize(62, 40), cancelIcon: cancel, paidWidth: 60), NSMakeRect(0, 0, 62, 40), behaviors[3])
        XCTAssertEqual(ChatInputSendModel.partFrame(.paid, slot: NSMakeSize(60, 40), cancelIcon: cancel, paidWidth: 60), NSMakeRect(0, 4, 60, 32), behaviors[3])
        XCTAssertEqual(ChatInputSendModel.partFrame(.send, slot: NSMakeSize(60, 40), cancelIcon: cancel, paidWidth: 60), NSMakeRect(10, 4, 40, 32), behaviors[3])
    }

    func testWaveBarsMatchTheIconPath() {
        var waveform = ChatDictationWaveform()
        for level in [0.2, 0.8, 0.5, 1.0, 0.3, 0.9, 0.6] as [CGFloat] {
            waveform.update(level)
        }
        let size = ChatInputSendModel.dictationWaveFrame.size
        let bars = ChatInputSendModel.waveBars(waveform, size: size)
        XCTAssertEqual(bars.count, 7, behaviors[4])
        var lines: [(x: CGFloat, top: CGFloat, bottom: CGFloat)] = []
        waveform.iconPath(size: size).applyWithBlock { element in
            if element.pointee.type == .moveToPoint {
                let p = element.pointee.points[0]
                lines.append((p.x, p.y, p.y))
            } else if element.pointee.type == .addLineToPoint, var last = lines.popLast() {
                last.bottom = element.pointee.points[0].y
                lines.append(last)
            }
        }
        XCTAssertEqual(lines.count, 7, behaviors[4])
        for (bar, line) in zip(bars, lines) {
            guard case let .list(values) = bar, values.count == 3 else { return XCTFail(behaviors[4]) }
            XCTAssertEqual(values[0].asDouble ?? 0, Double(line.x - 1), accuracy: 0.0001, behaviors[4])
            XCTAssertEqual(values[1].asDouble ?? 0, Double(line.top - 1), accuracy: 0.0001, behaviors[4])
            XCTAssertEqual(values[2].asDouble ?? 0, Double(line.bottom - line.top + 2), accuracy: 0.0001, behaviors[4])
        }
    }

    func testBubblePathIsPinnedToItsBox() {
        var motion = ChatInputSendBubbleMotion(now: 100)
        motion.update(level: 0.5)
        let step = motion.step(now: 100.016)
        XCTAssertNotNil(step, behaviors[5])
        guard let step else { return }
        let d = ChatInputSendModel.svgPath(step.path, box: ChatInputSendBubbleMotion.size)
        XCTAssertTrue(d.hasPrefix("M0 0 L0 0"), behaviors[5])
        XCTAssertTrue(d.hasSuffix("M56.00 48.00"), behaviors[5])
        XCTAssertTrue(step.gloss.minX >= 0 && step.gloss.maxX <= 56, behaviors[5])
        motion.stop(now: 100.02)
        XCTAssertNil(motion.step(now: 100.02 + ChatInputSendBubbleMotion.settleDuration + 0.01), behaviors[5])
    }

    func testIconMorph() {
        XCTAssertTrue(ChatInputSendModel.morphsIcon(old: state(.send), new: state(.send, editing: true), animated: true, first: false), behaviors[6])
        XCTAssertFalse(ChatInputSendModel.morphsIcon(old: state(.send), new: state(.send, editing: true), animated: false, first: false), behaviors[6])
        XCTAssertFalse(ChatInputSendModel.morphsIcon(old: state(.voice), new: state(.send, editing: true), animated: true, first: false), behaviors[6])
        XCTAssertFalse(ChatInputSendModel.morphsIcon(old: state(.send), new: state(.send, editing: true), animated: true, first: true), behaviors[6])
    }
}
