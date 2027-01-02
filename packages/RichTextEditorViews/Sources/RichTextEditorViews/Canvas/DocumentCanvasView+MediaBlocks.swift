import Colors; import Foundation; import LoomCore; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class HostedMediaBlock {
    let view: LoomHost
    var canvasFrame: CGRect = .zero
    var mediaID: String?
    var spoiler: Bool?
    var kind: MediaKind?
    var availableWidth: CGFloat?
    var mediaIDs: [String]?
    var spoilers: [Bool]?
    init(view: LoomHost) { self.view = view }

    func place(in frame: CGRect) {
        if view.frame != frame { view.frame = frame }
        canvasFrame = frame
    }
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
                mediaBlockViewResize?(h.view, contentWidth, CanvasMetrics.maxMediaHeight) == true {
                if abs(availableWidth - contentWidth) >= 0.5 {
                    h.availableWidth = contentWidth
                }
                hosted = h
            } else {
                detachHostedMedia(mediaBlockViews.removeValue(forKey: key))
                guard let preview = mediaBlockViewProvider(box.kind.rawValue, box.mediaID, box.spoiler, contentWidth) else { continue }
                let h = HostedMediaBlock(view: preview)
                h.mediaID = box.mediaID
                h.spoiler = box.spoiler
                h.kind = box.kind
                h.availableWidth = contentWidth
                mediaBlockViews[key] = h
                ensureMediaSelectionSurface().addNative(h.view)
                hosted = h
            }
            if box.updateHostHeight(hosted.view.frame.height) { heightChanged = true }
            var frame = box.mediaAreaFrame
            frame.size.width = hosted.view.frame.width
            hosted.place(in: frame)
        }
        discardStaleHostedMedia(\.mediaBlockViews, keeping: present)
        if heightChanged { needsLayout = true }
        cullMediaBlockViews()
    }

    func detachHostedMedia(_ hosted: HostedMediaBlock?) {
        guard let hosted else { return }
        mediaBlockViewWillRemove?(hosted.view)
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
        let visible = scrolledRect ?? bounds
        let expanded = visible.insetBy(dx: -mediaBlockCullMargin, dy: -mediaBlockCullMargin)
        for pool in [mediaBlockViews, mediaGroupTileViews] {
            for hosted in pool.values {
                let hidden = !expanded.intersects(hosted.canvasFrame)
                if hosted.view.isHidden != hidden { hosted.view.isHidden = hidden }
            }
        }
    }

}
