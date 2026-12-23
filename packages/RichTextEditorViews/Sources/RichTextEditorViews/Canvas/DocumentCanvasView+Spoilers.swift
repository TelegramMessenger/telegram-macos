import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
struct SpoilerKey: Hashable {
    enum Region: Hashable {
        case body(BlockID)
        case author(BlockID)
        case language(BlockID)
    }

    let region: Region
    let runIndex: Int

    init(ref: TextNodeRef, runIndex: Int) {
        switch ref {
        case let .paragraph(id), let .caption(id), let .code(id), let .pullQuote(id), let .detailsTitle(id):
            region = .body(id)
        case let .codeLanguage(id):
            region = .language(id)
        case let .quoteAuthor(id):
            region = .author(id)
        }
        self.runIndex = runIndex
    }
}

@available(macOS 12, *)
final class HostedSpoilerDust {
    let effect: SpoilerEffect
    var canvasFrame: CGRect = .null
    var lines: [CGRect] = []
    var color: LoomColor?

    init(effect: SpoilerEffect) {
        self.effect = effect
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    private struct SpoilerRange: LoomEncodableRecord {
        let start: Int
        let end: Int
    }

    private struct SpoilerCoverage: LoomArgument {
        let hidden: [Bool]
        let selection: SpoilerSelection
        let inset: CGFloat

        init?(loomArgument value: Value) {
            guard case let .record(fields) = value, let hidden = fields["hidden"].flatMap([Bool].init(loomArgument:)),
                  let lower = fields["lower"]?.asInt, let upper = fields["upper"]?.asInt, lower <= upper else { return nil }
            self.hidden = hidden
            selection = fields["caret"]?.isTruthy == true ? .caret(lower...upper) : .range
            inset = CGFloat(fields["inset"]?.asDouble ?? 0)
        }
    }

    func recomputeDocumentHasSpoilers() {
        spoilerSelection = nil
        documentHasSpoilers = root.containsTextLayout(where: { $0.hasSpoilers })
    }

    enum SpoilerSelection {
        case caret(ClosedRange<Int>)
        case range
    }

    func syncSpoilerSelection() {
        switch spoilerSelection {
        case let .caret(interval) where anchor == head && interval.contains(head):
            return
        case .range where anchor != head:
            return
        default:
            syncSpoilers()
        }
    }

    func syncSpoilers() {
        guard documentHasSpoilers || hasHiddenSpoilers else { return }
        var concealed: [(layout: BlockLayout, ref: TextNodeRef, origin: CGPoint, runs: [(range: NSRange, rects: [CGRect])])] = []
        var ranges: [SpoilerRange] = []
        root.forEachVisibleTextLayout { layout, start, ref, origin in
            guard layout.hasSpoilers || layout.hasSpoilerHidden else { return }
            let runs = layout.spoilerRuns().map { ($0.range, $0.rects) }
            concealed.append((layout, ref, origin, runs))
            ranges += runs.map { SpoilerRange(start: start + $0.0.location, end: start + NSMaxRange($0.0)) }
        }
        let coverage: SpoilerCoverage? = RichEditorLoom.evaluate("rich.editor.spoiler-coverage", "cover",
                                                                 [ranges, anchor, head, documentSize], output: "coverage")
        let inset = coverage?.inset ?? 0
        var covers: [(key: SpoilerKey, canvasLineRects: [CGRect])] = []
        var hideChanged = false
        var hidden = (coverage?.hidden ?? ranges.map { _ in true })[...]
        for (layout, ref, origin, runs) in concealed {
            let flags = hidden.prefix(runs.count)
            hidden = hidden.dropFirst(runs.count)
            var local: [NSRange] = []
            for ((index, run), isHidden) in zip(runs.enumerated(), flags) where isHidden {
                local.append(run.range)
                covers.append((SpoilerKey(ref: ref, runIndex: index), run.rects.map {
                    $0.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: inset, dy: inset)
                }))
            }
            if layout.setSpoilerHidden(local) { hideChanged = true }
        }
        spoilerSelection = coverage?.selection
        hasHiddenSpoilers = !covers.isEmpty
        reconcileSpoilerDust(covers)
        if hideChanged { needsDisplay = true }
    }

    private func reconcileSpoilerDust(_ covers: [(key: SpoilerKey, canvasLineRects: [CGRect])]) {
        var present = Set<SpoilerKey>()
        present.reserveCapacity(covers.count)
        var color = editorAppearance.spoilerCoverColor.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { color = editorAppearance.spoilerCoverColor.cgColor }
        for run in covers {
            guard let first = run.canvasLineRects.first else { continue }
            let bounding = run.canvasLineRects.dropFirst().reduce(first) { $0.union($1) }
            present.insert(run.key)
            let hosted: HostedSpoilerDust
            if let h = spoilerDustViews[run.key] { hosted = h }
            else {
                let effect = spoilerEffectProvider?(bounding.size) ?? DefaultSpoilerEffect(frame: CGRect(origin: .zero, size: bounding.size))
                let h = HostedSpoilerDust(effect: effect)
                spoilerDustViews[run.key] = h; spoilerOverlay.addSubview(effect.surface); hosted = h
            }
            let localLine = run.canvasLineRects.map { $0.offsetBy(dx: -bounding.minX, dy: -bounding.minY) }
            if hosted.lines != localLine || hosted.color != color || hosted.canvasFrame.size != bounding.size {
                hosted.effect.update(size: bounding.size, color: color, lineRects: localLine, wordRects: localLine)
                hosted.lines = localLine
                hosted.color = color
            }
            if hosted.canvasFrame != bounding {
                hosted.effect.surface.frame = bounding
                hosted.canvasFrame = bounding
            }
        }
        for (key, hosted) in spoilerDustViews where !present.contains(key) {
            hosted.effect.dissolve(explodingAt: nil) {}; spoilerDustViews[key] = nil
        }
    }
}
