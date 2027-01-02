import DocumentTextCore
import DocumentXPC
import Foundation
import MacPixels
import PlatformFormulaMac
import PlatformServices
import SwiftMath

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
        guard let result = DocumentMarkdownText.withoutRawHTML(text: string.string, runs: runs) else { return nil }
        return result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }

    @available(macOS 12.0, *)
    static func importPreparedMarkdown(data: Data) -> DocumentPreparedMarkdown? {
        guard let prepared = markdownPreparedSource(data: data), let markdown = importMarkdown(data: Data(prepared.text.utf8), sanitized: true) else { return nil }
        let formulas = prepared.formulasByPlaceholder.values.map { ($0.placeholder, $0.latex, $0.mode == .block) }
        return DocumentPreparedMarkdown.build(markdown: markdown, formulas: formulas) { latex, block, _ in
            .some(renderMarkdownFormula(latex, block: block))
        }
    }

    private static func renderMarkdownFormula(_ latex: String, block: Bool) -> DocumentFormulaRaster? {
        guard let formula = MTMathRenderer.render(latex: latex, fontSize: CGFloat(DocumentFormulaRaster.defaultFontSize), mode: block ? .display : .text, fonts: MacFormulaFonts.shared),
              DocumentFormulaRaster.fits(formula.size),
              let image = formula.drawing.bitmap(scale: DocumentFormulaRaster.renderScale, color: .black).flatMap({ DocumentImagePreview(image: PlatformImage($0), size: formula.size) }) else { return nil }
        return DocumentFormulaRaster(image: image, fontSize: DocumentFormulaRaster.defaultFontSize, ascent: Double(formula.ascent), descent: Double(formula.descent))
    }
}
