import Foundation

public func markdownPreparedSource(data: Data) -> MarkdownPreparedSource? {
    guard data.count <= markdownSafetyLimits.maxFileSize,
          let source = markdownDecodedSourceText(data)?.replacingOccurrences(of: "\r\n", with: "\n"),
          let fences = markdownFencedLines(in: source, limits: markdownSafetyLimits) else { return nil }
    return markdownPreparedSource(text: source, limits: markdownSafetyLimits, fencedLines: fences.fencedLines)
}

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
    let maxFileSize = 2_097_152
    let maxLineLength = 32_768
    let maxBlockquoteDepth = 64
    let maxListIndent = 96
    let maxRawHTMLTagCount = 8_000
    let maxRawHTMLNestingDepth = 64
    let maxFormulas = 200
    let maxFormulaSourceCharacters = 20_000
    let maxInlineFormulaLength = 256
    let maxBlockFormulaLength = 4_096
}

private let markdownSafetyLimits = MarkdownSafetyLimits()

public enum MarkdownFormulaMode {
    case inline
    case block
}

public struct MarkdownFormulaDescriptor {
    public let placeholder: String
    public let latex: String
    public let mode: MarkdownFormulaMode
}

public struct MarkdownPreparedSource {
    public let text: String
    public let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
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

private func markdownPassesPreflight(text: String, limits: MarkdownSafetyLimits, fencePrefixes: [Int: Int]) -> Bool {
    var htmlTagCount = 0
    var htmlDepth = 0

    for (index, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        var line = String(rawLine)

        if (line as NSString).length > limits.maxLineLength {
            return false
        }

        if let prefix = fencePrefixes[index] {
            line = String(decoding: line.utf8.prefix(prefix), as: UTF8.self)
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

private func markdownFencedLines(in source: String, limits: MarkdownSafetyLimits) -> (fencedLines: Set<Int>, fencePrefixes: [Int: Int])? {
    var previous: UInt8 = 0
    var run = 0
    var hasFence = false

    for byte in source.utf8 {
        if byte == 0x60 || byte == 0x7e {
            run = byte == previous ? run + 1 : 1
            if run == 3 {
                hasFence = true
                break
            }
        } else {
            run = 0
        }
        previous = byte
    }

    guard hasFence else {
        guard markdownPassesPreflight(text: source, limits: limits, fencePrefixes: [:]) else {
            return nil
        }
        return ([], [:])
    }

    var htmlTagCount = 0
    var htmlDepth = 0
    let bytes = Array(source.utf8)
    var budget = DocumentMarkdownBudget(bytes: bytes.count)

    guard let blocks = try? DocumentMarkdownBlocks(
        bytes,
        &budget,
        collectFencedLines: true,
        validateLine: { rawLine, prefix in
            var line = rawLine

            if let prefix {
                line = String(decoding: line.utf8.prefix(prefix), as: UTF8.self)
            }

            return (rawLine as NSString).length <= limits.maxLineLength
                && markdownBlockquoteDepth(in: line) <= limits.maxBlockquoteDepth
                && markdownIndentWidth(in: line) <= limits.maxListIndent
                && markdownScanRawHTMLTags(
                    in: line,
                    limits: limits,
                    tagCount: &htmlTagCount,
                    depth: &htmlDepth
                )
        }
    ), blocks.linesAreValid else {
        return nil
    }

    return (blocks.fencedLines, blocks.fencePrefixes)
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

    for tag in DocumentMarkdownScanner.rawTags(in: line) {
        tagCount += 1
        guard tagCount <= limits.maxRawHTMLTagCount else {
            return false
        }

        let tagText = nsLine.substring(with: tag.range)
        let tagName = nsLine.substring(with: tag.name).lowercased()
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

private func markdownPreparedSource(text: String, limits: MarkdownSafetyLimits, fencedLines: Set<Int>) -> MarkdownPreparedSource {
    let lines = markdownLinesPreservingEndings(text)
    var blockFormulas = DocumentMarkdownBlockFormulas(lines)

    var formulasByPlaceholder: [String: MarkdownFormulaDescriptor] = [:]
    var acceptedFormulaCount = 0
    var totalFormulaCharacters = 0
    var nextPlaceholderIndex = 0
    var result = ""

    var lineIndex = 0
    while lineIndex < lines.count {
        let line = lines[lineIndex]

        if fencedLines.contains(lineIndex) {
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if let replacement = markdownBlockFormulaReplacement(
            in: &blockFormulas,
            startLineIndex: lineIndex,
            fencedLines: fencedLines,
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
    let normalizedLatex = mode == .inline ? latex : latex.trimmingCharacters(in: .whitespacesAndNewlines)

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
    in formulas: inout DocumentMarkdownBlockFormulas<[String]>,
    startLineIndex: Int,
    fencedLines: Set<Int>,
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int
) -> (replacement: String, nextLineIndex: Int, descriptor: MarkdownFormulaDescriptor)? {
    guard acceptedFormulaCount < limits.maxFormulas,
          let formula = formulas.match(at: startLineIndex, maximumLength: min(limits.maxBlockFormulaLength, limits.maxFormulaSourceCharacters - totalFormulaCharacters)),
          !(startLineIndex ..< formula.nextLine).contains(where: { fencedLines.contains($0) }),
          let descriptor = markdownAcceptedFormulaDescriptor(
              latex: formula.latex,
              mode: .block,
              limits: limits,
              acceptedFormulaCount: &acceptedFormulaCount,
              totalFormulaCharacters: &totalFormulaCharacters,
              nextPlaceholderIndex: &nextPlaceholderIndex
          ) else {
        return nil
    }
    return (formula.indentation + descriptor.placeholder + formula.ending, formula.nextLine, descriptor)
}

private func markdownReplacingInlineFormulas(
    in line: String,
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int,
    formulasByPlaceholder: inout [String: MarkdownFormulaDescriptor]
) -> String {
    let (content, ending) = DocumentMarkdownScanner.content(of: line)
    guard !content.isEmpty else {
        return line
    }
    return DocumentMarkdownScanner.replacingFormulas(in: content, maximumLength: limits.maxInlineFormulaLength) { latex in
        let descriptor = markdownAcceptedFormulaDescriptor(
            latex: latex,
            mode: .inline,
            limits: limits,
            acceptedFormulaCount: &acceptedFormulaCount,
            totalFormulaCharacters: &totalFormulaCharacters,
            nextPlaceholderIndex: &nextPlaceholderIndex
        )
        if let descriptor {
            formulasByPlaceholder[descriptor.placeholder] = descriptor
        }
        return descriptor?.placeholder
    } + ending
}
