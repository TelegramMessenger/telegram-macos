import Foundation
import enum LoomCore.Value
import LoomUI
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
struct HostedEmojiFrame {
    let id: String
    let emoji: EditorEmojiFrame
    var canvasFrame: CGRect
    var mediaFrame: CGRect

    static func fitted(dimensions: CGSize?, in rect: CGRect) -> CGRect {
        let target: CGSize
        if let dims = dimensions, dims.width > 0, dims.height > 0 {
            let scale = min(rect.width / dims.width, rect.height / dims.height)
            target = CGSize(width: dims.width * scale, height: dims.height * scale)
        } else {
            let side = min(rect.width, rect.height)
            target = CGSize(width: side, height: side)
        }
        return CGRect(x: rect.midX - target.width / 2, y: rect.midY - target.height / 2, width: target.width, height: target.height)
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func syncEmojiViews() {
        if emojiFrames.isEmpty && !root.containsTextLayout(where: { $0.hasAttachments }) {
            return
        }
        var nextFrames: [String: HostedEmojiFrame] = [:]
        var nextOrder: [String] = []
        nextFrames.reserveCapacity(emojiFrames.count)

        root.forEachVisibleTextLayout { layout, _, _, origin in
            guard layout.hasAttachments else { return }
            for item in layout.emojiAttachments() {
                let canvasRect = item.rect.offsetBy(dx: origin.x, dy: origin.y)
                    .insetBy(dx: -item.renderBoost / 2, dy: -item.renderBoost / 2)
                if var existing = emojiFrames[item.instanceID], existing.id == item.id {
                    existing.canvasFrame = canvasRect
                    existing.mediaFrame = HostedEmojiFrame.fitted(dimensions: existing.emoji.dimensions, in: canvasRect)
                    nextFrames[item.instanceID] = existing
                    nextOrder.append(item.instanceID)
                } else if let created = emojiFrameProvider?(item.id, canvasRect.size) {
                    let mediaRect = HostedEmojiFrame.fitted(dimensions: created.dimensions, in: canvasRect)
                    nextFrames[item.instanceID] = HostedEmojiFrame(id: item.id, emoji: created, canvasFrame: canvasRect, mediaFrame: mediaRect)
                    nextOrder.append(item.instanceID)
                }
            }
        }
        let oldFrames = emojiFrames
        emojiFrames = nextFrames
        emojiOrder = nextOrder
        cullEmojiFrames()
        withExtendedLifetime(oldFrames) {}
    }

    func cullEmojiFrames() {
        let hidden = view.isHiddenOrHasHiddenAncestor
        let prefetched = (scrolledRect ?? bounds).insetBy(dx: -emojiCullMargin, dy: -emojiCullMargin)
        var values: [Value] = []
        if !hidden && !emojiOrder.isEmpty {
            values.reserveCapacity(emojiOrder.count)
            for iid in emojiOrder {
                guard let host = emojiFrames[iid], prefetched.intersects(host.canvasFrame) else { continue }
                var fields: [String: Value] = [
                    "id": .string(iid), "k": .string(host.emoji.key), "m": .string(host.emoji.mode),
                    "x": .double(host.mediaFrame.minX), "y": .double(host.mediaFrame.minY),
                    "w": .double(host.mediaFrame.width), "h": .double(host.mediaFrame.height),
                ]
                if let tint = host.emoji.tint { fields["c"] = .string(tint) }
                if host.emoji.placeholder { fields["p"] = .bool(true) }
                values.append(.record(fields))
            }
        }
        var changed = false
        if lastEmojiArea != bounds {
            lastEmojiArea = bounds
            view.set("area", .list([.double(bounds.minX), .double(bounds.minY), .double(bounds.width), .double(bounds.height)]))
            changed = true
        }
        if lastEmojiValues != values {
            lastEmojiValues = values
            view.set("emojis", .list(values))
            changed = true
        }
        if changed { view.updateNow() }
    }
}
