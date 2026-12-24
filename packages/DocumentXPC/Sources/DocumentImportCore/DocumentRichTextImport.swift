import DocumentRecords
import Foundation

public protocol DocumentRichText {
    typealias File = (contents: Data?, name: String?)
    var text: String { get }
    var attachments: [Range<Int>] { get }
    func removing(_ ranges: [Range<Int>]) -> Self
    func visitRuns(_ visit: (DocumentTextRun, File?) -> Bool)
}

public enum DocumentRichTextImport {
    public static func text<Source: DocumentRichText>(_ data: Data, format: DocumentTextFormat, read: (Data, [DocumentTextFormat]) -> Source?, attach: (Data, String) -> DocumentTextAttachment?) -> DocumentAttributedText? {
        let sanitized = format.isSanitized
        guard !data.isEmpty, data.count <= format.maximumBytes, let formats = readers(for: format.sourceFormat), var source = read(data, formats),
              source.text.utf16.count <= (sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits) else { return nil }
        if sanitized { source = withoutAttachments(source) }
        let maximumRuns = sanitized ? DocumentTextPolicy.maximumRuns : DocumentLimits.maximumRuns
        var runs: [DocumentTextRun] = []
        source.visitRuns { run, file in
            guard runs.count < maximumRuns else { return false }
            var run = run
            run.foreground = run.foreground.map(clamped)
            run.background = run.background.map(clamped)
            if sanitized { run.link = DocumentTextPolicy.safeLink(run.link) }
            if let file {
                guard let contents = file.contents, let attachment = attach(contents, fileName(file.name ?? "attachment")) else { return false }
                run.attachment = attachment
            }
            runs.append(run)
            return true
        }
        let text = source.text
        guard (runs.last.map { $0.location + $0.length } ?? 0) == text.utf16.count else { return nil }
        let result = DocumentAttributedText(text: text, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }

    private static func readers(for format: DocumentTextFormat) -> [DocumentTextFormat]? {
        switch format {
        case .rtf: return [.rtfd, .rtf]
        case .rtfd, .html: return [format]
        default: return nil
        }
    }

    private static func withoutAttachments<Source: DocumentRichText>(_ source: Source) -> Source {
        var removed = IndexSet()
        source.attachments.forEach { removed.insert(integersIn: $0) }
        for (index, unit) in source.text.utf16.enumerated() where unit == 0xfffc { removed.insert(index) }
        return removed.isEmpty ? source : source.removing(removed.rangeView.map { $0 })
    }

    private static func fileName(_ path: String) -> String {
        path.unicodeScalars.split(separator: "/").last.map { String($0) } ?? ""
    }

    private static func clamped(_ color: [Double]) -> [Double] {
        color.map { min(1, max(0, $0)) }
    }
}
