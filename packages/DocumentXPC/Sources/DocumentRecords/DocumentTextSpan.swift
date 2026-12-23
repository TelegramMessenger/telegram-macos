public struct DocumentTextSpan {
    public let text: String
    public let run: DocumentTextRun?
}

extension DocumentAttributedText {
    public var spans: [DocumentTextSpan]? {
        guard isValid else { return nil }
        let units = Array(text.utf16)
        var result: [DocumentTextSpan] = []
        result.reserveCapacity(runs.count)
        var start = 0
        func append(until end: Int, _ run: DocumentTextRun?) {
            guard start < end else { return }
            result.append(DocumentTextSpan(text: String(decoding: units[start ..< end], as: UTF16.self), run: run))
            start = end
        }
        for run in runs {
            append(until: run.location, nil)
            append(until: run.location + run.length, run)
        }
        append(until: units.count, nil)
        return result
    }
}
