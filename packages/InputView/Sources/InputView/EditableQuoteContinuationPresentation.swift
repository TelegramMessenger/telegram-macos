import Foundation
import LoomCore

enum EditableQuoteContinuationPresentation {
    private static let runtime = EditableLoom.runtime("input.editable.quote-continuation")

    static func continuingQuote(in storage: NSAttributedString, selection: NSRange) -> TextInputTextQuoteAttribute? {
        guard let runtime, selection.location > 0, selection.location <= storage.length else { return nil }
        let text = storage.string as NSString
        let previousIndex = selection.location - 1
        let previous = Int(text.character(at: previousIndex))
        let next: Value = selection.location < text.length ? .int(Int(text.character(at: selection.location))) : .null
        let quote = originalValue(storage.attribute(TextInputAttributes.quote, at: previousIndex, effectiveRange: nil)) as? TextInputTextQuoteAttribute
        let args: [Value] = [.int(selection.length), .int(previous), next, .bool(quote != nil)]
        return runtime.run("resolveContinuation", args, reading: "continuesQuote")?.isTruthy == true ? quote : nil
    }

    static func appliesPendingQuote(at location: Int, selection: NSRange) -> Bool {
        runtime?.run("resolvePendingQuote", [.int(location), .int(selection.location), .int(selection.length)], reading: "appliesQuote")?.isTruthy == true
    }
}
