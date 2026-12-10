import Foundation

let referencePattern = "(^|\\s|\\n|(?<!`))((?>`{5,})|````?)([\\s\\S]+?)(\\2)([\\s\\n\\.,:?!;]|$|(?!`))|(^|\\s)(`|\\*\\*|__|~~|\\|\\|)([^\\n]+?)\\7([\\s\\.,:?!;]|$)"
let reference = try! NSRegularExpression(pattern: referencePattern, options: [.caseInsensitive, .anchorsMatchLines])

func describe(_ ranges: [NSRange]) -> String {
    return ranges.map { $0.location == NSNotFound ? "-" : "\($0.location):\($0.length)" }.joined(separator: ",")
}

func referenceAll(_ text: String) -> [String] {
    return reference.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { match in
        describe((0 ..< 10).map { match.range(at: $0) })
    }
}

func referenceCut(_ text: String) -> [String] {
    var raw = text
    var offset = 0
    var result: [String] = []
    while let match = reference.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)) {
        result.append(describe((0 ..< 10).map { index -> NSRange in
            let range = match.range(at: index)
            return range.location == NSNotFound ? range : NSRange(location: range.location + offset, length: range.length)
        }))
        offset += NSMaxRange(match.range)
        raw = (raw as NSString).substring(from: NSMaxRange(match.range))
    }
    return result
}

func scannerAll(_ text: String) -> [String] {
    let scanner = ComposerMarkdownScanner(text as NSString)
    var cursor = 0
    var result: [String] = []
    while let match = scanner.firstMatch(anchorStart: 0, from: cursor) {
        result.append(describe((0 ..< 10).map { match.range(at: $0) }))
        cursor = NSMaxRange(match.range)
    }
    return result
}

func scannerCut(_ text: String) -> [String] {
    let scanner = ComposerMarkdownScanner(text as NSString)
    var cursor = 0
    var result: [String] = []
    while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {
        result.append(describe((0 ..< 10).map { match.range(at: $0) }))
        cursor = NSMaxRange(match.range)
    }
    return result
}

var failures = 0

let spaceRegex = try! NSRegularExpression(pattern: "\\s", options: [])
var spaceMismatches: [String] = []
for value in 0 ... 0xFFFF where !(0xD800 ... 0xDFFF).contains(value) {
    let unit = UInt16(value)
    let text = String(utf16CodeUnits: [unit], count: 1)
    let expected = spaceRegex.firstMatch(in: text, range: NSRange(location: 0, length: 1)) != nil
    if expected != ComposerMarkdownScanner.isSpace(unit) {
        spaceMismatches.append(String(format: "U+%04X", value))
    }
}
if !spaceMismatches.isEmpty {
    print("whitespace table mismatch: \(spaceMismatches.prefix(20))")
    failures += 1
}

let alphabet: [String] = ["`", "`", "`", "*", "*", "_", "_", "~", "~", "|", "|", " ", " ", "\n", "\r", "a", "b", ".", ",", "!", "\u{2028}", "\u{85}", "\u{0B}", "\u{A0}", "😀", "\u{0301}", "\t"]
var generator = SystemRandomNumberGenerator()
let cases = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 60_000
for iteration in 0 ..< cases {
    let count = Int.random(in: 0 ... (iteration % 10 == 0 ? 60 : 18), using: &generator)
    let text = (0 ..< count).map { _ in alphabet.randomElement(using: &generator)! }.joined()
    if referenceAll(text) != scannerAll(text) {
        print("matches(in:) mismatch for \(text.debugDescription): \(referenceAll(text)) vs \(scannerAll(text))")
        failures += 1
    }
    if referenceCut(text) != scannerCut(text) {
        print("cut-loop mismatch for \(text.debugDescription): \(referenceCut(text)) vs \(scannerCut(text))")
        failures += 1
    }
    if failures > 10 {
        break
    }
}

let fixed = ["**bold** text", "```swift\nlet a = 1\n```", "a `code` b, ~~strike~~. ||spoiler||!", "````\nfour````", "__it__\n**x**", "hey```abc```", "```abc```text", "(```abc```)", "```a```b ```c```", "`````\na ```` b\n`````", "```x````", "````y```"]
for text in fixed where referenceCut(text) != scannerCut(text) || referenceAll(text) != scannerAll(text) {
    print("fixed mismatch for \(text.debugDescription)")
    failures += 1
}

let limit = 16_384
let hostile = [
    String(repeating: " ```a", count: limit / 5),
    String(repeating: " **a", count: limit / 4),
    String(repeating: " `a", count: limit / 3),
    String(repeating: " ``` **a __b ~~c ||d `e", count: limit / 24),
    "**" + String(repeating: " ", count: limit),
    String(repeating: "`", count: limit),
    String(repeating: "`````a", count: limit / 6),
    String(repeating: "a```", count: limit / 4),
    String(repeating: "``````a`````b````c", count: limit / 18),
]
for text in hostile {
    let start = CFAbsoluteTimeGetCurrent()
    _ = scannerAll(text)
    _ = scannerCut(text)
    let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
    print(String(format: "hostile %d units: %.2f ms", (text as NSString).length, elapsed))
    if elapsed > 50 {
        print("hostile input exceeded 50 ms")
        failures += 1
    }
}

print(failures == 0 ? "composer scanner: \(cases) random cases equivalent" : "composer scanner: \(failures) failures")
exit(failures == 0 ? 0 : 1)
