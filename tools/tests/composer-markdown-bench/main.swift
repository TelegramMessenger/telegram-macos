import Foundation

struct Draft {
    let name: String
    let text: NSString
    let expectedMatches: Int

    init(_ name: String, _ text: String, matches: Int) {
        self.name = name
        self.text = text as NSString
        self.expectedMatches = matches
    }
}

let drafts = [
    Draft("short", "See you at the station!", matches: 0),
    Draft("paragraph", String(repeating: "Meet me at the station after work. ", count: 8), matches: 0),
    Draft("unicode", String(repeating: "До встречи в метро 👋🏽 ", count: 8), matches: 0),
    Draft("punctuation", "Cost: ~12.50 | file_name*2", matches: 0),
    Draft("formatted", "See **platform two** at `16:30`, or ||later||.", matches: 3),
    Draft("fenced", "Code: ```swift\nlet station = \"🚉\"\n```.", matches: 1),
    Draft("mixed", String(repeating: "Text **bold**. __italic__. ~~del~~. ||hidden||. `code`. ", count: 32), matches: 160),
    Draft("unclosed", String(repeating: " **a", count: 1024), matches: 0),
]

@inline(never)
func scan(_ text: NSString) -> Int {
    let scanner = ComposerMarkdownScanner(text)
    var cursor = 0
    var matches = 0
    while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {
        cursor = NSMaxRange(match.range)
        matches += 1
    }
    return matches
}

for draft in drafts {
    let iterations = max(20, 40_000 / draft.text.length)
    precondition(scan(draft.text) == draft.expectedMatches, draft.name)
    guard let start = LoomBenchCounters.counters() else {
        fatalError("Thread instruction counters are unavailable")
    }
    var totalMatches = 0
    for _ in 0 ..< iterations {
        totalMatches += scan(draft.text)
    }
    let end = LoomBenchCounters.counters()!
    precondition(totalMatches == iterations * draft.expectedMatches)
    let instructions = Double(end.instructions - start.instructions) / Double(iterations)
    print(String(format: "%@ %.1f instructions/scan", draft.name, instructions))
}
