#if os(macOS)
import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
protocol RichTextMediaBlockResizing: AnyObject {
    func resizeMediaBlock(toWidth width: CGFloat, maxHeight: CGFloat) -> Bool
}

@available(macOS 12, *)
final class HostedMediaBlock {
    let view: LoomHost
    var canvasFrame: CGRect
    var mediaID: String?
    var spoiler: Bool?
    var kind: MediaKind?
    var availableWidth: CGFloat?
    var mediaIDs: [String]?
    var spoilers: [Bool]?
    init(view: LoomHost, canvasFrame: CGRect = .zero) { self.view = view; self.canvasFrame = canvasFrame }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func syncMediaBlockViews() {
        guard !mediaBlockViews.isEmpty || boxes.contains(where: { $0 is MediaBlockBox }) else { return }
        var present = Set<String>()
        var heightChanged = false
        for case let box as MediaBlockBox in boxes {
            let key = box.id.rawValue
            present.insert(key)
            let bleed = box.mediaBleeds ? box.contentMargin : 0
            let contentWidth = box.frame.width + bleed * 2
            let hosted: HostedMediaBlock
            if let h = mediaBlockViews[key], h.mediaID == box.mediaID, h.spoiler == box.spoiler, h.kind == box.kind,
               let availableWidth = h.availableWidth,
               abs(availableWidth - contentWidth) < 0.5 ||
                (mediaBlockViewResize?(h, contentWidth, CanvasMetrics.maxMediaHeight)
                 ?? (h.view as? RichTextMediaBlockResizing)?.resizeMediaBlock(toWidth: contentWidth, maxHeight: CanvasMetrics.maxMediaHeight)
                 ?? false) {
                if abs(availableWidth - contentWidth) >= 0.5 {
                    h.availableWidth = contentWidth
                }
                hosted = h
            } else {
                detachHostedMedia(mediaBlockViews.removeValue(forKey: key))
                guard let h = mediaBlockViewProvider(box.kind.rawValue, box.mediaID, box.spoiler, contentWidth) else { continue }
                h.mediaID = box.mediaID
                h.spoiler = box.spoiler
                h.kind = box.kind
                h.availableWidth = contentWidth
                mediaBlockViews[key] = h
                ensureMediaSelectionSurface().addNative(h.view)
                hosted = h
            }
            let viewSize = hosted.view.frame.size
            if box.hostHeight.map({ abs($0 - viewSize.height) > 0.5 }) ?? true {
                box.hostHeight = viewSize.height
                heightChanged = true
            }
            let clampedSize = NSSize(width: viewSize.width, height: box.mediaAreaHeight)
            let frame = CGRect(origin: CGPoint(x: box.frame.minX - bleed, y: box.mediaOrigin.y), size: clampedSize)
            if hosted.view.frame != frame {
                hosted.view.frame = frame
            }
            hosted.canvasFrame = frame
        }
        discardStaleHostedMedia(\.mediaBlockViews, keeping: present)
        if heightChanged { needsLayout = true }
        cullMediaBlockViews()
    }

    func detachHostedMedia(_ hosted: HostedMediaBlock?) {
        guard let hosted else { return }
        mediaBlockViewWillRemove?(hosted)
        hosted.view.removeFromSuperview()
    }

    func discardStaleHostedMedia(_ pool: ReferenceWritableKeyPath<DocumentCanvasSession, [String: HostedMediaBlock]>, keeping keys: Set<String>) {
        for (key, hosted) in self[keyPath: pool] where !keys.contains(key) {
            detachHostedMedia(hosted)
            self[keyPath: pool][key] = nil
        }
    }

    func updateMediaSelectionHighlight() {
        guard let surface = mediaSelectionSurface else { return }
        surface.update(focusedColor: editorAppearance.selectionFocused, unfocusedColor: editorAppearance.selectionUnfocused) {
            for box in boxes where box is CaptionedMediaBlock { $0.positions[box.id.rawValue] = box.nodeStart }
            $0.from = selFrom
            $0.to = selTo
            $0.focused = window?.focusTarget === view
            $0.group = selectedCollageTile?.group.rawValue
            $0.tile = selectedCollageTile?.index
        }
    }

    func cullMediaBlockViews() {
        let visible = view.enclosingScrollView?.documentVisibleRect ?? bounds
        let expanded = visible.insetBy(dx: -mediaBlockCullMargin, dy: -mediaBlockCullMargin)
        for pool in [mediaBlockViews, mediaGroupTileViews] {
            for hosted in pool.values {
                let hidden = !expanded.intersects(hosted.canvasFrame)
                if hosted.view.isHidden != hidden { hosted.view.isHidden = hidden }
            }
        }
    }

}
#endif
