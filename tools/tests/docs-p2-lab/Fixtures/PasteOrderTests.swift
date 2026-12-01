import Foundation
import XCTest
import SwiftSignalKit

struct ChatTextInputState {
    var inputText: String
    var selectionRange: Range<Int>
    var attributes: [Int] = []
    func attributedString() -> NSAttributedString { NSAttributedString(string: inputText) }
}
struct Presentation {
    var effectiveInput = ChatTextInputState(inputText: "", selectionRange: 0..<0)
    func withUpdatedEffectiveInputState(_ state: ChatTextInputState) -> Presentation {
        var result = self
        result.effectiveInput = state
        return result
    }
}
final class ChatDeferredSendAction {
    let test: () -> Bool
    var consumed = false
    init(_ test: @escaping () -> Bool) { self.test = test }
    var isAvailable: Bool { !consumed && test() }
    func takeIfCurrent() -> Bool {
        guard isAvailable else { return false }
        consumed = true
        return true
    }
}
public protocol Notifable: AnyObject {
    func notify(with value: Any, oldValue: Any, animated: Bool)
    func isEqual(to other: Notifable) -> Bool
}
final class WeakObserver {
    weak var value: Notifable?
    init(_ value: Notifable) { self.value = value }
}
typealias ChatPresentationInterfaceState = Presentation
public final class ChatInteraction {
    var observers: [WeakObserver] = []
    func add(observer: Notifable) { observers.append(WeakObserver(observer)) }
    func remove(observer: Notifable) { observers.removeAll { $0.value == nil || $0.value === observer } }
    func notify(_ old: Presentation) {
        for observer in observers { observer.value?.notify(with: presentation, oldValue: old, animated: false) }
    }
    var presentation = Presentation()
    var sendRevision = 0
    var pasteRevision = 0
    func captureDeferredSendAction() -> ChatDeferredSendAction {
        let revision = sendRevision
        return ChatDeferredSendAction { [weak self] in self?.sendRevision == revision }
    }
    func captureDocumentPasteAction() -> ChatDeferredSendAction {
        let revision = pasteRevision
        return ChatDeferredSendAction { [weak self] in self?.pasteRevision == revision }
    }
    func update(_ f: (Presentation) -> Presentation) { let old = presentation; presentation = f(presentation); notify(old) }
    @discardableResult func appendText(_ text: NSAttributedString, selectedRange: Range<Int>? = nil) -> Range<Int> {
        let state = presentation.effectiveInput
        let range = selectedRange ?? state.selectionRange
        let result = NSMutableString(string: state.inputText)
        result.replaceCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: text.string)
        let end = range.lowerBound + text.length
        edit(result as String, selection: end..<end)
        return range.lowerBound..<end
    }
    func edit(_ text: String, selection: Range<Int>) {
        let old = presentation
        sendRevision += 1
        presentation.effectiveInput = ChatTextInputState(inputText: text, selectionRange: selection)
        notify(old)
    }
    func send() { pasteRevision += 1; edit("", selection: 0..<0) }
}
__HELPER__
__OWNER__

final class PasteOrderTests: XCTestCase {
    func testObserverAndOwnerAreReleasedAfterCompletionAndDisposal() {
        var owner: Owner? = Owner()
        weak var weakOwner = owner
        let interaction = owner!.interaction
        let source = ValuePipe<NSAttributedString>()
        owner!.paste(source.signal())
        XCTAssertEqual(interaction.observers.count, 1)
        source.putNext(NSAttributedString(string: "A"))
        XCTAssertEqual(interaction.observers.count, 0)
        let pending = ValuePipe<NSAttributedString>()
        owner!.paste(pending.signal())
        XCTAssertEqual(interaction.observers.count, 1)
        owner = nil
        XCTAssertNil(weakOwner)
        XCTAssertEqual(interaction.observers.count, 0)
        pending.putNext(NSAttributedString(string: "late"))
        XCTAssertEqual(interaction.presentation.effectiveInput.inputText, "A")
    }
    func testRepeatedEmojiUsesUTF16InsertionBoundary() {
        let owner = Owner()
        owner.interaction.edit("😀😀", selection: 2..<2)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("😀😀", selection: 0..<0)
        owner.interaction.edit("😀😀😀", selection: 2..<2)
        source.putNext(NSAttributedString(string: "X"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "😀😀X😀")
    }
    func testBackspaceAndForwardDeleteDisambiguateRepeatedText() {
        for caret in [0, 1] {
            let owner = Owner()
            owner.interaction.edit("AAA", selection: 2..<2)
            let source = ValuePipe<NSAttributedString>()
            owner.paste(source.signal())
            owner.interaction.edit("AAA", selection: caret..<caret)
            owner.interaction.edit("AA", selection: 0..<0)
            source.putNext(NSAttributedString(string: "X"))
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "AXA")
        }
    }

    func testRepeatedTextInsertionUsesCaretRatherThanAmbiguousPrefix() {
        let owner = Owner()
        owner.interaction.edit("AAA", selection: 2..<2)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("AAA", selection: 0..<0)
        owner.interaction.edit("AAAA", selection: 1..<1)
        source.putNext(NSAttributedString(string: "X"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "AAAXA")
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 1..<1)
    }
    func testTypingInsidePendingSelectionPreservesTypedTextAndReplacesOriginal() {
        let owner = Owner()
        owner.interaction.edit("hello world", selection: 0..<5)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("hello world", selection: 2..<2)
        owner.interaction.edit("heXllo world", selection: 3..<3)
        source.putNext(NSAttributedString(string: "HI"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "HIX world")
    }
    func testMultipleEditsAreObservedBeforeReply() {
        let owner = Owner()
        owner.interaction.edit("abcd", selection: 2..<2)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("abcd", selection: 0..<0)
        owner.interaction.edit("Qabcd", selection: 1..<1)
        owner.interaction.edit("Qabcd", selection: 5..<5)
        owner.interaction.edit("QabcdZ", selection: 6..<6)
        source.putNext(NSAttributedString(string: "X"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "QabXcdZ")
    }

    func testRapidPastesKeepBothInOrder() {
        let owner = Owner()
        let first = ValuePipe<NSAttributedString>()
        let second = ValuePipe<NSAttributedString>()
        owner.paste(first.signal())
        owner.paste(second.signal())
        first.putNext(NSAttributedString(string: "A"))
        second.putNext(NSAttributedString(string: "B"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "AB")
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 2..<2)
    }
    func testOutOfOrderRepliesStillKeepPasteOrder() {
        let owner = Owner()
        let first = ValuePipe<NSAttributedString>()
        let second = ValuePipe<NSAttributedString>()
        owner.paste(first.signal())
        owner.paste(second.signal())
        second.putNext(NSAttributedString(string: "B"))
        first.putNext(NSAttributedString(string: "A"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "AB")
    }
    func testTypingDuringImportKeepsPasteAndTypedTextAndCaret() {
        let owner = Owner()
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("typed", selection: 5..<5)
        source.putNext(NSAttributedString(string: "A"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "Atyped")
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 6..<6)
    }
    func testTypingOverPendingReplacementDoesNotGetDeleted() {
        let owner = Owner()
        owner.interaction.edit("hello world", selection: 0..<5)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("typed world", selection: 5..<5)
        source.putNext(NSAttributedString(string: "HI"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "HItyped world")
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 7..<7)
    }
    func testEditBeforePendingRangeMovesInsertionWithoutMovingCaret() {
        let owner = Owner()
        owner.interaction.edit("abc", selection: 2..<2)
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.edit("Tabc", selection: 1..<1)
        source.putNext(NSAttributedString(string: "X"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "TabXc")
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 1..<1)
    }
    func testSendInvalidatesPendingImport() {
        let owner = Owner()
        let source = ValuePipe<NSAttributedString>()
        owner.paste(source.signal())
        owner.interaction.send()
        source.putNext(NSAttributedString(string: "late"))
        XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "")
    }
}
