import SwiftSignalKit
import ChatInputText
import Foundation; import InputTextView

public final class ChatDocumentPasteCoordinator {
    private final class Entry {
        var position: Int
        var replacements: [Range<Int>]
        let action: ChatDeferredSendAction
        let completion: (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void
        let disposable = MetaDisposable()
        var ready = false
        var value: RichTextPaste?

        init(range: Range<Int>, action: ChatDeferredSendAction, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {
            position = range.lowerBound
            replacements = range.isEmpty ? [] : [range]
            self.action = action
            self.completion = completion
        }

        func transform(replacing range: Range<Int>, insertedCount: Int, advanceAtInsertion: Bool) {
            let delta = insertedCount - range.count
            if range.upperBound < position || (range.upperBound == position && (!range.isEmpty || advanceAtInsertion)) {
                position += delta
            } else if range.lowerBound < position || (range.lowerBound == position && advanceAtInsertion) {
                position = range.lowerBound + (advanceAtInsertion ? insertedCount : 0)
            }
            replacements = replacements.flatMap { original -> [Range<Int>] in
                var result: [Range<Int>] = []
                let leftEnd = min(original.upperBound, range.lowerBound)
                if original.lowerBound < leftEnd { result.append(original.lowerBound..<leftEnd) }
                let rightStart = max(original.lowerBound, range.upperBound)
                if rightStart < original.upperBound { result.append((rightStart + delta)..<(original.upperBound + delta)) }
                return result
            }
        }
    }

    private weak var interaction: ChatInteraction?
    private let inputDisposable = MetaDisposable()
    private var entries: [Entry] = []
    private var previousText = ""
    private var draining = false
    private var applying = false

    public init() {}

    public func paste(_ signal: Signal<RichTextPaste, NoError>, interaction: ChatInteraction, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {
        if self.interaction !== interaction {
            dispose()
            self.interaction = interaction
            var previous = interaction.presentation.effectiveInput
            previousText = previous.inputText
            let input = interaction.effectiveInputUpdates
                |> map { $0.value }
                |> distinctUntilChanged
                |> deliverOnMainQueue
            inputDisposable.set(input.start(next: { [weak self] value in
                let old = previous
                previous = value
                guard let self, !self.applying, old != value else { return }
                self.observe(value.inputText, oldSelection: old.inputText == self.previousText ? old.selectionRange : nil, newSelection: value.selectionRange)
                self.drain()
            }))
        }
        observe(interaction.presentation.effectiveInput.inputText)
        let entry = Entry(range: interaction.presentation.effectiveInput.selectionRange, action: interaction.captureDocumentPasteAction(), completion: completion)
        entries.append(entry)
        entry.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak self, weak entry] value in
            guard let self, let entry, !entry.ready else { return }
            entry.value = value
            entry.ready = true
            self.drain()
        }, completed: { [weak self, weak entry] in
            guard let self, let entry, !entry.ready else { return }
            entry.ready = true
            self.drain()
        }))
    }

    public func dispose() {
        inputDisposable.set(nil)
        let entries = self.entries
        self.entries.removeAll()
        for entry in entries { entry.disposable.dispose() }
        interaction = nil
        previousText = ""
    }

    deinit {
        dispose()
        inputDisposable.dispose()
    }

    private func observe(_ text: String, oldSelection: Range<Int>? = nil, newSelection: Range<Int>? = nil) {
        guard previousText != text else { return }
        let old = Array(previousText.utf16)
        let new = Array(text.utf16)
        let delta = new.count - old.count
        var selectedEdit: Range<Int>?
        if let selection = oldSelection, selection.lowerBound >= 0, selection.upperBound <= old.count {
            var candidates = [selection]
            if selection.isEmpty, delta < 0 {
                if selection.lowerBound + delta >= 0 { candidates.append((selection.lowerBound + delta)..<selection.lowerBound) }
                if selection.lowerBound - delta <= old.count { candidates.append(selection.lowerBound..<(selection.lowerBound - delta)) }
            }
            selectedEdit = candidates.first { range in
                let count = range.count + delta
                guard count >= 0, range.lowerBound + count <= new.count,
                      newSelection == (range.lowerBound + count)..<(range.lowerBound + count) else { return false }
                return old[..<range.lowerBound].elementsEqual(new[..<range.lowerBound]) && old[range.upperBound...].elementsEqual(new[(range.lowerBound + count)...])
            }
        }
        let replaced: Range<Int>
        if let selectedEdit {
            replaced = selectedEdit
        } else {
            var prefix = 0
            while prefix < min(old.count, new.count), old[prefix] == new[prefix] { prefix += 1 }
            if prefix > 0, prefix < old.count, (0xdc00...0xdfff).contains(old[prefix]), (0xd800...0xdbff).contains(old[prefix - 1]) { prefix -= 1 }
            var suffix = 0
            while suffix < min(old.count, new.count) - prefix, old[old.count - suffix - 1] == new[new.count - suffix - 1] { suffix += 1 }
            if suffix > 0, suffix < old.count, (0xdc00...0xdfff).contains(old[old.count - suffix]), (0xd800...0xdbff).contains(old[old.count - suffix - 1]) { suffix -= 1 }
            replaced = prefix..<(old.count - suffix)
        }
        for entry in entries { entry.transform(replacing: replaced, insertedCount: replaced.count + delta, advanceAtInsertion: false) }
        previousText = text
    }

    private func drain() {
        guard !draining, let interaction else { return }
        draining = true
        defer {
            draining = false
            if entries.isEmpty {
                inputDisposable.set(nil)
                self.interaction = nil
                previousText = ""
            }
        }
        while let entry = entries.first, entry.ready || !entry.action.isAvailable {
            observe(interaction.presentation.effectiveInput.inputText)
            entries.removeFirst()
            entry.disposable.dispose()
            guard entry.action.takeIfCurrent(), let value = entry.value else { continue }
            var inserted = false
            entry.completion(value) { [self] text in
                guard !inserted else { return }
                inserted = true
                applying = true
                defer { applying = false }
                var selection = interaction.presentation.effectiveInput.selectionRange
                func apply(_ text: Updated_ChatTextInputState, replacing range: Range<Int>, advance: Bool) {
                    let result = interaction.appendText(text, selectedRange: range)
                    let delta = result.count - range.count
                    for pending in entries { pending.transform(replacing: range, insertedCount: result.count, advanceAtInsertion: advance) }
                    func mapped(_ position: Int) -> Int {
                        if position < range.lowerBound { return position }
                        if position >= range.upperBound { return position + delta }
                        return result.upperBound
                    }
                    selection = mapped(selection.lowerBound)..<mapped(selection.upperBound)
                }
                for range in entry.replacements.reversed() { apply(Updated_ChatTextInputState(), replacing: range, advance: false) }
                apply(text, replacing: entry.position..<entry.position, advance: true)
                interaction.update { current in
                    let state = current.effectiveInput
                    return current.withUpdatedEffectiveInputState(ChatTextInputState(inputText: state.inputText, selectionRange: selection, attributes: state.attributes))
                }
                previousText = interaction.presentation.effectiveInput.inputText
            }
        }
    }
}
