import EditorTextGeometry
import Foundation
import LoomUI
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
    var color: CGColor?

    init(effect: SpoilerEffect) {
        self.effect = effect
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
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
        var covers: [(key: SpoilerKey, canvasLineRects: [CGRect])] = []
        var interval = EditorSpoilerInterval(caret: head, collapsed: anchor == head, documentSize: documentSize)
        var hideChanged = false

        func process(layout: BlockLayout, globalStart: Int, ref: TextNodeRef, canvasOrigin: CGPoint) {
            guard layout.hasSpoilers || layout.hasSpoilerHidden else { return }
            let runs = layout.spoilerRuns()
            var local: [NSRange] = []
            local.reserveCapacity(runs.count)
            for (index, run) in runs.enumerated() {
                let range = run.range
                let start = globalStart + range.location
                let end = start + range.length
                guard interval.shouldHide(start: start, end: end) else { continue }
                local.append(range)
                let lines = EditorSpoilerCoverLayout.canvasLines(run.rects, origin: canvasOrigin)
                covers.append((SpoilerKey(ref: ref, runIndex: index), lines))
            }
            if layout.setSpoilerHidden(local) { hideChanged = true }
        }

        root.forEachVisibleTextLayout(process)
        spoilerSelection = interval.stableCaretRange.map(SpoilerSelection.caret) ?? .range
        hasHiddenSpoilers = !covers.isEmpty
        reconcileSpoilerDust(covers)
        if hideChanged { needsDisplay = true }
    }

    private func reconcileSpoilerDust(_ covers: [(key: SpoilerKey, canvasLineRects: [CGRect])]) {
        var present = Set<SpoilerKey>()
        present.reserveCapacity(covers.count)
        for run in covers {
            guard let layout = EditorSpoilerCoverLayout(canvasLineRects: run.canvasLineRects) else { continue }
            present.insert(run.key)
            let hosted: HostedSpoilerDust
            if let h = spoilerDustViews[run.key] { hosted = h }
            else {
                let effect = spoilerEffectProvider?(layout.canvasFrame.size) ?? DefaultSpoilerEffect(frame: CGRect(origin: .zero, size: layout.canvasFrame.size))
                let h = HostedSpoilerDust(effect: effect)
                spoilerDustViews[run.key] = h
                mountSpoilerSurface(effect.surface)
                hosted = h
            }
            resolveSpoilerCover(for: hosted.effect) { color in
                if hosted.lines != layout.localLines || hosted.color != color || hosted.canvasFrame.size != layout.canvasFrame.size {
                    hosted.effect.update(size: layout.canvasFrame.size, color: color, lineRects: layout.localLines, wordRects: layout.localLines)
                    hosted.lines = layout.localLines
                    hosted.color = color
                }
            }
            if hosted.canvasFrame != layout.canvasFrame {
                hosted.effect.surface.frame = layout.canvasFrame
                hosted.canvasFrame = layout.canvasFrame
            }
        }
        for (key, hosted) in spoilerDustViews where !present.contains(key) {
            hosted.effect.dissolve(explodingAt: nil) {}; spoilerDustViews[key] = nil
        }
    }
}
