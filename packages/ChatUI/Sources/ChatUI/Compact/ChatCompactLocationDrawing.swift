import ChatCore
import Foundation
import LoomCore

extension ChatLoomVisualBubble {
    static func makeLocation(_ item: ChatCompactLocationItem, key: Int, store: ChatLoomVisualStore) -> Self? {
        let geometry = item.geometry
        let content = geometry.content
        let backdrop = item.backdrop
        guard !item.isBubbled || backdrop != nil else { return nil }
        var result = Self(kind: .map, backdrop: backdrop)
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !item.isIncoming, interaction: item.chatInteraction, presentation: item.presentation) else { return nil }
        result.fillMode = outgoingFill.mode
        if outgoingFill.isGradient { result.families.insert(.gradient) }
        store.touch(key)
        let frame = CGRect(origin: content.origin, size: item.parameters.arguments.imageSize)
        guard let cell = mapCell(map: item.parameters.map, parameters: item.parameters, flags: item.positionFlags, account: item.context.account,
                                 parent: item.parent, frame: frame, key: key, store: store) else { return nil }
        result.cells = [cell]
        var chrome = item.drawnChrome()
        if item.live != nil {
            chrome.parts.removeAll { $0.suffix == "ld" || item.isBubbled && ["le", "$"].contains($0.suffix) }
            chrome.marks.removeAll()
        }
        result.chrome = chrome.isEmpty ? nil : chrome
        result.extras.regions = chrome.regions
        result.families.formUnion(chrome.families)
        if let venue = item.parameters.venueText, venue.layoutSize.width > 0 {
            let origin = CGPoint(x: content.minX + venueTextInset, y: content.minY + round((content.height - venue.layoutSize.height) / 2))
            result.extras.parts.append(.init(suffix: "vt", text: .init(venue, drawingSize: venue.layoutSize, origin: origin)))
        }
        if let live = item.live, let title = geometry.title, let updated = geometry.updated, let timer = geometry.timer {
            if let titleLabel = live.title.label {
                result.extras.parts.append(.init(suffix: "ll", text: .init(titleLabel, drawingSize: title.size, origin: title.origin)))
            }
            if let updatedLabel = live.updated.label {
                result.extras.parts.append(.init(suffix: "lu", text: .init(updatedLabel, drawingSize: updated.size, origin: updated.origin)))
            }
            let duration = 1.0
            let progress = ChatCompactStickerGeometry.document.value("progress", [live.timer, .double(Date().timeIntervalSince1970), .double(duration)], slot: "plan")
            if let fraction = progress?.asFiniteDouble {
                result.timers.append((Countdown(frame: timer, background: .clear, foreground: live.color, border: liveTimerBorder / 2 + 1,
                                                fraction: CGFloat(fraction), duration: duration), liveTimerOuter))
            }
            if case .null? = progress { item.refreshLiveLocation() }
            else if let next = live.refresh { item.refreshLiveLocation(at: next) }
            if live.timer != .null && progress != .null { store.tick(key) }
        } else if item.isBubbled {
            if let dateFrame = item.dateFrame {
                result.extras.parts.append(.init(suffix: "d", text: .init(item.date, drawingSize: dateFrame.size, origin: dateFrame.origin)))
            }
            result.extras.marks = item.stampMarks
        }
        if item.overlay {
            result.pill = Pill(frame: item.stamp, blur: item.blurStamp)
            result.regions.append(Region(kind: .status, frame: item.stamp, message: item.parent.id, index: 0))
        }
        if let rect = item.reactionsFrame, item.reactionsLayout != nil {
            guard ChatLoomDrawnRecord.validRect(rect) else { return nil }
            result.extras.regions.append((.reactions, rect))
            result.families.insert(.reactions)
        }
        result.regions.append(Region(kind: .media, frame: content, message: item.parent.id, index: 0))
        if let author = item.author, let frame = item.authorFrame {
            result.texts.append(DrawnText(frame: frame, layout: author, role: .name, selectable: false))
        }
        if item.live == nil, item.dateFrame != nil {
            result.texts.append(DrawnText(frame: item.stamp, layout: item.date, role: .time, selectable: false))
        }
        return result
    }
}
