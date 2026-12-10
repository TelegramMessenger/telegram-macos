import argparse
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--scratch", type=Path, required=True)
args = parser.parse_args()
repo = Path(__file__).resolve().parents[2]
args.scratch.mkdir(parents=True, exist_ok=True)
bridge = (repo / "packages/InstantPageRendering/Sources/InstantPageRendering/CodeSyntax.swift").read_text()
apply = bridge[bridge.index("    public static func apply("):]
instant = (repo / "packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageHooks.swift").read_text()
instant = instant[instant.index("public func applyHighlightedCode("):]
protocol = (repo / "packages/CodeHighlightXPC/Sources/CodeHighlightXPC/CodeHighlightProtocol.swift").read_text()
kinds = protocol[protocol.index("public enum CodeHighlightTokenKind"):protocol.index("public enum CodeHighlightLimits")]
palette = bridge[bridge.index("public final class SyntaxterTheme"):bridge.index("public final class CodeSyntax")]
source = "import Cocoa\nimport CoreText\n" + kinds + palette + "\nfinal class CodeSyntax {\n" + apply + "\n" + instant + r'''
func lineRanges(_ text: NSAttributedString) -> [NSRange] {
    let typesetter = CTTypesetterCreateWithAttributedString(text)
    var offset = 0
    var result: [NSRange] = []
    while offset < text.length {
        let length = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, 97))
        result.append(NSRange(location: offset, length: length))
        offset += length
    }
    return result
}

let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
let replacements: [(NSAttributedString, NSMutableAttributedString, Int) -> Void] = [
    { CodeSyntax.apply($0, to: $1, offset: $2) },
    { applyHighlightedCode($0, to: $1, offset: $2) }
]
var checks = 0
for apply in replacements {
    let text = "let value = \"🙂\"\nprint(value)\nlet count = 1234\n"
    let plain = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
    let before = lineRanges(plain)
    let highlighted = NSMutableAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 27)])
    highlighted.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 3))
    apply(highlighted, plain, 0)
    precondition(plain.string == text)
    precondition(plain.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .red)
    precondition(plain.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == font)
    precondition(lineRanges(plain) == before)
    checks += 1

    let target = NSMutableAttributedString(string: "prefix let a=1 suffix")
    let mismatch = NSAttributedString(string: "var b=2", attributes: [.foregroundColor: NSColor.red])
    apply(mismatch, target, 7)
    precondition(target.attribute(.foregroundColor, at: 7, effectiveRange: nil) == nil)
    checks += 1

    let valid = NSAttributedString(string: "let a=1", attributes: [.foregroundColor: NSColor.red])
    for offset in [-1, Int.max, target.length] {
        apply(valid, target, offset)
        precondition(target.attribute(.foregroundColor, at: 7, effectiveRange: nil) == nil)
    }
    checks += 1
    apply(valid, target, 7)
    precondition(target.attribute(.foregroundColor, at: 7, effectiveRange: nil) as? NSColor == .red)
    precondition(target.string == "prefix let a=1 suffix")
    checks += 1
}
print("\(checks) app color/geometry checks passed")
let instantPalette = SyntaxterTheme(dark: false, textColor: .black, textFont: font, italicFont: font, mediumFont: font, themeKeys: ["function": .red, "regex": .blue, "string": .green, "keyword": .orange])
let chatPalette = SyntaxterTheme(dark: false, textColor: .black, textFont: font, italicFont: font, mediumFont: font, themeKeys: ["function-definition": .red, "string": .green, "keyword": .orange])
precondition(instantPalette.color(for: .functionDefinition) == .red)
precondition(instantPalette.color(for: .regex) == .blue)
precondition(chatPalette.color(for: .function) == .red)
precondition(chatPalette.color(for: .regex) == .green)
precondition(chatPalette.color(for: .variable) == .green)
precondition(chatPalette.color(for: .important) == .orange)
print("6 palette alias checks passed")
'''
presentation = (repo / "packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageCodeHighlight.swift").read_text()
view = (repo / "packages/ChatUI/Sources/ChatUI/InstantPageV2View.swift").read_text()
fields = view[view.index("    private var codeHighlights:"):view.index("    private var codeHighlightObserver:")]
refresh = view[view.index("    private func refreshCodeHighlights("):view.index("    public func update(layout: InstantPageV2Layout")]
value_equatable = (repo / "packages/IdentifiedEquatable/Sources/IdentifiedEquatable/ValueEquatable.swift").read_text()
presentation = presentation.replace("import IdentifiedEquatable\n", "")
source += "\n" + value_equatable + "\n" + presentation + "\nfinal class SyntheticHighlightRow: NSTableCellView {\n" + fields + refresh + r'''
    var invalidations = 0
    func invalidateCodeHighlightPresentation() { self.needsDisplay = true }
    override var needsDisplay: Bool {
        didSet { invalidations += 1 }
    }
    func configure(_ highlights: [InstantPageCodeHighlight]) {
        self.codeHighlights = highlights
    }
    func receive(_ keys: Set<InstantPageCodeHighlightKey>? = nil) {
        self.refreshCodeHighlights(keys: keys)
    }
}

func waitUntil(_ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 5)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
    }
    precondition(condition())
}

let base = NSAttributedString(string: "let emoji = \"🙂\"\n" + String(repeating: "\tlet answer = 42; print(answer)\n", count: 200), attributes: [.font: font, .foregroundColor: NSColor.black])
let ranges = lineRanges(base)
let plainTypesetter = CTTypesetterCreateWithAttributedString(base)
let originalLines = ranges.map { CTTypesetterCreateLineWithOffset(plainTypesetter, CFRange(location: $0.location, length: $0.length), 100.0) }
let key = InstantPageCodeHighlightKey(code: base.string, language: " Swift ")
let unrelated = InstantPageCodeHighlightKey(code: "other", language: "swift")
let lookupLock = NSLock()
var available = false
var lookups = 0
let presentationState = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false) {
    precondition(!Thread.isMainThread)
    lookupLock.lock()
    defer { lookupLock.unlock() }
    lookups += 1
    guard available else { return nil }
    let highlighted = NSMutableAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.red, .font: NSFont.boldSystemFont(ofSize: 24)])
    highlighted.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 4, length: 5))
    return highlighted
}
let row = SyntheticHighlightRow(frame: CGRect(x: 0, y: 0, width: 500, height: 300))
row.configure([presentationState])
row.receive([unrelated])
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(lookups == 0 && row.invalidations == 0)
row.receive()
waitUntil { lookupLock.lock(); defer { lookupLock.unlock() }; return lookups == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(row.invalidations == 0 && presentationState.lines == nil)
lookupLock.lock()
available = true
lookupLock.unlock()
for _ in 0 ..< 30 { row.receive([key]) }
waitUntil { row.invalidations == 1 }
precondition(lookups == 2)
let coloredLines = presentationState.lines!
precondition(coloredLines.count == originalLines.count)
for (plain, colored) in zip(originalLines, coloredLines) {
    let range = CTLineGetStringRange(plain)
    precondition(range.location == CTLineGetStringRange(colored).location)
    precondition(range.length == CTLineGetStringRange(colored).length)
    precondition(abs(CTLineGetTypographicBounds(plain, nil, nil, nil) - CTLineGetTypographicBounds(colored, nil, nil, nil)) < 0.001)
    for index in range.location ..< range.location + range.length {
        precondition(abs(CTLineGetOffsetForStringIndex(plain, index, nil) - CTLineGetOffsetForStringIndex(colored, index, nil)) < 0.001)
    }
}
row.receive([key])
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(row.invalidations == 1 && lookups == 2)
let beforeBind = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false) {
    precondition(!Thread.isMainThread)
    return NSAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.red])
}
let boundRow = SyntheticHighlightRow(frame: row.frame)
boundRow.configure([beforeBind])
boundRow.receive()
waitUntil { boundRow.invalidations == 1 }
precondition(beforeBind.lines != nil)

let started = DispatchSemaphore(value: 0)
let resume = DispatchSemaphore(value: 0)
var inFlightLookups = 0
let inFlight = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false) {
    inFlightLookups += 1
    if inFlightLookups == 1 {
        started.signal()
        precondition(resume.wait(timeout: .now() + 5) == .success)
        return nil
    }
    return NSAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.red])
}
let firstSubscriber = SyntheticHighlightRow(frame: row.frame)
let secondSubscriber = SyntheticHighlightRow(frame: row.frame)
firstSubscriber.configure([inFlight])
secondSubscriber.configure([inFlight])
firstSubscriber.receive()
precondition(started.wait(timeout: .now() + 5) == .success)
secondSubscriber.receive([key])
resume.signal()
waitUntil { firstSubscriber.invalidations == 1 && secondSubscriber.invalidations == 1 }
precondition(inFlightLookups == 2)
var admissionAttempts = 0
let admissionRetry = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: [0.005, 0.005, 0.005, 0.005]) {
    admissionAttempts += 1
    guard admissionAttempts >= 3 else { return nil }
    return NSAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.red])
}
let retryRow = SyntheticHighlightRow(frame: row.frame)
retryRow.configure([admissionRetry])
retryRow.receive()
waitUntil { retryRow.invalidations == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(admissionAttempts == 3 && retryRow.invalidations == 1)

let retryOwner = NSObject()
var exhaustedAttempts = 0
var exhaustedCallbacks = 0
let exhausted = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: [0.002, 0.002, 0.002, 0.002]) {
    exhaustedAttempts += 1
    return nil
}
exhausted.refresh(owner: retryOwner) { changed in
    precondition(!changed)
    exhaustedCallbacks += 1
}
waitUntil { exhaustedCallbacks == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(exhaustedAttempts == 5 && exhaustedCallbacks == 1)

var deduplicatedCallbacks = 0
let deduplicated = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: []) {
    return NSAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.red])
}
for _ in 0 ..< 100 {
    deduplicated.refresh(owner: retryOwner) { changed in
        precondition(changed)
        deduplicatedCallbacks += 1
    }
}
waitUntil { deduplicatedCallbacks == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
precondition(deduplicatedCallbacks == 1)

var deadOwner: NSObject? = NSObject()
weak var releasedOwner = deadOwner
var abandonedAttempts = 0
let abandoned = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: [0.02, 0.02]) {
    abandonedAttempts += 1
    return nil
}
abandoned.refresh(owner: deadOwner!) { _ in preconditionFailure("Released owner received a callback") }
waitUntil { abandonedAttempts == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
deadOwner = nil
precondition(releasedOwner == nil)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
precondition(abandonedAttempts == 1)

var releasedState: InstantPageCodeHighlight? = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: [0.02, 0.02]) { nil }
weak var weakState = releasedState
releasedState!.refresh(owner: retryOwner) { _ in preconditionFailure("Released state received a callback") }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
releasedState = nil
precondition(weakState == nil)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

var replacedAttempts = 0
let replaced = InstantPageCodeHighlight(key: key, string: base, ranges: ranges, complete: false, retryDelays: [0.02, 0.02]) {
    replacedAttempts += 1
    return nil
}
let reusedRow = SyntheticHighlightRow(frame: row.frame)
reusedRow.configure([replaced])
reusedRow.receive()
waitUntil { replacedAttempts == 1 }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
reusedRow.configure([])
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
precondition(replacedAttempts == 1 && reusedRow.invalidations == 0)
print("15 per-item/retry checks passed; \(ranges.count) line ranges, widths and glyph offsets unchanged")

final class SyntheticHighlightTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let rows: [SyntheticHighlightRow]
    init(rows: [SyntheticHighlightRow]) { self.rows = rows }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { rows[row] }
}
let table = NSTableView(frame: CGRect(x: 0, y: 0, width: 500, height: 1200))
table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("code")))
table.rowHeight = 20
let rows = (0 ..< 60).map { _ in SyntheticHighlightRow(frame: CGRect(x: 0, y: 0, width: 500, height: 20)) }
let tableSource = SyntheticHighlightTable(rows: rows)
table.dataSource = tableSource
table.delegate = tableSource
table.reloadData()
for index in rows.indices { _ = table.view(atColumn: 0, row: index, makeIfNecessary: true) }
var submissions: [Double] = []
var workerDurations: [Double] = []
for sample in 0 ..< 40 {
    var states: [InstantPageCodeHighlight] = []
    for index in 0 ..< rows.count {
        let rowKey = InstantPageCodeHighlightKey(code: base.string + "\(sample)-\(index)", language: "swift")
        let state = InstantPageCodeHighlight(key: rowKey, string: base, ranges: ranges, complete: false) {
            let start = ProcessInfo.processInfo.systemUptime
            precondition(!Thread.isMainThread)
            let result = NSAttributedString(string: base.string, attributes: [.foregroundColor: NSColor.blue])
            lookupLock.lock()
            workerDurations.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            lookupLock.unlock()
            return result
        }
        states.append(state)
        rows[index].configure([state])
    }
    let selected = sample % rows.count
    let previousInvalidations = rows.map { $0.invalidations }
    let previous = rows[selected].invalidations
    let start = ProcessInfo.processInfo.systemUptime
    for candidate in rows { candidate.receive([states[selected].key]) }
    submissions.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
    waitUntil { rows[selected].invalidations > previous }
    precondition(states.enumerated().filter { $0.element.lines != nil }.map { $0.offset } == [selected])
    precondition(rows.enumerated().allSatisfy { $0.element.invalidations - previousInvalidations[$0.offset] == ($0.offset == selected ? 1 : 0) })
}
let sorted = submissions.sorted()
print(String(format: "SYNTHETIC_TABLE rows=60 linesPerRow=%d updatedRows=1 batches=40 mainSubmit p50=%.3fms p95=%.3fms max=%.3fms", ranges.count, sorted[20], sorted[38], sorted[39]))
'''
admission_fields = bridge[bridge.index("    private static let attemptLock"):bridge.index("    public static func language")].replace("static ", "")
admission = bridge[bridge.index("        attemptLock.lock()"):bridge.index("        attemptLock.unlock()") + len("        attemptLock.unlock()")]
source += "\nfinal class LayoutAttemptGate {\n" + admission_fields + "\n    func admit(_ attempt: String, now: TimeInterval) -> Bool {\n" + admission + "\n        return admitted\n    }\n}\n" + r'''
let attemptGate = LayoutAttemptGate()
precondition(attemptGate.admit("first", now: 0))
precondition(!attemptGate.admit("first", now: 299))
for value in 1 ..< 4096 {
    precondition(attemptGate.admit(String(value), now: 299))
}
precondition(attemptGate.admit("overflow", now: 299))
precondition(attemptGate.admit("first", now: 300))
precondition(!attemptGate.admit("first", now: 300.5))
precondition(attemptGate.admit("first", now: 600))
print("5 layout retry budget checks passed")
'''
source_path = args.scratch / "CodeHighlightAppChecks.swift"
binary_path = args.scratch / "CodeHighlightAppChecks"
source_path.write_text(source)
subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", str(args.scratch / "module-cache"), str(source_path), "-o", str(binary_path)], check=True)
subprocess.run([str(binary_path)], check=True)
