import Foundation

public struct DesktopTextState: Equatable {
    public var text: String
    public var selection: NSRange
    public var marked: NSRange?

    public init(text: String, selection: NSRange, marked: NSRange? = nil) {
        (self.text, self.selection, self.marked) = (text, selection, marked)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection && lhs.marked == rhs.marked && lhs.text.utf16.elementsEqual(rhs.text.utf16)
    }
}

public final class DesktopTextEditor: PlatformTextEditing {
    private struct Moment {
        let text: NSAttributedString
        let selection: NSRange
    }

    private enum Step {
        case moment(Moment)
        case action(() -> Void)
    }

    private enum Travel { case back, forth }

    private enum Stroke {
        case typing, deleting

        init?(_ inserted: String) {
            switch inserted.count {
            case 0: self = .deleting
            case 1 where inserted.first?.isNewline == false: self = .typing
            default: return nil
            }
        }
    }

    public static let undoLimit = 200

    public weak var host: PlatformTextEditingHost?
    public var inherits: ([NSAttributedString.Key: Any], Bool) -> [NSAttributedString.Key: Any] = { attributes, _ in attributes }
    public var onProgrammaticChange: (() -> Void)?
    public var typingAttributes: [NSAttributedString.Key: Any] = [:]
    public var allowsHistoryChanges: (() -> Bool)?

    private let storage = NSMutableAttributedString(string: "")
    private var selection = NSRange(location: 0, length: 0)
    private var marked: NSRange?
    private var composed: Moment?
    private var past: [Step] = []
    private var future: [Step] = []
    private var travel: Travel?
    private var run: (stroke: Stroke, caret: NSRange)?

    public init() {}

    public var string: String { storage.string }
    public var state: DesktopTextState { DesktopTextState(text: string, selection: selection, marked: marked) }
    public var isApplyingHistory: Bool { travel != nil }
    public var canUndo: Bool { composed != nil || !past.isEmpty }
    public var canRedo: Bool { composed == nil && !future.isEmpty }
    public func attributedString() -> NSAttributedString { NSAttributedString(attributedString: storage) }
    public func selectedRange() -> NSRange { selection }
    public func markedRange() -> NSRange { marked ?? NSRange(location: NSNotFound, length: 0) }

    @discardableResult
    public func take(_ wanted: DesktopTextState) -> Bool {
        let wanted = DesktopTextState(text: wanted.text, selection: wanted.selection.clamped(to: wanted.text.utf16.count), marked: wanted.marked?.clamped(to: wanted.text.utf16.count))
        if let edit = Self.edit(from: string, to: wanted.text, near: wanted.marked.map(NSMaxRange) ?? NSMaxRange(wanted.selection)) {
            if wanted.marked == nil, edit.text.isEmpty, edit.range == marked, cancelComposition() {
                host?.editorTextChanged()
                return state == wanted
            }
            guard host?.allowsEditorChange(in: edit.range, replacement: edit.text) ?? true else { return false }
            let stroke = wanted.marked == nil && composed == nil ? Stroke(edit.text) : nil
            let continues = stroke != nil && run?.stroke == stroke && run?.caret == selection && isAtCaret(edit.range) && (stroke == .deleting || edit.range.length == 0)
            if !continues { compose(wanted.marked != nil) }
            splice(edit.range, NSAttributedString(string: edit.text, attributes: isAtCaret(edit.range) ? typingAttributes : inherited(at: NSRange(location: edit.range.location, length: 0))))
            settle(selection: wanted.selection, marked: wanted.marked, fromWindow: true)
            if stroke == .deleting { inheritTyping() }
            run = stroke.map { ($0, selection) }
            host?.editorTextChanged()
        } else {
            if wanted.marked != nil { compose(true) }
            let previous = selection
            settle(selection: wanted.selection, marked: wanted.marked, fromWindow: true)
            if selection != previous {
                run = nil
                inheritTyping()
            }
        }
        return state == wanted
    }

    public func setSelectedRange(_ range: NSRange) {
        let previous = selection
        selection = filtered(range.clamped(to: storage.length))
        guard selection != previous else { return }
        run = nil
        inheritTyping()
        host?.editorSelectionChanged()
        onProgrammaticChange?()
    }

    public func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange) {
        if text.isEmpty, cancelComposition() { return changedByCode() }
        let target = target(replacementRange), length = text.utf16.count
        guard host?.allowsEditorChange(in: target, replacement: text) ?? true else { return }
        compose(true)
        splice(target, NSAttributedString(string: text, attributes: typingAttributes))
        let caret = NSRange(location: target.location + min(length, max(0, selectedRange.location)), length: selectedRange.length)
        settle(selection: caret, marked: length == 0 ? nil : NSRange(location: target.location, length: length))
        changedByCode()
    }

    public func unmarkText() {
        guard marked != nil else { return }
        settle(selection: selection, marked: nil)
        onProgrammaticChange?()
    }

    public func insertText(_ text: String, replacementRange: NSRange) {
        replaceText(in: target(replacementRange), with: NSAttributedString(string: text, attributes: typingAttributes))
    }

    public func replaceText(in range: NSRange, with text: NSAttributedString) {
        let range = range.clamped(to: storage.length)
        guard host?.allowsEditorChange(in: range, replacement: text.string) ?? true else { return }
        compose(false)
        splice(range, text)
        settle(selection: NSRange(location: range.location + text.length, length: 0), marked: nil)
        changedByCode()
    }

    public func reset(_ text: NSAttributedString, selection wanted: NSRange) {
        clearHistory()
        marked = nil
        storage.setAttributedString(text)
        selection = wanted.clamped(to: storage.length)
        inheritTyping()
        onProgrammaticChange?()
    }

    public func registerUndo(named _: String?, _ action: @escaping () -> Void) { record(.action(action)) }

    public func clearHistory() {
        (past, future, composed, run) = ([], [], nil, nil)
    }

    public func undo() { move(.back) }
    public func redo() { move(.forth) }

    private func move(_ direction: Travel) {
        guard travel == nil, allowsHistoryChanges?() ?? true, direction == .back || composed == nil else { return }
        let step: Step
        let now = Moment(text: attributedString(), selection: selection)
        if direction == .back, let started = composed {
            (composed, step) = (nil, .moment(started))
        } else {
            guard let last = direction == .back ? past.popLast() : future.popLast() else { return }
            step = last
            if case .moment = step { direction == .back ? future.append(.moment(now)) : past.append(.moment(now)) }
        }
        travel = direction
        switch step {
        case let .moment(moment):
            marked = nil
            storage.setAttributedString(moment.text)
            selection = moment.selection.clamped(to: storage.length)
            inheritTyping()
        case let .action(action): action()
        }
        (travel, run) = (nil, nil)
        host?.editorHistoryApplied()
        changedByCode()
    }

    private func record(_ step: Step) {
        run = nil
        switch travel {
        case .back: future.append(step)
        case .forth: past.append(step)
        case nil:
            future = []
            past.append(step)
            if past.count > Self.undoLimit { past.removeFirst() }
        }
    }

    private func compose(_ composing: Bool) {
        guard travel == nil, composed == nil else { return }
        let now = Moment(text: attributedString(), selection: selection)
        if composing { composed = now } else { record(.moment(now)) }
    }

    private func cancelComposition() -> Bool {
        guard let started = composed else { return false }
        storage.setAttributedString(started.text)
        settle(selection: started.selection, marked: nil)
        return true
    }

    private func settle(selection wanted: NSRange, marked: NSRange?, fromWindow: Bool = false) {
        self.marked = marked
        let previous = selection
        selection = marked == nil ? filtered(wanted.clamped(to: storage.length)) : wanted.clamped(to: storage.length)
        if marked == nil, let started = composed {
            composed = nil
            if !started.text.string.utf16.elementsEqual(string.utf16) { record(.moment(started)) } else if fromWindow { storage.setAttributedString(started.text) }
        }
        if selection != previous { host?.editorSelectionChanged() }
    }

    private func filtered(_ range: NSRange) -> NSRange { (host?.filterEditorSelection(range, from: selection) ?? range).clamped(to: storage.length) }
    private func target(_ range: NSRange) -> NSRange { range.location == NSNotFound ? marked ?? selection : range.clamped(to: storage.length) }

    private func changedByCode() {
        host?.editorTextChanged()
        onProgrammaticChange?()
    }

    private func splice(_ range: NSRange, _ text: NSAttributedString) {
        guard Range(range, in: string) == nil else { return storage.replaceCharacters(in: range, with: text) }
        let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(0 ..< range.location)))
        changed.append(text)
        changed.append(storage.attributedSubstring(from: NSRange(NSMaxRange(range) ..< storage.length)))
        storage.setAttributedString(changed)
    }

    private func inheritTyping() { typingAttributes = inherited(at: selection) }

    private func isAtCaret(_ range: NSRange) -> Bool {
        let active = marked.map { NSUnionRange($0, selection) } ?? selection
        return range.location <= NSMaxRange(active) && NSMaxRange(range) >= active.location
    }

    private func inherited(at place: NSRange) -> [NSAttributedString.Key: Any] {
        guard storage.length > 0 else { return [:] }
        let source = max(0, place.location - 1), around = NSRange(source ..< min(place.location + 1, storage.length))
        let attributes = storage.attributes(at: source, effectiveRange: nil)
        guard place.location > 0 else { return inherits(attributes, place.length > 0) }
        let inside = attributes.filter { key, _ in
            var shared = around
            _ = storage.attribute(key, at: source, longestEffectiveRange: &shared, in: around)
            return shared.length == 2
        }
        return inherits(attributes, false).merging(inherits(inside, true)) { $1 }
    }

    static func edit(from old: String, to new: String, near caret: Int) -> (range: NSRange, text: String)? {
        let before = Array(old.utf16), after = Array(new.utf16), shorter = min(before.count, after.count)
        guard before != after else { return nil }
        let matching = zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count
        var tail = min(matching, max(0, after.count - caret))
        var head = zip(before, after).prefix { $0 == $1 }.count
        if head + tail < shorter { tail = min(matching, shorter - head) }
        head = min(head, shorter - tail)
        if head > 0, UTF16.isLeadSurrogate(before[head - 1]) { head -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(before[before.count - tail]) { tail -= 1 }
        let inserted = String(decoding: after[head ..< after.count - tail], as: UTF16.self)
        return (NSRange(location: head, length: before.count - tail - head), inserted)
    }
}

private extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let start = Swift.max(0, Swift.min(location, length))
        return NSRange(location: start, length: Swift.max(0, Swift.min(self.length, length - start)))
    }
}
