import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func insertMediaBlock(kind: MediaKind, mediaID: String) {
        insertCaptionedMedia {
            let block = MediaBlock(id: BlockID.generate(), kind: kind, mediaID: mediaID)
            return MediaBlockBox(media: block, mapper: mapper, width: effectiveWidth)
        }
    }

    var selectedMediaIndex: Int? {
        guard hasSelection, let index = root.lastNodeIndex(startingAtOrBefore: selFrom),
              let media = boxes[index] as? CaptionedMediaBlock, media.nodeStart == selFrom, selTo <= media.textStart else { return nil }
        return index
    }

    func soleSelectedMedia<T: CaptionedMediaBlock>(of type: T.Type) -> T? {
        selectedMediaIndex.flatMap { boxes[$0] as? T }
    }

    func selectMediaBlock(id: BlockID) {
        guard let media = boxes.first(where: { $0.id == id }) as? MediaBlockBox else { return }
        takeFocus()
        let wasSelected = soleSelectedMedia(of: MediaBlockBox.self)?.id == media.id
        setCaret(global: media.nodeStart)
        if !wasSelected { setSelectionHead(global: media.textStart) }
    }

    func coveredBlockIDs(from: Int, to: Int) -> Set<BlockID> {
        guard from != to else { return [] }
        return Set(boxes.lazy.compactMap { box -> BlockID? in
            guard from <= box.nodeStart, box.nodeStart <= to else { return nil }
            if box is CaptionedMediaBlock {
                return to >= box.textStart + box.textLength ? box.id : nil
            }
            if box is ButtonRowBox {
                return to >= box.nodeStart + box.nodeSize - 2 ? box.id : nil
            }
            guard box is TableBlockBox, let last = box.leafRegions().last else { return nil }
            return to >= last.globalStart + last.length ? box.id : nil
        })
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

    func mediaGroupBox(_ group: MediaGroupBlock, width: CGFloat) -> MediaGroupBlockBox {
        let box = MediaGroupBlockBox(group: group, mapper: mapper, width: width)
        box.mosaicProvider = mediaGroupMosaic
        return box
    }

    func insertMediaGroup(kind: MediaGroupKind, mediaIDs: [String]) {
        guard !mediaIDs.isEmpty else { return }
        insertCaptionedMedia {
            mediaGroupBox(MediaGroupBlock(id: .generate(), kind: kind, mediaIDs: mediaIDs), width: effectiveWidth)
        }
    }

    func selectCollageTile(group: BlockID, index: Int) {
        takeFocus()
        let selected = selectedCollageTile.map { $0.group == group && $0.index == index } ?? false
        selectedCollageTile = selected ? nil : (group, index)
        if let g = boxes.first(where: { $0.id == group }) as? MediaGroupBlockBox { placeCaret(g.nodeStart) }
        needsDisplay = true
        notifySelectionChanged()
    }

    func removeCollageTile(group: BlockID, index: Int) {
        guard let i = boxes.firstIndex(where: { $0.id == group }),
              let box = boxes[i] as? MediaGroupBlockBox, box.mediaIDs.indices.contains(index) else { return }
        selectedCollageTile = nil
        editing {
            if box.mediaIDs.count <= 1 { return deleteMediaBox(at: i) }
            box.mediaIDs.remove(at: index)
            box.spoilers.remove(at: index)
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
        if let g = box as? MediaGroupBlockBox, let i = tileIndex, g.spoilers.indices.contains(i) { return g.spoilers[i] }
        return (box as? MediaBlockBox)?.spoiler ?? false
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
        guard let idx = boxes.firstIndex(where: { $0.id == blockID }), let source = boxes[idx] as? MediaBlockBox else { return }
        let group = MediaGroupBlock(id: .generate(), kind: kind, mediaIDs: [source.mediaID] + addingMediaIDs,
                                    caption: mapper.runs(from: source.caption.attributedString), spoilers: [source.spoiler])
        editing {
            let box = mediaGroupBox(group, width: effectiveWidth)
            boxes[idx] = box
            recomputeSpans()
            placeCaret(box.textStart)
        }
    }

    func mediaID(forBlock id: BlockID, tileIndex: Int?) -> String? {
        guard let box = boxes.first(where: { $0.id == id }) else { return nil }
        if let g = box as? MediaGroupBlockBox, let i = tileIndex, g.mediaIDs.indices.contains(i) { return g.mediaIDs[i] }
        return (box as? MediaBlockBox)?.mediaID
    }
}
