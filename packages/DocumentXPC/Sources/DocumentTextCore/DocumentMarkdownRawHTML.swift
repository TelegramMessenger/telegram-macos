import DocumentRecords
import Foundation

@available(macOS 12.0, *)
extension DocumentMarkdownText {
    static let blockHTMLIntent: UInt = 0x200

    public static func withoutRawHTML(text: String, runs: [DocumentMarkdownText.Run]) -> DocumentMarkdownText {
        guard runs.contains(where: { $0.inline & blockHTMLIntent != 0 }) else {
            return DocumentMarkdownText(text: text, runs: runs)
        }
        let source = text.utf16
        var kept = ""
        var keptRuns: [DocumentMarkdownText.Run] = []
        let identities = Set(runs.flatMap { $0.components.map(\.identity) })
        var identity = identities.max() ?? 0
        var available = 10_000 - identities.count
        for run in runs {
            guard run.location >= 0, run.location + run.length <= source.count else { continue }
            let start = source.index(source.startIndex, offsetBy: run.location), piece = text[start ..< source.index(start, offsetBy: run.length)]
            guard run.inline & blockHTMLIntent != 0 else {
                keptRuns.append(.init(location: keptRuns.last.map { $0.location + $0.length } ?? 0, length: run.length, components: run.components, inline: run.inline, link: run.link, image: run.image, alternate: run.alternate))
                kept.append(contentsOf: piece)
                continue
            }
            guard run.components.count < 128 else { continue }
            for block in DocumentMarkdownHTML.blocks(String(piece)) {
                guard available > 0, identity < 100_000, keptRuns.count < 20_000 else { break }
                identity += 1
                available -= 1
                let leaf = DocumentMarkdownText.Component(identity: identity, kind: block.code ? 5 : 0)
                keptRuns.append(.init(location: keptRuns.last.map { $0.location + $0.length } ?? 0, length: block.text.utf16.count, components: [leaf] + run.components, inline: 0, link: nil, image: nil, alternate: nil))
                kept.append(block.text)
            }
        }
        return DocumentMarkdownText(text: kept, runs: keptRuns)
    }
}
