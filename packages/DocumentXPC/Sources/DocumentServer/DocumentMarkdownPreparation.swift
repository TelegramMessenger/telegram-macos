import Foundation
import AppKit
import DocumentXPC
import SwiftMath

extension DocumentParser {
    @available(macOS 12.0, *)
    public static func importPreparedMarkdown(data: Data) -> DocumentPreparedMarkdown? {
        guard markdownPassesPreflight(data: data, limits: markdownSafetyLimits), let source = markdownDecodedSourceText(data) else { return nil }
        let prepared = markdownPreparedSource(text: source, limits: markdownSafetyLimits)
        guard let markdown = importMarkdown(data: Data(prepared.text.utf8), sanitized: true) else { return nil }
        let formulas = prepared.formulasByPlaceholder.values.map {
            DocumentPreparedMarkdown.Formula(placeholder: $0.placeholder, latex: $0.latex, block: $0.mode == .block, raster: renderMarkdownFormula($0.latex, block: $0.mode == .block))
        }
        let value = DocumentPreparedMarkdown(markdown: markdown, formulas: formulas)
        return value.isValid ? value : nil
    }

    private static func renderMarkdownFormula(_ latex: String, block: Bool) -> DocumentFormulaRaster? {
        guard let formula = MTMathRenderer.render(latex: latex, fontSize: 20, textColor: .black, mode: block ? .display : .text),
              formula.size.width <= 2048, formula.size.height <= 1024 else { return nil }
        let width = Int(ceil(formula.size.width * 2)), height = Int(ceil(formula.size.height * 2))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        formula.image.draw(in: CGRect(origin: .zero, size: formula.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage().flatMap({ DocumentImagePreview(image: $0, size: formula.size) }) else { return nil }
        return DocumentFormulaRaster(image: image, fontSize: 20, ascent: Double(formula.ascent), descent: Double(formula.descent))
    }
}

private let markdownRawHTMLTagRegex = try! NSRegularExpression(pattern: #"</?([A-Za-z][A-Za-z0-9:-]*)\b[^>]*?>"#)
private let markdownVoidHTMLTags: Set<String> = [
    "area",
    "base",
    "br",
    "col",
    "embed",
    "hr",
    "img",
    "input",
    "link",
    "meta",
    "param",
    "source",
    "track",
    "wbr"
]

private struct MarkdownSafetyLimits {
    public let maxFileSize = 2_097_152
    public let maxLineLength = 32_768
    public let maxBlockquoteDepth = 64
    public let maxListIndent = 96
    public let maxRawHTMLTagCount = 8_000
    public let maxRawHTMLNestingDepth = 64
    public let maxAttributedStringLength = 400_000
    public let maxAttributeRuns = 20_000
    public let maxPresentationIntentDepth = 128
    public let maxIntentNodes = 10_000
    public let maxEmittedBlocks = 5_000
    public let maxTableColumns = 32
    public let maxTableCells = 2_000
    public let maxMediaItems = 100
    public let maxInlineHTMLStyleDepth = 32
    public let maxDataImageBytes = 2_097_152
    public let maxDataImagePixelCount = 12_000_000
    public let maxFormulas = 200
    public let maxFormulaSourceCharacters = 20_000
    public let maxInlineFormulaLength = 256
    public let maxBlockFormulaLength = 4_096
}

private let markdownSafetyLimits = MarkdownSafetyLimits()

private enum MarkdownFormulaMode {
    case inline
    case block
}

private struct MarkdownFormulaDescriptor {
    public let placeholder: String
    public let latex: String
    public let mode: MarkdownFormulaMode
}

private struct MarkdownPreparedSource {
    public let text: String
    public let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
}

private func markdownPassesPreflight(data: Data, limits: MarkdownSafetyLimits) -> Bool {
    guard data.count <= limits.maxFileSize else {
        return false
    }
    guard let text = markdownDecodedSourceText(data) else {
        return false
    }
    return markdownPassesPreflight(text: text, limits: limits)
}

private func markdownDecodedSourceText(_ data: Data) -> String? {
    if let text = String(data: data, encoding: .utf8) {
        return text
    }
    if data.starts(with: [0xff, 0xfe]) {
        return String(data: data, encoding: .utf16LittleEndian)
    }
    if data.starts(with: [0xfe, 0xff]) {
        return String(data: data, encoding: .utf16BigEndian)
    }
    return nil
}

private func markdownPassesPreflight(text: String, limits: MarkdownSafetyLimits) -> Bool {
    var activeFence: Character?
    var htmlTagCount = 0
    var htmlDepth = 0

    for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
        var line = String(rawLine)
        if line.hasSuffix("\r") {
            line.removeLast()
        }

        if (line as NSString).length > limits.maxLineLength {
            return false
        }

        if let fenceMarker = markdownFenceMarker(in: line) {
            if activeFence == fenceMarker {
                activeFence = nil
            } else {
                activeFence = fenceMarker
            }
            continue
        }

        if activeFence != nil {
            continue
        }

        if markdownBlockquoteDepth(in: line) > limits.maxBlockquoteDepth {
            return false
        }
        if markdownIndentWidth(in: line) > limits.maxListIndent {
            return false
        }
        if !markdownScanRawHTMLTags(in: line, limits: limits, tagCount: &htmlTagCount, depth: &htmlDepth) {
            return false
        }
    }

    return true
}

private func markdownFenceMarker(in line: String) -> Character? {
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    guard let marker = trimmed.first, marker == "`" || marker == "~" else {
        return nil
    }
    var count = 0
    var index = trimmed.startIndex
    while index < trimmed.endIndex, trimmed[index] == marker {
        count += 1
        index = trimmed.index(after: index)
    }
    return count >= 3 ? marker : nil
}

private func markdownBlockquoteDepth(in line: String) -> Int {
    var depth = 0
    var index = line.startIndex

    while index < line.endIndex {
        switch line[index] {
        case " ", "\t":
            index = line.index(after: index)
        case ">":
            depth += 1
            index = line.index(after: index)
            if index < line.endIndex, (line[index] == " " || line[index] == "\t") {
                index = line.index(after: index)
            }
        default:
            return depth
        }
    }

    return depth
}

private func markdownIndentWidth(in line: String) -> Int {
    var width = 0
    for character in line {
        switch character {
        case " ":
            width += 1
        case "\t":
            width += 4
        default:
            return width
        }
    }
    return width
}

private func markdownScanRawHTMLTags(in line: String, limits: MarkdownSafetyLimits, tagCount: inout Int, depth: inout Int) -> Bool {
    let nsLine = line as NSString
    let matches = markdownRawHTMLTagRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))

    for match in matches {
        tagCount += 1
        guard tagCount <= limits.maxRawHTMLTagCount else {
            return false
        }

        let tagText = nsLine.substring(with: match.range)
        let tagName = nsLine.substring(with: match.range(at: 1)).lowercased()
        let lowercasedTag = tagText.lowercased()

        if lowercasedTag.hasPrefix("</") {
            depth = max(0, depth - 1)
        } else if !lowercasedTag.hasSuffix("/>") && !markdownVoidHTMLTags.contains(tagName) {
            depth += 1
            guard depth <= limits.maxRawHTMLNestingDepth else {
                return false
            }
        }
    }

    return true
}

private func markdownPreparedSource(text: String, limits: MarkdownSafetyLimits) -> MarkdownPreparedSource {
    let lines = markdownLinesPreservingEndings(text)

    var activeFence: Character?
    var formulasByPlaceholder: [String: MarkdownFormulaDescriptor] = [:]
    var acceptedFormulaCount = 0
    var totalFormulaCharacters = 0
    var nextPlaceholderIndex = 0
    var result = ""

    var lineIndex = 0
    while lineIndex < lines.count {
        let line = lines[lineIndex]
        let (content, _) = markdownLineContentAndEnding(line)

        if let fenceMarker = markdownFenceMarker(in: content) {
            if activeFence == fenceMarker {
                activeFence = nil
            } else {
                activeFence = fenceMarker
            }
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if activeFence != nil {
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if let replacement = markdownBlockFormulaReplacement(
            in: lines,
            startLineIndex: lineIndex,
            limits: limits,
            acceptedFormulaCount: &acceptedFormulaCount,
            totalFormulaCharacters: &totalFormulaCharacters,
            nextPlaceholderIndex: &nextPlaceholderIndex
        ) {
            result.append(contentsOf: replacement.replacement)
            formulasByPlaceholder[replacement.descriptor.placeholder] = replacement.descriptor
            lineIndex = replacement.nextLineIndex
            continue
        }

        let processedLine = markdownReplacingInlineFormulas(
            in: line,
            limits: limits,
            acceptedFormulaCount: &acceptedFormulaCount,
            totalFormulaCharacters: &totalFormulaCharacters,
            nextPlaceholderIndex: &nextPlaceholderIndex,
            formulasByPlaceholder: &formulasByPlaceholder
        )
        result.append(contentsOf: processedLine)
        lineIndex += 1
    }

    return MarkdownPreparedSource(text: result, formulasByPlaceholder: formulasByPlaceholder)
}

private func markdownLinesPreservingEndings(_ text: String) -> [String] {
    guard !text.isEmpty else {
        return []
    }

    var result: [String] = []
    var lineStart = text.startIndex
    var index = text.startIndex

    while index < text.endIndex {
        if text[index] == "\n" {
            let nextIndex = text.index(after: index)
            result.append(String(text[lineStart ..< nextIndex]))
            lineStart = nextIndex
        }
        index = text.index(after: index)
    }

    if lineStart < text.endIndex {
        result.append(String(text[lineStart...]))
    }

    return result
}

private func markdownLineContentAndEnding(_ line: String) -> (content: String, ending: String) {
    if line.hasSuffix("\r\n") {
        return (String(line.dropLast(2)), "\r\n")
    } else if line.hasSuffix("\n") {
        return (String(line.dropLast()), "\n")
    } else {
        return (line, "")
    }
}

private func markdownFormulaPlaceholder(_ index: Int) -> String {
    return "TGMDMATH\(index)TGMD"
}

private func markdownAcceptedFormulaDescriptor(
    latex: String,
    mode: MarkdownFormulaMode,
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int
) -> MarkdownFormulaDescriptor? {
    let normalizedLatex: String
    switch mode {
    case .inline:
        normalizedLatex = latex
    case .block:
        normalizedLatex = latex.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    guard !normalizedLatex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return nil
    }

    let latexLength = (normalizedLatex as NSString).length
    let maxLength = mode == .inline ? limits.maxInlineFormulaLength : limits.maxBlockFormulaLength
    guard latexLength <= maxLength else {
        return nil
    }
    guard acceptedFormulaCount < limits.maxFormulas else {
        return nil
    }
    guard totalFormulaCharacters + latexLength <= limits.maxFormulaSourceCharacters else {
        return nil
    }

    let placeholder = markdownFormulaPlaceholder(nextPlaceholderIndex)
    nextPlaceholderIndex += 1
    acceptedFormulaCount += 1
    totalFormulaCharacters += latexLength
    return MarkdownFormulaDescriptor(placeholder: placeholder, latex: normalizedLatex, mode: mode)
}

private func markdownBlockFormulaReplacement(
    in lines: [String],
    startLineIndex: Int,
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int
) -> (replacement: String, nextLineIndex: Int, descriptor: MarkdownFormulaDescriptor)? {
    guard startLineIndex >= 0, startLineIndex < lines.count else {
        return nil
    }

    let (content, _) = markdownLineContentAndEnding(lines[startLineIndex])
    let indentation = String(content.prefix { $0 == " " || $0 == "\t" })
    let trimmedStart = content.drop(while: { $0 == " " || $0 == "\t" })

    let opener: String
    let closer: String
    if trimmedStart.hasPrefix("$$") {
        opener = "$$"
        closer = "$$"
    } else if trimmedStart.hasPrefix("\\[") {
        opener = "\\["
        closer = "\\]"
    } else {
        return nil
    }

    let openerContent = String(trimmedStart.dropFirst(opener.count))
    var latex = ""

    if let closeRange = markdownFirstUnescapedRange(of: closer, in: openerContent, from: openerContent.startIndex) {
        let trailing = String(openerContent[closeRange.upperBound...])
        guard trailing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        latex = String(openerContent[..<closeRange.lowerBound])
        guard let descriptor = markdownAcceptedFormulaDescriptor(
            latex: latex,
            mode: .block,
            limits: limits,
            acceptedFormulaCount: &acceptedFormulaCount,
            totalFormulaCharacters: &totalFormulaCharacters,
            nextPlaceholderIndex: &nextPlaceholderIndex
        ) else {
            return nil
        }
        let (_, ending) = markdownLineContentAndEnding(lines[startLineIndex])
        return (indentation + descriptor.placeholder + ending, startLineIndex + 1, descriptor)
    }

    let (_, openerEnding) = markdownLineContentAndEnding(lines[startLineIndex])
    latex.append(contentsOf: openerContent)
    latex.append(contentsOf: openerEnding)

    var currentIndex = startLineIndex + 1
    while currentIndex < lines.count {
        let (nextContent, nextEnding) = markdownLineContentAndEnding(lines[currentIndex])
        if let closeRange = markdownFirstUnescapedRange(of: closer, in: nextContent, from: nextContent.startIndex) {
            let trailing = String(nextContent[closeRange.upperBound...])
            guard trailing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            latex.append(contentsOf: String(nextContent[..<closeRange.lowerBound]))
            guard let descriptor = markdownAcceptedFormulaDescriptor(
                latex: latex,
                mode: .block,
                limits: limits,
                acceptedFormulaCount: &acceptedFormulaCount,
                totalFormulaCharacters: &totalFormulaCharacters,
                nextPlaceholderIndex: &nextPlaceholderIndex
            ) else {
                return nil
            }
            return (indentation + descriptor.placeholder + nextEnding, currentIndex + 1, descriptor)
        } else {
            latex.append(contentsOf: nextContent)
            latex.append(contentsOf: nextEnding)
        }
        currentIndex += 1
    }

    return nil
}

private func markdownReplacingInlineFormulas(
    in line: String,
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int,
    formulasByPlaceholder: inout [String: MarkdownFormulaDescriptor]
) -> String {
    let (content, ending) = markdownLineContentAndEnding(line)
    guard !content.isEmpty else {
        return line
    }

    var result = ""
    var index = content.startIndex
    var activeCodeDelimiterLength: Int?

    while index < content.endIndex {
        if content[index] == "`" {
            let delimiterEnd = markdownIndex(afterRepeating: "`", in: content, from: index)
            let delimiterLength = content.distance(from: index, to: delimiterEnd)
            result.append(contentsOf: content[index ..< delimiterEnd])
            if activeCodeDelimiterLength == delimiterLength {
                activeCodeDelimiterLength = nil
            } else {
                activeCodeDelimiterLength = delimiterLength
            }
            index = delimiterEnd
            continue
        }

        if activeCodeDelimiterLength != nil {
            result.append(content[index])
            index = content.index(after: index)
            continue
        }

        if content[index] == "\\", !markdownIsEscaped(content, at: index), let nextIndex = markdownIndex(content, offsetBy: 1, from: index), nextIndex < content.endIndex, content[nextIndex] == "(" {
            let bodyStart = content.index(after: nextIndex)
            if let closeRange = markdownFirstUnescapedRange(of: "\\)", in: content, from: bodyStart) {
                let latex = String(content[bodyStart ..< closeRange.lowerBound])
                if let descriptor = markdownAcceptedFormulaDescriptor(
                    latex: latex,
                    mode: .inline,
                    limits: limits,
                    acceptedFormulaCount: &acceptedFormulaCount,
                    totalFormulaCharacters: &totalFormulaCharacters,
                    nextPlaceholderIndex: &nextPlaceholderIndex
                ) {
                    result.append(contentsOf: descriptor.placeholder)
                    formulasByPlaceholder[descriptor.placeholder] = descriptor
                    index = closeRange.upperBound
                    continue
                }
            }
        }

        if content[index] == "$", !markdownIsEscaped(content, at: index) {
            guard let bodyStart = markdownIndex(content, offsetBy: 1, from: index), bodyStart < content.endIndex else {
                result.append(content[index])
                index = content.index(after: index)
                continue
            }
            if content[bodyStart] == "$" || content[bodyStart].isWhitespace {
                result.append(content[index])
                index = content.index(after: index)
                continue
            }

            var searchIndex = bodyStart
            var matchedRange: Range<String.Index>?
            while let closeRange = markdownFirstUnescapedRange(of: "$", in: content, from: searchIndex) {
                let closerIndex = closeRange.lowerBound
                let previousIndex = content.index(before: closerIndex)
                if !content[previousIndex].isWhitespace {
                    matchedRange = closeRange
                    break
                }
                searchIndex = closeRange.upperBound
            }

            if let matchedRange {
                let latex = String(content[bodyStart ..< matchedRange.lowerBound])
                if let descriptor = markdownAcceptedFormulaDescriptor(
                    latex: latex,
                    mode: .inline,
                    limits: limits,
                    acceptedFormulaCount: &acceptedFormulaCount,
                    totalFormulaCharacters: &totalFormulaCharacters,
                    nextPlaceholderIndex: &nextPlaceholderIndex
                ) {
                    result.append(contentsOf: descriptor.placeholder)
                    formulasByPlaceholder[descriptor.placeholder] = descriptor
                    index = matchedRange.upperBound
                    continue
                }
            }
        }

        result.append(content[index])
        index = content.index(after: index)
    }

    result.append(contentsOf: ending)
    return result
}

private func markdownFirstUnescapedRange(of pattern: String, in text: String, from startIndex: String.Index) -> Range<String.Index>? {
    guard !pattern.isEmpty, startIndex <= text.endIndex else {
        return nil
    }

    var searchIndex = startIndex
    while searchIndex < text.endIndex {
        guard let range = text.range(of: pattern, range: searchIndex ..< text.endIndex) else {
            return nil
        }
        if !markdownIsEscaped(text, at: range.lowerBound) {
            return range
        }
        searchIndex = range.upperBound
    }
    return nil
}

private func markdownIsEscaped(_ text: String, at index: String.Index) -> Bool {
    guard index > text.startIndex else {
        return false
    }

    var slashCount = 0
    var currentIndex = text.index(before: index)
    while true {
        if text[currentIndex] == "\\" {
            slashCount += 1
        } else {
            break
        }
        guard currentIndex > text.startIndex else {
            break
        }
        currentIndex = text.index(before: currentIndex)
    }

    return slashCount % 2 == 1
}

private func markdownIndex(_ text: String, offsetBy distance: Int, from index: String.Index) -> String.Index? {
    guard distance >= 0 else {
        return nil
    }
    return text.index(index, offsetBy: distance, limitedBy: text.endIndex)
}

private func markdownIndex(afterRepeating character: Character, in text: String, from startIndex: String.Index) -> String.Index {
    var index = startIndex
    while index < text.endIndex, text[index] == character {
        index = text.index(after: index)
    }
    return index
}

