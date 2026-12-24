import Foundation
import DocumentTextCore
import DocumentXPC

extension DocumentParser {
    @available(macOS 12.0, *)
    static func importMarkdown(data: Data, sanitized: Bool = false) -> DocumentMarkdownText? {
        guard !data.isEmpty, data.count <= 2_097_152, let string = try? NSAttributedString(markdown: data, options: .init()), string.length <= 400_000 else { return nil }
        var runs: [DocumentMarkdownText.Run] = []
        var valid = true
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, stop in
            guard runs.count < 20_000 else { valid = false; stop.pointee = true; return }
            var components: [DocumentMarkdownText.Component] = []
            if let intent = attributes[NSAttributedString.Key("NSPresentationIntent")] as? PresentationIntent {
                guard intent.components.count <= 128 else { valid = false; stop.pointee = true; return }
                for component in intent.components {
                    let kind: Int
                    var value = 0
                    var hint: String?
                    var columns: [Int] = []
                    switch component.kind {
                    case .paragraph: kind = 0
                    case let .header(level): kind = 1; value = level
                    case .orderedList: kind = 2
                    case .unorderedList: kind = 3
                    case let .listItem(ordinal): kind = 4; value = ordinal
                    case let .codeBlock(languageHint): kind = 5; hint = languageHint
                    case .blockQuote: kind = 6
                    case .thematicBreak: kind = 7
                    case let .table(values): kind = 8; columns = values.map { $0.alignment.rawValue }
                    case .tableHeaderRow: kind = 9
                    case let .tableRow(rowIndex): kind = 10; value = rowIndex
                    case let .tableCell(columnIndex): kind = 11; value = columnIndex
                    @unknown default: valid = false; stop.pointee = true; return
                    }
                    components.append(.init(identity: component.identity, kind: kind, value: value, hint: hint, columns: columns))
                }
            }
            func url(_ key: NSAttributedString.Key) -> String? {
                (attributes[key] as? URL)?.absoluteString ?? (attributes[key] as? String)
            }
            let inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
            let link = sanitized ? DocumentTextPolicy.safeLink(url(.link)) : url(.link)
            runs.append(.init(location: range.location, length: range.length, components: components, inline: inline, link: link, image: sanitized ? nil : url(NSAttributedString.Key("NSImageURL")), alternate: attributes[NSAttributedString.Key("NSAlternateDescription")] as? String))
        }
        guard valid else { return nil }
        let result = withoutRawHTML(text: string.string, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }

    static let blockHTMLIntent: UInt = 0x200

    @available(macOS 12.0, *)
    static func withoutRawHTML(text: String, runs: [DocumentMarkdownText.Run]) -> DocumentMarkdownText {
        guard runs.contains(where: { $0.inline & blockHTMLIntent != 0 }) else {
            return DocumentMarkdownText(text: text, runs: runs)
        }
        let source = text as NSString
        let kept = NSMutableString()
        var keptRuns: [DocumentMarkdownText.Run] = []
        let identities = Set(runs.flatMap { $0.components.map(\.identity) })
        var identity = identities.max() ?? 0
        var available = 10_000 - identities.count
        for run in runs {
            let range = NSRange(location: run.location, length: run.length)
            guard range.location >= 0, NSMaxRange(range) <= source.length else { continue }
            guard run.inline & blockHTMLIntent != 0 else {
                keptRuns.append(.init(location: kept.length, length: run.length, components: run.components, inline: run.inline, link: run.link, image: run.image, alternate: run.alternate))
                kept.append(source.substring(with: range))
                continue
            }
            guard run.components.count < 128 else { continue }
            for block in DocumentMarkdownHTML.blocks(source.substring(with: range)) {
                guard available > 0, identity < 100_000, keptRuns.count < 20_000 else { break }
                identity += 1
                available -= 1
                let leaf = DocumentMarkdownText.Component(identity: identity, kind: block.code ? 5 : 0)
                keptRuns.append(.init(location: kept.length, length: (block.text as NSString).length, components: [leaf] + run.components, inline: 0, link: nil, image: nil, alternate: nil))
                kept.append(block.text)
            }
        }
        return DocumentMarkdownText(text: kept as String, runs: keptRuns)
    }
}
