import Foundation

public func markdownPreparedSource(data: Data) -> MarkdownPreparedSource? {
    guard data.count <= markdownSafetyLimits.maxFileSize,
          let decoded = markdownDecodedSourceText(data) else { return nil }
    let source = decoded.utf8.contains(0x0d) ? decoded.replacingOccurrences(of: "\r\n", with: "\n") : decoded
    guard markdownPassesPreflight(text: source, limits: markdownSafetyLimits) else { return nil }
    return markdownPreparedSource(text: source, limits: markdownSafetyLimits)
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

private let markdownVoidHTMLTagKeys: Set<UInt64> = Set(markdownVoidHTMLTags.map { tag in
    tag.utf8.reduce(0) { $0 << 8 | UInt64($1) }
})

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

private func markdownPassesPreflight(text: String, limits: MarkdownSafetyLimits) -> Bool {
    let bytes = Array(text.utf8)
    let count = bytes.count
    var activeFence: UInt8 = 0
    var htmlTagCount = 0
    var htmlDepth = 0
    var lineStart = 0

    while true {
        var lineEnd = lineStart
        var hasAngle = false
        while lineEnd < count {
            let b = bytes[lineEnd]
            if b == 0x0a, lineEnd == lineStart || bytes[lineEnd - 1] != 0x0d { break }
            if b == 0x3c { hasAngle = true }
            lineEnd += 1
        }

        if lineEnd - lineStart > limits.maxLineLength, markdownUTF16Length(bytes, lineStart ..< lineEnd) > limits.maxLineLength {
            return false
        }

        if let fence = markdownLineFenceMarker(bytes, lineStart ..< lineEnd) {
            activeFence = activeFence == fence ? 0 : fence
        } else if activeFence == 0 {
            if lineStart < lineEnd {
                let first = bytes[lineStart]
                if first == 0x20 || first == 0x09 || first == 0x3e {
                    if markdownLineBlockquoteDepth(bytes, lineStart ..< lineEnd) > limits.maxBlockquoteDepth { return false }
                    if markdownLineIndentWidth(bytes, lineStart ..< lineEnd) > limits.maxListIndent { return false }
                }
            }
            if hasAngle {
                let line = String(decoding: bytes[lineStart ..< lineEnd], as: UTF8.self)
                if !markdownScanRawHTMLTags(in: line, limits: limits, tagCount: &htmlTagCount, depth: &htmlDepth) { return false }
            }
        }

        if lineEnd == count { break }
        lineStart = lineEnd + 1
    }

    return true
}

private func markdownUTF16Length(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
    var units = 0
    var i = range.lowerBound
    while i < range.upperBound {
        let b = bytes[i]
        if b < 0x80 { units += 1 } else if b >= 0xf0 { units += 2 } else if b >= 0xc0 { units += 1 }
        i += 1
    }
    return units
}

private func markdownLineFenceMarker(_ bytes: [UInt8], _ range: Range<Int>) -> UInt8? {
    var i = range.lowerBound
    let end = range.upperBound
    while i < end, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 }
    if i < end, bytes[i] >= 0x80 {
        return markdownFenceMarker(in: String(decoding: bytes[range], as: UTF8.self)).flatMap { $0 == "`" ? 0x60 : 0x7e }
    }
    guard i < end, bytes[i] == 0x60 || bytes[i] == 0x7e else { return nil }
    let marker = bytes[i]
    var j = i + 1
    while j < end, bytes[j] == marker { j += 1 }
    if j < end, bytes[j] >= 0x80 {
        return markdownFenceMarker(in: String(decoding: bytes[range], as: UTF8.self)).flatMap { $0 == "`" ? 0x60 : 0x7e }
    }
    return j - i >= 3 ? marker : nil
}

private func markdownLineBlockquoteDepth(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
    var depth = 0
    var i = range.lowerBound
    let end = range.upperBound
    while i < end {
        let b = bytes[i]
        if b == 0x20 || b == 0x09 {
            i += 1
        } else if b == 0x3e {
            depth += 1
            i += 1
            if i < end, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 }
        } else {
            return b >= 0x80 ? markdownBlockquoteDepth(in: String(decoding: bytes[range], as: UTF8.self)) : depth
        }
    }
    return depth
}

private func markdownLineIndentWidth(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
    var width = 0
    var i = range.lowerBound
    let end = range.upperBound
    while i < end {
        let b = bytes[i]
        if b == 0x20 {
            width += 1
            i += 1
        } else if b == 0x09 {
            width += 4
            i += 1
        } else {
            return b >= 0x80 ? markdownIndentWidth(in: String(decoding: bytes[range], as: UTF8.self)) : width
        }
    }
    return width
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
    let units = Array(line.utf16)

    for tag in DocumentMarkdownScanner.rawTags(units) {
        tagCount += 1
        guard tagCount <= limits.maxRawHTMLTagCount else {
            return false
        }

        let open = tag.range.location
        let len = tag.range.length
        if len >= 2, units[open] == 60, units[open + 1] == 47 {
            depth = max(0, depth - 1)
        } else if !(len >= 2 && units[open + len - 2] == 47 && units[open + len - 1] == 62) {
            var isVoid = false
            let nameLen = tag.name.length
            if nameLen <= 6 {
                var key: UInt64 = 0
                for offset in 0 ..< nameLen {
                    let u = units[tag.name.location + offset]
                    key = key << 8 | UInt64(u | 32)
                }
                isVoid = markdownVoidHTMLTagKeys.contains(key)
            }
            if !isVoid {
                depth += 1
                guard depth <= limits.maxRawHTMLNestingDepth else {
                    return false
                }
            }
        }
    }

    return true
}

private func markdownPreparedSource(text: String, limits: MarkdownSafetyLimits) -> MarkdownPreparedSource {
    guard DocumentMarkdownScanner.markdownContainsFormulaTrigger(text) else {
        return MarkdownPreparedSource(text: text, formulasByPlaceholder: [:])
    }

    let lines = markdownLinesPreservingEndings(text)
    var blockFormulas = DocumentMarkdownBlockFormulas(lines)

    var activeFence: Character?
    var formulasByPlaceholder: [String: MarkdownFormulaDescriptor] = [:]
    var acceptedFormulaCount = 0
    var totalFormulaCharacters = 0
    var nextPlaceholderIndex = 0
    var result = ""
    result.reserveCapacity(text.utf8.count)

    var lineIndex = 0
    while lineIndex < lines.count {
        let line = lines[lineIndex]

        if let fenceMarker = markdownFenceMarker(in: line) {
            activeFence = activeFence == fenceMarker ? nil : fenceMarker
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if activeFence != nil {
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if !DocumentMarkdownScanner.markdownContainsFormulaTrigger(line) {
            result.append(contentsOf: line)
            lineIndex += 1
            continue
        }

        if let replacement = markdownBlockFormulaReplacement(
            in: &blockFormulas,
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
    let utf8 = text.utf8
    var lineStart = utf8.startIndex
    var index = utf8.startIndex
    var previous: UInt8 = 0

    while index < utf8.endIndex {
        let byte = utf8[index]
        if byte == 0x0a, previous != 0x0d {
            let nextIndex = utf8.index(after: index)
            result.append(String(text[lineStart ..< nextIndex]))
            lineStart = nextIndex
            index = nextIndex
        } else {
            index = utf8.index(after: index)
        }
        previous = byte
    }

    if lineStart < utf8.endIndex {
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
    limits: MarkdownSafetyLimits,
    acceptedFormulaCount: inout Int,
    totalFormulaCharacters: inout Int,
    nextPlaceholderIndex: inout Int
) -> (replacement: String, nextLineIndex: Int, descriptor: MarkdownFormulaDescriptor)? {
    guard acceptedFormulaCount < limits.maxFormulas,
          let formula = formulas.match(at: startLineIndex, maximumLength: min(limits.maxBlockFormulaLength, limits.maxFormulaSourceCharacters - totalFormulaCharacters)),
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
