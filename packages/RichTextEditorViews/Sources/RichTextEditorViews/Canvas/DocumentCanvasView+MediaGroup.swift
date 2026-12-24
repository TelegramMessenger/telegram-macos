#if os(macOS)
import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    func invalidateGroupTile(_ key: String) {
        detachHostedMedia(mediaGroupTileViews[key])
        mediaGroupTileViews[key] = nil
    }

    func invalidateSingleMedia(_ key: String) {
        detachHostedMedia(mediaBlockViews[key])
        mediaBlockViews[key] = nil
    }

    func invalidateMediaControls(_ key: String) {
        mediaControlsViews.removeValue(forKey: key)?.view.removeFromSuperview()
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

        var regions: [(key: String, block: String, tile: Int?, frame: CGRect)] = []
        for box in boxes {
            let id = box.id.rawValue
            if let hosted = mediaBlockViews[id] {
                regions.append(("single:" + id, id, nil, hosted.canvasFrame))
            } else if let group = box as? MediaGroupBlockBox, group.kind == .collage {
                forEachCollageTile(in: group) { regions.append(("collage:" + $1, id, $0, $2)) }
            }
        }
        mediaSelectionSurface?.setRegions(regions)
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
            if hosted.view.appKitView?.superview !== surface.view { surface.addNative(hosted.view) }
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
                if let native = created.view.appKitView { view.addSubview(native, positioned: .above, relativeTo: mediaBlockHost) }
            }
            hosted.view.frame = area
        }
        for key in mediaControlsViews.keys where !present.contains(key) { invalidateMediaControls(key) }
    }
}
#endif
