import AppKit
import LoomCore
import RichTextEditorCore

@available(macOS 12, *)
protocol RichTextMediaBlockResizing: AnyObject {
    func resizeMediaBlock(toWidth width: CGFloat, maxHeight: CGFloat) -> Bool
}

@available(macOS 12, *)
final class HostedMediaBlock {
    let view: NSView
    var canvasFrame: CGRect
    var selectionKey: String?
    var mediaID: String?
    var spoiler: Bool?
    var kind: MediaKind?
    var availableWidth: CGFloat?
    var mediaIDs: [String]?
    var spoilers: [Bool]?
    init(view: NSView, canvasFrame: CGRect = .zero) { self.view = view; self.canvasFrame = canvasFrame }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func insertMediaBlock(kind: MediaKind, mediaID: String) {
        guard !boxes.isEmpty else { return }
        insertCaptionedMedia {
            let block = MediaBlock(id: BlockID.generate(), kind: kind, mediaID: mediaID)
            return MediaBlockBox(media: block, mapper: mapper, width: effectiveWidth)
        }
    }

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
                h.selectionKey = "single:" + key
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
            if let selectionKey = hosted.selectionKey {
                mediaSelectionSurface?.setSingle(.init(key: selectionKey, block: key, frame: frame), above: hosted.view)
            }
        }
        discardStaleHostedMedia(\.mediaBlockViews, keeping: present)
        if heightChanged { needsLayout = true }
        cullMediaBlockViews()
    }

    func detachHostedMedia(_ hosted: HostedMediaBlock?) {
        guard let hosted else { return }
        mediaBlockViewWillRemove?(hosted)
        if let key = hosted.selectionKey { mediaSelectionSurface?.removeSelection(key) }
        mediaSelectionSurface?.removeNative(hosted.view)
    }

    func discardStaleHostedMedia(_ pool: ReferenceWritableKeyPath<DocumentCanvasSession, [String: HostedMediaBlock]>, keeping keys: Set<String>) {
        for (key, hosted) in self[keyPath: pool] where !keys.contains(key) {
            detachHostedMedia(hosted)
            self[keyPath: pool][key] = nil
        }
    }

    func soleSelectedMedia<T: CanvasBlock>(of type: T.Type) -> T? {
        guard selFrom != selTo else { return nil }
        let lower = selFrom, upper = selTo
        var selected: T?
        for case let media as T in boxes where lower <= media.nodeStart && media.nodeStart < upper {
            guard selected == nil, lower == media.nodeStart, upper <= media.textStart else { return nil }
            selected = media
        }
        return selected
    }

    func updateMediaSelectionHighlight() {
        guard let surface = mediaSelectionSurface else { return }
        var positions: [String: Value] = [:]
        for box in boxes where box is CaptionedMediaBlock {
            positions[box.id.rawValue] = .int(box.nodeStart)
        }
        surface.update(positions: positions, selection: [.int(selFrom), .int(selTo)], focused: window?.firstResponder === view,
                       group: selectedCollageTile?.group.rawValue, tile: selectedCollageTile?.index,
                       focusedColor: editorAppearance.selectionFocused.cgColor, unfocusedColor: editorAppearance.selectionUnfocused.cgColor)
    }

    func selectMediaBlock(id: BlockID) {
        guard let media = boxes.first(where: { $0.id == id }) as? MediaBlockBox else { return }
        window?.makeFirstResponder(view)
        if soleSelectedMedia(of: MediaBlockBox.self)?.id == media.id {
            setCaret(global: media.nodeStart)
        } else {
            setCaret(global: media.nodeStart)
            setSelectionHead(global: media.textStart)
        }
    }

    func mediaBoxesFullyCovered() -> [CanvasBlock] {
        guard selFrom != selTo else { return [] }
        return boxes.filter { box in
            if box is CaptionedMediaBlock {
                return selFrom <= box.nodeStart && selTo >= box.textStart + box.textLength
            }
            if box is TableBlockBox {
                guard let last = box.leafRegions().last else { return false }
                return selFrom <= box.nodeStart && selTo >= last.globalStart + last.length
            }
            if box is ButtonRowBox {
                return selFrom <= box.nodeStart && selTo >= box.nodeStart + box.nodeSize - 2
            }
            return false
        }
    }

    func cullMediaBlockViews() {
        let visible = enclosingScrollView?.documentVisibleRect ?? bounds
        let expanded = visible.insetBy(dx: -mediaBlockCullMargin, dy: -mediaBlockCullMargin)
        for pool in [mediaBlockViews, mediaGroupTileViews] {
            for hosted in pool.values {
                let hidden = !expanded.intersects(hosted.canvasFrame)
                if hosted.view.isHidden != hidden { hosted.view.isHidden = hidden }
            }
        }
    }

    func mediaContext(atCanvasPoint p: CGPoint) -> EditorMediaContext? {
        for case let g as MediaGroupBlockBox in boxes where p.y >= g.frame.minY && p.y < g.textOrigin.y {
            return EditorMediaContext(blockID: g.id.rawValue, kind: g.kind.rawValue)
        }
        for case let m as MediaBlockBox in boxes where p.y >= m.frame.minY && p.y < m.textOrigin.y {
            return EditorMediaContext(blockID: m.id.rawValue, kind: m.kind.rawValue)
        }
        return nil
    }
}
