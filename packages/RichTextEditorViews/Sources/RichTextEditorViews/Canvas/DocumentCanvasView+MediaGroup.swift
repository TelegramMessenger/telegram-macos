import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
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
        window?.makeFirstResponder(view)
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

    func replaceGroupMedia(groupID: String, index: Int, newMediaID: String) {
        guard let box = boxes.first(where: { $0.id == BlockID(groupID) }) as? MediaGroupBlockBox,
              box.mediaIDs.indices.contains(index) else { return }
        editing { box.mediaIDs[index] = newMediaID }
        let key = "\(groupID)#\(index)"
        invalidateGroupTile(key)
        mediaSelectionSurface?.removeSelection("collage:" + key)
        invalidateMediaControls(groupID)
        needsLayout = true
    }

    func replaceMedia(blockID: String, newMediaID: String) {
        guard let box = boxes.first(where: { $0.id == BlockID(blockID) }) else { return }
        if let media = box as? MediaBlockBox {
            editing { media.mediaID = newMediaID }
            invalidateSingleMedia(blockID)
        } else {
            return
        }
        invalidateMediaControls(blockID)
        needsLayout = true
    }

    private func invalidateGroupTile(_ key: String) {
        detachHostedMedia(mediaGroupTileViews[key])
        mediaGroupTileViews[key] = nil
    }

    private func invalidateSingleMedia(_ key: String) {
        detachHostedMedia(mediaBlockViews[key])
        mediaBlockViews[key] = nil
    }

    private func invalidateMediaControls(_ key: String) {
        if let view = mediaControlsViews.removeValue(forKey: key)?.view {
            mediaSelectionSurface?.removeNative(view)
        }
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
            invalidateGroupTile("\(blockID.rawValue)#\(i)")
        } else if let m = box as? MediaBlockBox {
            guard m.spoiler != spoiler else { return }
            editing { m.spoiler = spoiler }
            invalidateSingleMedia(blockID.rawValue)
        } else {
            return
        }
        syncMediaBlockViews()
        syncMediaGroupViews()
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

    func mediaTileIndex(forBlock id: BlockID, controlIndex: Int) -> Int? {
        guard let box = boxes.first(where: { $0.id == id }) else { return nil }
        if let group = box as? MediaGroupBlockBox {
            if group.kind == .slideshow {
                guard controlIndex == 0,
                      let hosted = mediaGroupTileViews["\(id.rawValue)#slider"], hosted.mediaIDs == group.mediaIDs,
                      let index = (hosted.view as? MediaGroupSliderSelectionProviding)?.currentMediaIndex,
                      group.mediaIDs.indices.contains(index) else { return nil }
                return index
            }
            return group.mediaIDs.indices.contains(controlIndex) ? controlIndex : nil
        }
        return controlIndex == 0 && box is MediaBlockBox ? 0 : nil
    }

    func mediaID(forBlock id: BlockID, tileIndex: Int?) -> String? {
        guard let box = boxes.first(where: { $0.id == id }) else { return nil }
        if let g = box as? MediaGroupBlockBox, let i = tileIndex, g.mediaIDs.indices.contains(i) { return g.mediaIDs[i] }
        return (box as? MediaBlockBox)?.mediaID
    }

    func syncMediaGroupViews() {
        defer { updateMediaSelectionHighlight() }
        var present = Set<String>()
        for case let group as MediaGroupBlockBox in boxes {
            if group.kind == .slideshow {
                let key = "\(group.id.rawValue)#slider"
                present.insert(key)
                syncSlider(group, key: key)
            } else {
                forEachCollageTile(in: group) { index, key, frame in
                    present.insert(key)
                    syncCollageTile(group, index: index, key: key, frame: frame)
                }
            }
        }
        discardStaleHostedMedia(\.mediaGroupTileViews, keeping: present)

        var regions: [CanvasMediaSelectionSurface.Region] = []
        for case let group as MediaGroupBlockBox in boxes where group.kind == .collage {
            forEachCollageTile(in: group) { index, key, frame in
                regions.append(.init(key: "collage:" + key, block: group.id.rawValue, tile: index, frame: frame))
            }
        }
        if !regions.isEmpty {
            ensureMediaSelectionSurface().setCollage(regions)
        } else {
            mediaSelectionSurface?.setCollage([])
        }
        syncMediaControlsViews()
    }

    private func forEachCollageTile(in group: MediaGroupBlockBox, _ body: (Int, String, CGRect) -> Void) {
        let frames = group.tileFrames()
        let origin = group.mediaOrigin
        for (index, tile) in frames.enumerated() where index < group.mediaIDs.count {
            let frame = CGRect(x: origin.x + tile.minX, y: origin.y + tile.minY,
                               width: tile.size.width, height: tile.size.height)
            body(index, "\(group.id.rawValue)#\(index)", frame)
        }
    }

    private func syncCollageTile(_ group: MediaGroupBlockBox, index: Int, key: String, frame: CGRect) {
        let old = mediaGroupTileViews[key]
        let id = group.mediaIDs[index]
        let spoiler = group.spoilers.indices.contains(index) ? group.spoilers[index] : false
        let hosted: HostedMediaBlock
        if let old, old.mediaID == id, old.spoiler == spoiler,
           abs(old.canvasFrame.width - frame.width) < 0.5, abs(old.canvasFrame.height - frame.height) < 0.5 {
            hosted = old
        } else {
            detachHostedMedia(old)
            guard let created = mediaGroupTileProvider(id, spoiler, frame.size) else {
                mediaGroupTileViews[key] = nil
                return
            }
            hosted = created
            hosted.mediaID = id
            hosted.spoiler = spoiler
            mediaGroupTileViews[key] = hosted
            ensureMediaSelectionSurface().addNative(hosted.view)
        }
        hosted.view.frame = frame
        hosted.canvasFrame = frame
    }

    private func syncSlider(_ group: MediaGroupBlockBox, key: String) {
        let width = group.canvasWidth
        let old = mediaGroupTileViews[key]
        let hosted: HostedMediaBlock
        if let old, old.mediaIDs == group.mediaIDs, old.spoilers == group.spoilers,
           abs(old.canvasFrame.width - width) < 0.5 {
            hosted = old
        } else {
            let updated = mediaGroupSliderUpdateProvider?(group.mediaIDs, group.spoilers, width, old)
            if let old, old !== updated { detachHostedMedia(old) }
            guard let updated else { mediaGroupTileViews[key] = nil; return }
            hosted = updated
            hosted.mediaIDs = group.mediaIDs
            hosted.spoilers = group.spoilers
            mediaGroupTileViews[key] = hosted
            let surface = ensureMediaSelectionSurface()
            if hosted.view.superview !== surface.view { surface.addNative(hosted.view) }
        }
        let height = hosted.view.frame.height
        if height > 0, group.hostHeight.map({ abs($0 - height) > 0.5 }) ?? true {
            group.hostHeight = height
            needsLayout = true
        }
        let frame = CGRect(x: group.frame.minX - group.contentMargin, y: group.mediaOrigin.y,
                           width: width, height: group.mediaAreaHeight)
        hosted.view.frame = frame
        hosted.canvasFrame = frame
    }

    func syncMediaControlsViews() {
        guard let provider = mediaControlsProvider else {
            for key in mediaControlsViews.keys { invalidateMediaControls(key) }
            return
        }
        var present = Set<String>()
        for box in boxes {
            guard let media = box as? MediaControlsProviding, let kind = media.mediaControlsKind else { continue }
            let key = box.id.rawValue
            present.insert(key)
            let area = media.mediaAreaFrame
            let localTiles = media.mediaTileFrames().map { $0.offsetBy(dx: -area.minX, dy: -area.minY) }
            let hosted: HostedMediaControls
            if let current = mediaControlsViews[key], current.matchesLayout(kind: kind, size: area.size, tiles: localTiles) {
                hosted = current
            } else {
                invalidateMediaControls(key)
                let context = MediaControlsContext(blockID: key, kind: kind, areaSize: area.size, tileFrames: localTiles)
                guard let created = provider(context) else { mediaControlsViews[key] = nil; continue }
                mediaControlsViews[key] = created
                hosted = created
            }
            ensureMediaSelectionSurface().addNative(hosted.view)
            hosted.view.frame = area
        }
        for key in mediaControlsViews.keys where !present.contains(key) { invalidateMediaControls(key) }
    }
}
