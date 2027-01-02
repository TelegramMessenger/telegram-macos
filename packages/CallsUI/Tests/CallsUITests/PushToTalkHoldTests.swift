import InAppSettings
import PlatformServices
import XCTest
@testable import CallsUI

final class PushToTalkHoldTests: XCTestCase {
    private func change(_ modifier: PushToTalkValue.ModifierFlag, isPressed: Bool) -> PlatformShortcutEvent {
        .modifierChanged(keyCode: modifier.keyCode, flags: modifier.flag, isPressed: isPressed)
    }

    func testHoldTransitions() {
        let shift = PushToTalkValue.ModifierFlag(keyCode: 56, flag: 1 << 17)
        func value(
            _ keys: [UInt16] = [],
            _ mouse: [Int] = [],
            _ modifiers: [PushToTalkValue.ModifierFlag] = [],
            label: String = ""
        ) -> PushToTalkValue {
            PushToTalkValue(keyCodes: keys, otherMouse: mouse, modifierFlags: modifiers, string: label)
        }
        func ended(_ value: PushToTalkValue) -> PushToTalkHold.Change {
            .ended(value, isCancelled: false)
        }
        func down(_ code: UInt16) -> PlatformShortcutEvent {
            .keyDown(code, isRepeat: false)
        }
        let cases: [(String, PushToTalkValue?, [PlatformShortcutEvent], [PushToTalkHold.Change])] = [
            ("repeat", value([0]), [down(0), .keyDown(0, isRepeat: true), .keyUp(0), .keyUp(0)], [.began, ended(value([0]))]),
            ("press after an interruption", value([0]), [down(0), .interrupted, .keyDown(0, isRepeat: true), .keyUp(0), .interrupted, down(0), .keyUp(0)], [.began, .ended(value([0]), isCancelled: true), .began, ended(value([0]))]),
            ("unrelated key", value([0]), [down(0), down(7), .keyUp(7), .keyUp(0)], [.began, ended(value([0]))]),
            ("unrelated key outlives the hold", value([0]), [down(7), down(0), .keyUp(0), down(8), .keyUp(8), .keyUp(7)], [.began, ended(value([7, 0]))]),
            ("chord", value([0, 1]), [down(0), down(1), .keyUp(0), .keyUp(1)], [.began, ended(value([0, 1]))]),
            ("mouse", value([], [3]), [.mouseDown(3), .mouseUp(4), .mouseUp(3)], [.began, ended(value([], [3]))]),
            ("modifier", value([], [], [shift]), [change(shift, isPressed: true), .modifierChanged(keyCode: 56, flags: 0, isPressed: false)], [.began, ended(value([], [], [shift]))]),
            ("modifier released before it was pressed", value([], [], [shift]), [change(shift, isPressed: false), .interrupted], []),
            ("empty binding", value(), [down(0), .keyUp(0)], []),
            ("label without inputs", value(label: "Space"), [down(0), .keyUp(0), .mouseDown(3), .mouseUp(3), change(shift, isPressed: true), .interrupted], []),
            ("recording", nil, [down(0), .mouseDown(3), .keyUp(0), .mouseUp(3)], [.began, ended(value([0], [3]))]),
            ("interrupted recording", nil, [down(0), .mouseDown(3), .interrupted, .keyUp(0), .mouseUp(3)], [.began, .ended(value([0], [3]), isCancelled: true)])
        ]
        for (name, binding, inputs, expected) in cases {
            var hold = PushToTalkHold()
            XCTAssertEqual(inputs.compactMap { hold.apply($0, binding: binding) }, expected, name)
            XCTAssertEqual(hold.activeCount, 0, name)
        }
    }

    func testModifierChordOrder() {
        typealias Flag = PushToTalkValue.ModifierFlag
        let shift = Flag(keyCode: 56, flag: 1 << 17)
        let option = Flag(keyCode: 58, flag: 1 << 19)
        let both = shift.flag | option.flag
        func chord(_ first: Flag, _ second: Flag) -> PushToTalkValue {
            PushToTalkValue(
                keyCodes: [],
                otherMouse: [],
                modifierFlags: [first, Flag(keyCode: second.keyCode, flag: both)],
                string: ""
            )
        }
        let recordings = [chord(shift, option), chord(option, shift)]
        for binding in recordings {
            for pressed in recordings {
                var active = PushToTalkHold()
                XCTAssertNil(active.apply(change(pressed.modifierFlags[0], isPressed: true), binding: binding))
                XCTAssertEqual(active.apply(change(pressed.modifierFlags[1], isPressed: true), binding: binding), .began)
                for (released, remaining) in [(shift, option), (option, shift)] {
                    var hold = active
                    let firstUp = Flag(keyCode: released.keyCode, flag: remaining.flag)
                    XCTAssertEqual(hold.apply(change(firstUp, isPressed: false), binding: binding), .ended(pressed, isCancelled: false))
                    XCTAssertNil(hold.apply(change(Flag(keyCode: remaining.keyCode, flag: 0), isPressed: false), binding: binding))
                    XCTAssertEqual(hold.activeCount, 0)
                }
                XCTAssertEqual(active.apply(.interrupted, binding: binding), .ended(pressed, isCancelled: true))
                XCTAssertNil(active.apply(.interrupted, binding: binding))
                XCTAssertEqual(active.activeCount, 0)
            }
        }
        let binding = recordings[0]
        let extraFlag = Flag(keyCode: 56, flag: both | (1 << 18))
        let mismatched: [(String, PushToTalkValue, [Flag])] = [
            ("wrong right shift key", binding, [option, Flag(keyCode: 60, flag: both)]),
            ("extra flag on held modifier", binding, [option, extraFlag]),
            ("extra flag in binding", PushToTalkValue(keyCodes: [], otherMouse: [], modifierFlags: [extraFlag, Flag(keyCode: 58, flag: both | (1 << 18))], string: ""), [option, shift])
        ]
        for (name, mismatchedBinding, presses) in mismatched {
            var hold = PushToTalkHold()
            XCTAssertTrue(presses.compactMap { hold.apply(change($0, isPressed: true), binding: mismatchedBinding) }.isEmpty, name)
            XCTAssertNil(hold.apply(.interrupted, binding: mismatchedBinding), name)
        }
    }
}
