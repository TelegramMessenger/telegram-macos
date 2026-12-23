import Foundation
import LoomCore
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
    private static let spoilerRectInset: CGFloat = 1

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
        let caret = head
        let collapsed = anchor == caret
        var lower = 0
        var upper = documentSize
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
                if collapsed {
                    if caret < start {
                        upper = min(upper, start - 1)
                    } else if caret > end {
                        lower = max(lower, end + 1)
                    } else {
                        lower = max(lower, start)
                        upper = min(upper, end)
                        continue
                    }
                }
                local.append(range)
                let lines = run.rects.map {
                    $0.offsetBy(dx: canvasOrigin.x, dy: canvasOrigin.y)
                        .insetBy(dx: Self.spoilerRectInset, dy: Self.spoilerRectInset)
                }
                covers.append((SpoilerKey(ref: ref, runIndex: index), lines))
            }
            if layout.setSpoilerHidden(local) { hideChanged = true }
        }

        root.forEachVisibleTextLayout(process)
        spoilerSelection = collapsed ? .caret(lower ... upper) : .range
        hasHiddenSpoilers = !covers.isEmpty
        reconcileSpoilerDust(covers)
        if hideChanged { needsDisplay = true }
    }

    private func reconcileSpoilerDust(_ covers: [(key: SpoilerKey, canvasLineRects: [CGRect])]) {
        var present = Set<SpoilerKey>()
        present.reserveCapacity(covers.count)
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
            hosted.effect.surface.effectiveAppearance.performAsCurrentDrawingAppearance {
                let color = editorAppearance.spoilerCoverColor.cgColor
                guard hosted.lines != localLine || hosted.color != color || hosted.canvasFrame.size != bounding.size else { return }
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
