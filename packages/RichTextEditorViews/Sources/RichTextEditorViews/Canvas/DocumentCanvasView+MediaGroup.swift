import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    func invalidateMediaControls(_ key: String) {
        mediaControlsViews.removeValue(forKey: key)?.view.removeFromSuperview()
    }

    func mediaTileIndex(forBlock id: BlockID, controlIndex: Int) -> Int? {
        guard let box = boxes.first(where: { $0.id == id }) else { return nil }
        if let group = box as? MediaGroupBlockBox {
            if group.kind == .slideshow {
                guard controlIndex == 0,
                      let hosted = mediaGroupTileViews["\(id.rawValue)#slider"], hosted.mediaIDs == group.mediaIDs,
                      let index = mediaGroupSliderIndex?(hosted.view),
                      group.mediaIDs.indices.contains(index) else { return nil }
                return index
            }
            return group.mediaIDs.indices.contains(controlIndex) ? controlIndex : nil
        }
        return controlIndex == 0 && box is MediaBlockBox ? 0 : nil
    }

    func syncMediaGroupViews() {
        defer { updateMediaSelectionHighlight() }
        var present = Set<String>()
        var regions: [(key: String, block: String, tile: Int?, frame: CGRect)] = []
        for box in boxes {
            let id = box.id.rawValue
            if let hosted = mediaBlockViews[id] {
                regions.append(("single:" + id, id, nil, hosted.canvasFrame))
            }
            guard let group = box as? MediaGroupBlockBox else { continue }
            if group.kind == .slideshow {
                let key = "\(id)#slider"
                present.insert(key)
                syncSlider(group, key: key)
            } else {
                for (index, frame) in group.mediaTileFrames().prefix(group.mediaIDs.count).enumerated() {
                    let key = "\(id)#\(index)"
                    present.insert(key)
                    syncCollageTile(group, index: index, key: key, frame: frame)
                    regions.append(("collage:" + key, id, index, frame))
                }
            }
        }
        discardStaleHostedMedia(\.mediaGroupTileViews, keeping: present)
        mediaSelectionSurface?.setRegions(regions)
        syncMediaControlsViews()
    }

    private func syncCollageTile(_ group: MediaGroupBlockBox, index: Int, key: String, frame: CGRect) {
        let old = mediaGroupTileViews[key]
        let id = group.mediaIDs[index]
        let spoiler = group.spoilers.indices.contains(index) ? group.spoilers[index] : false
        if let old, old.mediaID == id, old.spoiler == spoiler,
           abs(old.canvasFrame.width - frame.width) < 0.5, abs(old.canvasFrame.height - frame.height) < 0.5 {
            return old.place(in: frame)
        }
        detachHostedMedia(mediaGroupTileViews.removeValue(forKey: key))
        guard let tile = mediaGroupTileProvider(id, spoiler, frame.size) else { return }
        let hosted = HostedMediaBlock(view: tile)
        hosted.mediaID = id
        hosted.spoiler = spoiler
        mediaGroupTileViews[key] = hosted
        ensureMediaSelectionSurface().addNative(hosted.view)
        hosted.place(in: frame)
    }

    private func syncSlider(_ group: MediaGroupBlockBox, key: String) {
        let width = group.canvasWidth
        let old = mediaGroupTileViews[key]
        let hosted: HostedMediaBlock
        if let old, old.mediaIDs == group.mediaIDs, old.spoilers == group.spoilers,
           abs(old.canvasFrame.width - width) < 0.5 {
            hosted = old
        } else {
            let updated = mediaGroupSliderUpdateProvider?(group.mediaIDs, group.spoilers, width, old?.view)
            if let old, old.view !== updated { detachHostedMedia(old) }
            guard let updated else { mediaGroupTileViews[key] = nil; return }
            hosted = old.flatMap { $0.view === updated ? $0 : nil } ?? HostedMediaBlock(view: updated)
            hosted.mediaIDs = group.mediaIDs
            hosted.spoilers = group.spoilers
            mediaGroupTileViews[key] = hosted
            let surface = ensureMediaSelectionSurface()
            if hosted.view.appKitView?.superview !== surface.view { surface.addNative(hosted.view) }
        }
        if hosted.view.frame.height > 0, group.updateHostHeight(hosted.view.frame.height) { needsLayout = true }
        hosted.place(in: group.mediaAreaFrame)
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
                if let native = created.view.appKitView { view.addSubview(native, positioned: .above, relativeTo: mediaBlockHost) }
            }
            hosted.view.frame = area
        }
        for key in mediaControlsViews.keys where !present.contains(key) { invalidateMediaControls(key) }
    }
}
