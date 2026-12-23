import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStoryCaption {
    struct Shape {
        let starts: [Int]
        let widths: [Double]
        let height: Double
    }

    typealias Measure = (_ runs: [ClientRun], _ width: CGFloat) -> Shape

    private static let inset: CGFloat = 10
    private static let lines = 2

    let runs: [ClientRun]

    init(_ text: String, _ entities: [MessageTextEntity]) {
        let paragraphs = ClientParagraph.read(text, entities, side: "")
        runs = paragraphs.enumerated().flatMap { index, paragraph in
            (index > 0 ? [ClientRun(text: "\n", color: "white")] : []) + paragraph.runs.map { run in
                var run = run
                run.color = "white"
                run.underline = run.underline || !run.link.isEmpty
                return run
            }
        }
    }

    static func measure(on screen: Screen) -> Measure {
        { runs, width in
            let block = ClientParagraph(runs: runs).measure(screen, width)
            return Shape(starts: (0 ..< block.lines).map(block.start), widths: block.widths, height: Double(block.size.height))
        }
    }

    func record(_ width: CGFloat, isRevealed: Bool, isAnimated: Bool, more: String, measure: Measure) -> LoomRecord {
        let limit = width - Self.inset * 2, whole = measure(runs, limit), overflows = whole.starts.count > Self.lines
        var shown = runs, shape = whole, note = Value.null
        if overflows, !isRevealed {
            let run = ClientRun(text: more, weight: "bold", color: "white"), size = measure([run], .infinity), reserve = (size.widths.first ?? 0).rounded(.up)
            (shown, shape) = cut(whole, limit, reserve: reserve, measure)
            note = ["text": [run.value(more)], "w": .double(reserve), "h": .double(size.height.rounded(.up))]
        }
        return [
            "on": .bool(!runs.isEmpty), "revealed": .bool(isRevealed), "animated": .bool(isAnimated), "overflows": .bool(overflows), "serial": .int(isRevealed ? 1 : 0), "appear": .bool(isAnimated),
            "textW": .double(Double(limit)), "textH": .double(shape.height.rounded(.up)), "text": ClientParagraph(runs: shown).spans(breakingAt: Set(shape.starts.dropFirst())), "more": note, "headers": [],
            "spoken": .string(runs.map(\.text).joined()),
        ]
    }

    private func cut(_ whole: Shape, _ limit: CGFloat, reserve: Double, _ measure: Measure) -> ([ClientRun], Shape) {
        var kept = Self.prefix(runs, whole.starts[Self.lines])
        while let last = kept.last {
            let text = last.text.trimmingCharacters(in: .whitespacesAndNewlines), start = last.text.prefix { $0.isWhitespace }
            guard !text.isEmpty || !last.image.isEmpty else {
                kept.removeLast()
                continue
            }
            kept[kept.count - 1].text = start + text + "…"
            let shape = measure(kept, limit)
            if shape.starts.count <= Self.lines, (shape.widths.last ?? 0) + reserve + 4 <= Double(limit) { return (kept, shape) }
            kept[kept.count - 1].text = start + String(text.dropLast())
        }
        return ([], Shape(starts: [], widths: [], height: 0))
    }

    static func prefix(_ runs: [ClientRun], _ bytes: Int) -> [ClientRun] {
        var left = bytes, kept: [ClientRun] = []
        for var run in runs where left > 0 {
            let size = (run.image.isEmpty ? run.text : ClientRun.object).utf8.count
            if size > left { run.text = String(decoding: run.text.utf8.prefix(left), as: UTF8.self) }
            kept.append(run)
            left -= size
        }
        return kept
    }
}
