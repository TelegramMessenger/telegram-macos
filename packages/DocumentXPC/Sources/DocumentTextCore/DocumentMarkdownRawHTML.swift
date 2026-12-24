import DocumentRecords
import Foundation

@available(macOS 12.0, *)
extension DocumentMarkdownText {
    static let blockHTMLIntent: UInt = 0x200

    public static func withoutRawHTML(text: String, runs: [DocumentMarkdownText.Run]) -> DocumentMarkdownText {
        guard runs.contains(where: { $0.inline & blockHTMLIntent != 0 }) else {
            return DocumentMarkdownText(text: text, runs: runs)
        }
        let source = text as NSString
        let kept = NSMutableString(capacity: 0)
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
