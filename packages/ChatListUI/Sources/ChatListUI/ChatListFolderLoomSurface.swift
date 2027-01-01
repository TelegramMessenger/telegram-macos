import PlatformServices; import Foundation; import LoomCore
import InputDataUI
import LoomApp; import LoomUI

final class ChatListFolderLoomSurface {
    private(set) weak var view: (any LoomPageView)?
    private(set) var targetFrame: CGRect = .zero
    private let id: String
    private let location: () -> (frame: CGRect, visible: CGRect)?
    private var reveal: (() -> Void)?

    init?(view page: any LoomPageView, id: String) {
        guard let key = page.displayedPart(id: id)?.identity else { return nil }
        (view, self.id) = (page, id)
        location = { [weak page] in
            guard let part = page?.displayedPart(id: id), part.identity == key else { return nil }
            return (part.frame, part.visible)
        }
    }

    var isCurrent: Bool { location() != nil }
    var frame: CGRect? { location()?.frame }

    private var onScreen: (frame: CGRect, visible: CGRect)? {
        guard let view, !view.isHiddenOrHasHiddenAncestor, let part = location() else { return nil }
        let visible = part.visible.intersection(view.bounds).intersection(view.visibleRect)
        return visible.isEmpty ? nil : (part.frame, visible)
    }

    var visibleFrame: CGRect? { onScreen?.visible }
    var screenFrame: CGRect? {
        guard let frame = onScreen?.frame, let view, let window = view.window, window.isVisible else { return nil }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    fileprivate func refresh() -> Bool {
        guard let frame = onScreen?.frame else { return false }
        targetFrame = frame
        return true
    }

    func snapshot(scale: CGFloat? = nil) -> LoomPixelImage? {
        isCurrent ? view?.snapshot(id: id, scale: scale) : nil
    }

    func hide() {
        guard reveal == nil, isCurrent, let view else { return }
        let layers = view.attachmentLayers(id: id), key = "loom.elementBacking." + UUID().uuidString
        guard !layers.isEmpty else {
            view.setInteractionHidden(true, id: id)
            reveal = { [weak view, id] in view?.setInteractionHidden(false, id: id) }
            return
        }
        LoomLayerConceal.hide(layers, key: key)
        reveal = { LoomLayerConceal.show(layers, key: key) }
    }

    func restore() { reveal?(); reveal = nil }
    deinit { restore() }
}

final class ChatListFolderLoomPointer {
    struct Candidate {
        let avatar: ChatListFolderLoomSurface
        let decorations: [ChatListFolderLoomSurface]
        let eligible: () -> Bool
        let begin: (PlatformInputEvent, Candidate) -> Session?
    }

    struct Session {
        let cancel: () -> Void
        let isPresenting: () -> Bool
    }

    var candidate: ((CGPoint) -> Candidate?)?
    private var press: (event: PlatformInputEvent, point: CGPoint, candidate: Candidate)?
    private var drag: (candidate: Candidate, session: Session)?
    private var consumed = false, moved = false

    func follow(_ page: any LoomPageView) {
        page.onHostPrimaryPointer = { [weak page] event, point in
            guard let page, let event = event.platformEvent else { return false }
            switch event.kind {
            case .mouseDown: self.take(event, at: point, on: page)
            case .mouseDragged: return self.pull(event, to: point, on: page)
            default: self.press = nil
            }
            return self.consumed
        }
        let update = page.onUpdate
        page.onUpdate = { [weak page] metrics in
            update?(metrics)
            if let page { self.validate(page) }
        }
    }

    private func take(_ event: PlatformInputEvent, at point: CGPoint, on page: any LoomPageView) {
        invalidate()
        (consumed, moved) = (false, false)
        guard isPlain(event), !page.isRevealActive, let candidate = candidate?(point), candidate.eligible(), candidate.avatar.visibleFrame?.contains(point) == true else { return }
        press = (event, point, candidate)
    }

    private func pull(_ event: PlatformInputEvent, to point: CGPoint, on page: any LoomPageView) -> Bool {
        guard !consumed, let press else { return consumed }
        if !moved, !LoomPressTravel.isStill(point, from: press.point) {
            if event.timestamp - press.event.timestamp >= LoomPointerPress.holdDelay { self.press = nil; return false }
            moved = true
        }
        guard LoomPressTravel.reaches(point, from: press.point, threshold: 5) else { return true }
        validate(page)
        page.cancelPress()
        start()
        return true
    }

    private func start() {
        guard let press else { return }
        (self.press, consumed) = (nil, true)
        if let session = press.candidate.begin(press.event, press.candidate) { drag = (press.candidate, session) }
    }

    private func isPlain(_ event: PlatformInputEvent) -> Bool { event.clickCount == 1 && event.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) }

    private func validate(_ view: any LoomPageView) {
        let interrupted = view.window == nil || view.isRevealActive
        if let press, interrupted || !press.candidate.eligible() || press.candidate.avatar.visibleFrame == nil {
            (self.press, consumed) = (nil, true)
        }
        if let drag, interrupted || !drag.session.isPresenting() || !drag.candidate.eligible() || drag.candidate.avatar.visibleFrame == nil {
            invalidate()
            consumed = true
        }
    }

    func invalidate() {
        let cancel = drag?.session.cancel
        (press, drag) = (nil, nil)
        cancel?()
    }

    deinit { invalidate() }
}

final class ChatListFolderLoomTargets {
    private struct Entry {
        let row: ChatListFolderLoomSurface
        let contents: [ChatListFolderLoomSurface]
        let contentIds: [String]
    }

    private weak var view: (any LoomPageView)?
    private var entries: [String: Entry] = [:]

    init(view: any LoomPageView) { self.view = view }

    func update(_ targets: [(String, [String])]) {
        guard let view else { clear(); return }
        var updated: [String: Entry] = [:]
        updated.reserveCapacity(targets.count)
        for (id, ids) in targets {
            let visibleIds = ids.lazy.filter { !$0.isEmpty }
            if let entry = entries[id], entry.contentIds == ids, entry.row.refresh(), entry.contents.allSatisfy({ $0.refresh() }) {
                updated[id] = entry
                continue
            }
            guard let row = ChatListFolderLoomSurface(view: view, id: id), row.refresh() else { continue }
            let contents: [ChatListFolderLoomSurface] = visibleIds.compactMap { ChatListFolderLoomSurface(view: view, id: $0) }
            guard contents.count == visibleIds.count, contents.allSatisfy({ $0.refresh() }) else { continue }
            updated[id] = Entry(row: row, contents: contents, contentIds: ids)
        }
        entries = updated
    }

    func row(_ id: String) -> ChatListFolderLoomSurface? { entries[id]?.row }
    func contents(_ id: String) -> [ChatListFolderLoomSurface]? { entries[id]?.contents }
    func id(for row: ChatListFolderLoomSurface) -> String? { entries.first(where: { $0.value.row === row })?.key }

    func appearance(_ id: String, make: (String, () -> [LoomPixelImage?]) -> ChatListFolderDropAppearance?) -> ChatListFolderDropAppearance? {
        guard let entry = entries[id] else { return nil }
        let ids = entry.contentIds
        guard let result = make(id, {
            var views = entry.contents.makeIterator()
            return ids.map { $0.isEmpty ? nil : views.next()?.snapshot() }
        }) else { return nil }
        guard ids.count != entry.contents.count else { return result }
        return (result.identity, result.selected, { zip(ids, result.images()).compactMap { $0.isEmpty ? nil : $1 } })
    }

    func clear() { entries.removeAll() }
}

final class ChatListFolderLoomViewport {
    private weak var view: (any LoomPageView)?
    private let scrollId: String

    init(view: any LoomPageView, scrollId: String) {
        self.view = view
        self.scrollId = scrollId
    }

    var frame: CGRect {
        guard let view, !view.isRevealActive, let frame = view.pageRect(id: scrollId) else { return .zero }
        return frame.intersection(view.bounds).intersection(view.visibleRect)
    }
}
