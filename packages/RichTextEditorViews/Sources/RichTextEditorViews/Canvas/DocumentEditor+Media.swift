import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func insertMediaBlock(kind: MediaKind, mediaID: String) {
        guard !boxes.isEmpty else { return }
        insertCaptionedMedia {
            let block = MediaBlock(id: BlockID.generate(), kind: kind, mediaID: mediaID)
            return MediaBlockBox(media: block, mapper: mapper, width: effectiveWidth)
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

    func selectMediaBlock(id: BlockID) {
        guard let media = boxes.first(where: { $0.id == id }) as? MediaBlockBox else { return }
        takeFocus()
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

    func mediaContext(atCanvasPoint p: CGPoint) -> EditorMediaContext? {
        for case let g as MediaGroupBlockBox in boxes where p.y >= g.frame.minY && p.y < g.textOrigin.y {
            return EditorMediaContext(blockID: g.id.rawValue, kind: g.kind.rawValue)
        }
        for case let m as MediaBlockBox in boxes where p.y >= m.frame.minY && p.y < m.textOrigin.y {
            return EditorMediaContext(blockID: m.id.rawValue, kind: m.kind.rawValue)
        }
        return nil
    }

    func insertMediaGroup(kind: MediaGroupKind, mediaIDs: [String]) {
        guard !boxes.isEmpty, !mediaIDs.isEmpty else { return }
        insertCaptionedMedia {
            let group = MediaGroupBlock(id: BlockID.generate(), kind: kind, mediaIDs: mediaIDs)
            let box = MediaGroupBlockBox(group: group, mapper: mapper, width: effectiveWidth)
            box.mosaicProvider = mediaGroupMosaic
            return box
        }
    }

    func selectCollageTile(group: BlockID, index: Int) {
        takeFocus()
        if let s = selectedCollageTile, s.group == group, s.index == index {
            selectedCollageTile = nil
        } else {
            selectedCollageTile = (group, index)
        }
        if let g = boxes.first(where: { $0.id == group }) as? MediaGroupBlockBox { anchor = g.nodeStart; head = g.nodeStart }
        needsDisplay = true
        notifySelectionChanged()
    }

    func removeCollageTile(group: BlockID, index: Int) {
        guard let i = boxes.firstIndex(where: { $0.id == group }),
              let box = boxes[i] as? MediaGroupBlockBox, box.mediaIDs.indices.contains(index) else { return }
        selectedCollageTile = nil
        if box.mediaIDs.count <= 1 {
            editing { deleteMediaBox(at: i) }
        } else {
            editing {
                box.mediaIDs.remove(at: index)
                box.spoilers.remove(at: index)
            }
        }
    }

    func removeMediaBlock(id: BlockID) {
        guard let i = boxes.firstIndex(where: { $0.id == id }), boxes[i] is CaptionedMediaBlock else { return }
        editing { deleteMediaBox(at: i) }
    }

    func addMediaToGroup(groupID: BlockID, mediaIDs: [String]) {
        guard !mediaIDs.isEmpty, let box = boxes.first(where: { $0.id == groupID }) as? MediaGroupBlockBox else { return }
        editing {
            let newIDs = Array((box.mediaIDs + mediaIDs).prefix(10))
            box.spoilers = (0 ..< newIDs.count).map { $0 < box.spoilers.count ? box.spoilers[$0] : false }
            box.mediaIDs = newIDs
        }
    }

    public func replaceGroupMedia(groupID: String, index: Int, newMediaID: String) {
        guard let box = boxes.first(where: { $0.id == BlockID(groupID) }) as? MediaGroupBlockBox,
              box.mediaIDs.indices.contains(index) else { return }
        editing { box.mediaIDs[index] = newMediaID }
        dropHostedMedia(groupID, tile: index, controls: true)
        needsLayout = true
    }

    public func replaceMedia(blockID: String, newMediaID: String) {
        guard let box = boxes.first(where: { $0.id == BlockID(blockID) }) else { return }
        guard let media = box as? MediaBlockBox else { return }
        editing { media.mediaID = newMediaID }
        dropHostedMedia(blockID, tile: nil, controls: true)
        needsLayout = true
    }

    func setMediaGroupKind(groupID: BlockID, kind: MediaGroupKind) {
        guard let box = boxes.first(where: { $0.id == groupID }) as? MediaGroupBlockBox, box.kind != kind else { return }
        editing { box.kind = kind }
    }

    func isMediaSpoiler(blockID: BlockID, tileIndex: Int?) -> Bool {
        guard let box = boxes.first(where: { $0.id == blockID }) else { return false }
        if let g = box as? MediaGroupBlockBox {
            if let i = tileIndex, g.spoilers.indices.contains(i) { return g.spoilers[i] }
            return false
        }
        if let m = box as? MediaBlockBox { return m.spoiler }
        return false
    }

    func setMediaSpoiler(blockID: BlockID, tileIndex: Int?, spoiler: Bool) {
        guard let box = boxes.first(where: { $0.id == blockID }) else { return }
        if let g = box as? MediaGroupBlockBox {
            guard let i = tileIndex, g.spoilers.indices.contains(i), g.spoilers[i] != spoiler else { return }
            editing { g.spoilers[i] = spoiler }
            dropHostedMedia(blockID.rawValue, tile: i, controls: false)
        } else if let m = box as? MediaBlockBox {
            guard m.spoiler != spoiler else { return }
            editing { m.spoiler = spoiler }
            dropHostedMedia(blockID.rawValue, tile: nil, controls: false)
        } else {
            return
        }
        syncHostedMedia()
        needsLayout = true
    }

    func convertMediaToGroup(blockID: BlockID, kind: MediaGroupKind = .collage, addingMediaIDs: [String]) {
        guard let idx = boxes.firstIndex(where: { $0.id == blockID }) else { return }
        guard let source = boxes[idx] as? MediaBlockBox else { return }
        let sourceMediaID = source.mediaID
        let sourceSpoiler = source.spoiler
        let sourceCaption = mapper.runs(from: source.caption.attributedString)
        editing {
            let group = MediaGroupBlock(id: BlockID.generate(), kind: kind,
                                        mediaIDs: [sourceMediaID] + addingMediaIDs, caption: sourceCaption,
                                        spoilers: [sourceSpoiler])
            let box = MediaGroupBlockBox(group: group, mapper: mapper, width: effectiveWidth)
            box.mosaicProvider = mediaGroupMosaic
            var nb = boxes; nb[idx] = box; boxes = nb
            recomputeSpans()
            anchor = box.textStart; head = box.textStart
        }
    }

    func mediaID(forBlock id: BlockID, tileIndex: Int?) -> String? {
        guard let box = boxes.first(where: { $0.id == id }) else { return nil }
        if let g = box as? MediaGroupBlockBox, let i = tileIndex, g.mediaIDs.indices.contains(i) { return g.mediaIDs[i] }
        return (box as? MediaBlockBox)?.mediaID
    }
}
