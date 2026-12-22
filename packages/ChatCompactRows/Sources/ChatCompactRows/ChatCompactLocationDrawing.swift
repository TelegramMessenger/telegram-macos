#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import ChatDrawnRows

extension ChatLoomVisualBubble {
    public static func makeLocation(_ item: ChatCompactLocationItem, key: Int, store: ChatLoomVisualStore) -> Self? {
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
        guard let cell = mapCell(map: item.map, parameters: item.parameters, flags: item.positionFlags, account: item.context.account,
                                 parent: item.parent, frame: frame, key: key, store: store) else { return nil }
        result.cells = [cell]
        var chrome = item.drawnChrome()
        if item.live != nil {
            chrome.parts.removeAll { $0.suffix == "ld" }
            chrome.marks.removeAll()
        }
        result.chrome = chrome.isEmpty ? nil : chrome
        result.extras.regions = chrome.regions
        result.families.formUnion(chrome.families)
        if let venue = item.parameters.venueText, venue.layoutSize.width > 0 {
            let origin = CGPoint(x: content.minX + venueTextInset, y: content.minY + round((content.height - venue.layoutSize.height) / 2))
            result.extras.parts.append(.init(suffix: "vt", text: .init(venue, drawingSize: venue.layoutSize, origin: origin)))
        }
        if let live = item.live, let title = item.liveTitleFrame, let updated = item.liveUpdatedFrame, let timer = item.liveTimerFrame {
            if let titleLabel = live.title.label {
                result.extras.parts.append(.init(suffix: "ll", text: .init(titleLabel, drawingSize: title.size, origin: title.origin)))
            }
            if let updatedLabel = live.updated.label {
                result.extras.parts.append(.init(suffix: "lu", text: .init(updatedLabel, drawingSize: updated.size, origin: updated.origin)))
            }
            let timeout = Double(live.timeout)
            let origin = store.timerOrigin(key, item: ObjectIdentifier(item), start: live.start)
            let now = Date().timeIntervalSinceReferenceDate + 1
            let fraction = timeout > 0 ? origin.start / 100 * (1 - (now - origin.time) / timeout) : origin.start / 100
            result.timers.append((Countdown(frame: timer, background: .clear, foreground: live.color, border: liveTimerBorder / 2 + 1,
                                            fraction: CGFloat(max(0, min(1, fraction))), duration: 1), liveTimerOuter))
            store.tick(key)
        } else if item.isBubbled {
            if let dateFrame = item.dateFrame {
                result.extras.parts.append(.init(suffix: "d", text: .init(item.date, drawingSize: dateFrame.size, origin: dateFrame.origin)))
            }
            if let label = item.edit?.label, let frame = item.editFrame {
                result.extras.parts.append(.init(suffix: "e", text: .init(label, drawingSize: frame.size, origin: frame.origin)))
            }
            if let paid = item.paid, let frame = item.paidFrame {
                result.extras.parts.append(.init(suffix: "pd", text: .init(paid.count, drawingSize: frame.size, origin: frame.origin)))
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
