import Foundation
import InputView

struct ChatInputDictationInsertion {
    private let text: Updated_ChatTextInputState
    private let selection: Range<Int>
    private let inherits: (ChatTextInputAttribute) -> Bool
    private let consumedTranscript: String

    init(text: Updated_ChatTextInputState, selection: Range<Int>, consumedTranscript: String = "", excludingAttribute: @escaping (ChatTextInputAttribute) -> Bool = { _ in false }) {
        self.text = text
        self.selection = selection.clamped(to: 0 ..< text.length)
        self.inherits = { !excludingAttribute($0) }
        self.consumedTranscript = consumedTranscript
    }

    var start: Int { selection.lowerBound }

    private func fragment(_ transcript: String) -> String {
        let units = text.string as NSString
        let prefix = units.substring(to: start).suffix(1), suffix = units.substring(from: selection.upperBound).prefix(1)
        return ChatInputDictationText.insertion(prefix: String(prefix), transcript: transcript, consumed: consumedTranscript, suffix: String(suffix))
    }

    func compose(_ transcript: String) -> (text: Updated_ChatTextInputState, selection: Range<Int>) {
        let insertion = Updated_ChatTextInputState(string: fragment(transcript))
        var result = text
        if insertion.length == 0 {
            result.selectionRange = selection
        } else {
            result = start > 0 ? text.replacing(selection, with: insertion, inheritingAt: start - 1, where: inherits) : text.replacing(selection, with: insertion)
            let cursor = start + insertion.length
            result.selectionRange = cursor ..< cursor
        }
        return (result, result.selectionRange)
    }

    func insertedRange(_ transcript: String) -> NSRange { NSRange(location: start, length: fragment(transcript).utf16.count) }
}

extension ChatInputDictationText {
    static func replacingSegment(_ text: Updated_ChatTextInputState, range: NSRange, with improved: String) -> (text: Updated_ChatTextInputState, range: NSRange)? {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        let segment = (text.string as NSString).substring(with: range)
        let core = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = improved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty, !replacement.isEmpty, replacement != core else { return nil }
        let leading = String(segment.prefix(while: { $0.isWhitespace })).utf16.count
        let trailing = String(segment.reversed().prefix(while: { $0.isWhitespace })).utf16.count
        let coreStart = range.location + leading
        let result = text.replacingCharacters(in: coreStart ..< NSMaxRange(range) - trailing, with: replacement)
        return (result, NSRange(location: range.location, length: leading + replacement.utf16.count + trailing))
    }
}
