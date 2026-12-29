import PlatformServices; import Foundation; import LoomCore
import InputDataUI
import LoomUI

final class ChatListFolderLoomSurface {
    private(set) weak var view: LoomView?
    private(set) var targetFrame: CGRect = .zero
    private let id: String
    private let backing: LoomElementBacking?
    private let location: () -> (frame: CGRect, visible: CGRect)?
    private var reveal: (() -> Void)?

    convenience init?(view: LoomView, element: Element) { self.init(view: view, id: element.style.id, element: element) }

    init?(view: LoomView, id: String, element: Element? = nil) {
        self.view = view
        self.id = id
        if view.showsRustRows {
            guard let key = view.displayedPart(id: id)?.identity else { return nil }
            if view.attachmentLayers(id: id).isEmpty {
                #if os(macOS)
                return nil
                #else
                let visible = view.element(id: id)
                if visible == nil { view.surface.wakeForReading() }
                guard let item = visible ?? view.element(id: id) else { return nil }
                backing = LoomElementBacking(item, in: view)
                #endif
            } else { backing = nil }
            location = { [weak view, backing] in
                guard let part = view?.displayedPart(id: id), part.identity == key, backing?.isAttached != false else { return nil }
                return (part.frame, part.visible)
            }
        } else {
            guard let item = element ?? view.element(id: id) else { return nil }
            let source = LoomElementBacking(item, in: view)
            backing = source
            let path = sequence(first: item, next: \.parent).map { (ObjectIdentifier($0), $0.style.id, $0.key) }
            location = { [weak view, weak item] in
                guard let view, let item, source.isAttached else { return nil }
                var node: Element? = item, clip = CGRect.infinite
                for (identity, name, key) in path {
                    guard let part = node, ObjectIdentifier(part) == identity, part.style.id == name, part.key == key, view.placement(of: part).isActive else { return nil }
                    if part !== item, part.kind.isScroll || part.style.clip { clip = clip.intersection(view.renderedFrame(part)) }
                    node = part.parent
                }
                let frame = view.renderedFrame(item)
                guard node == nil, frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite, !frame.isEmpty else { return nil }
                return (frame, frame.intersection(clip))
            }
            guard isCurrent else { return nil }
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
        guard isCurrent else { return nil }
        if let backing, view?.showsRustRows != true { return backing.picture(scale: scale) }
        return view?.snapshot(id: id, scale: scale)
    }

    func hide() {
        guard reveal == nil, isCurrent, let view else { return }
        if let backing { return backing.hide() }
        let layers = view.attachmentLayers(id: id), key = "loom.elementBacking." + UUID().uuidString
        LoomLayerConceal.hide(layers, key: key)
        reveal = { LoomLayerConceal.show(layers, key: key) }
    }

    func restore() { reveal?(); reveal = nil; backing?.show() }
    deinit { restore() }
}

final class ChatListFolderLoomPointer: LoomPagePressPlugin {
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
    var scheduleHold: (Double, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    private var press: (event: PlatformInputEvent, point: CGPoint, candidate: Candidate, target: AnyHashable, tap: Int32?, hold: DispatchWorkItem?)?
    private var drag: (candidate: Candidate, session: Session)?
    private var consumed = false

    static func register() { _ = registration }

    private static let registration: Void = {
        LoomPlugins.register { _, document in
            document.meta["chatListFolderDrag"]?.isTruthy == true ? ChatListFolderLoomPointer() : nil
        }
    }()

    func wantsPress(_ view: LoomView, at point: CGPoint) -> Bool {
        candidate != nil && view.hitID(at: point) { $0.hasPrefix("avatar-") } != nil
    }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
        invalidate()
        consumed = false
        guard let event = event.platformEvent, event.clickCount == 1, event.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
              !view.isRevealActive, !view.isReordering, let candidate = candidate?(point), candidate.eligible(),
              candidate.avatar.visibleFrame?.contains(point) == true,
              let hit = view.pressHit(at: point) else { return false }
        press = (event, point, candidate, hit.identity, hit.target.style.onTap, nil)
        if let action = hit.target.style.onLongPress, let delay = LoomPointerPress.holdDelay(of: hit.target) {
            let hold = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view, self.press?.event === event else { return }
                self.validate(view)
                guard let press = self.press, let hit = view.pressHit(at: point), hit.identity == press.target,
                      hit.target.style.onLongPress == action, !hit.target.style.disabled else { return }
                (self.press, self.consumed) = (nil, true)
                view.dispatchLongPress(on: hit.target, directInput: true)
            }
            press?.hold = hold
            scheduleHold(delay, hold)
        }
        return true
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard !consumed else { return true }
        guard let press else { return false }
        if !LoomPressTravel.isStill(point, from: press.point) { press.hold?.cancel() }
        guard LoomPressTravel.reaches(point, from: press.point, threshold: 5) else { return true }
        validate(view)
        guard self.press != nil else { return true }
        (self.press, consumed) = (nil, true)
        if let session = press.candidate.begin(press.event, press.candidate) { drag = (press.candidate, session) }
        return true
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        if consumed { return true }
        guard let press else { return false }
        validate(view)
        guard self.press != nil else { return true }
        press.hold?.cancel()
        self.press = nil
        guard let action = press.tap, let hit = view.pressHit(at: point), hit.identity == press.target,
              hit.target.style.onTap == action, !hit.target.style.disabled else { return true }
        view.dispatchTap(on: hit.target, directInput: true)
        return true
    }

    func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
        if press != nil { (press, consumed) = (nil, true) }
        return false
    }

    func didRender(_ view: LoomView) { validate(view) }
    func didScroll(_ view: LoomView, _ scroll: Element) { validate(view) }
    var blocksScrollFastPath: Bool { press != nil || drag != nil }
    func detach(_ view: LoomView) { invalidate() }

    private func validate(_ view: LoomView) {
        let interrupted = view.window == nil || view.isRevealActive || view.isReordering
        if let press, interrupted || !press.candidate.eligible() || press.candidate.avatar.visibleFrame == nil {
            (self.press, consumed) = (nil, true)
        }
        if let drag, interrupted || !drag.session.isPresenting() || !drag.candidate.eligible() || drag.candidate.avatar.visibleFrame == nil {
            invalidate()
            consumed = true
        }
    }

    func invalidate() {
        press?.hold?.cancel()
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

    private weak var view: LoomView?
    private var entries: [String: Entry] = [:]

    init(view: LoomView) { self.view = view }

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
            let contents: [ChatListFolderLoomSurface] = visibleIds.compactMap { id in
                guard let surface = ChatListFolderLoomSurface(view: view, id: id), surface.refresh() else { return nil }
                return surface
            }
            guard contents.count == visibleIds.count else { continue }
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
    private weak var view: LoomView?
    private let scrollId: String

    init(view: LoomView, scrollId: String) {
        self.view = view
        self.scrollId = scrollId
    }

    var frame: CGRect {
        guard let view, !view.isReordering, !view.isRevealActive, let frame = view.pageRect(id: scrollId) else { return .zero }
        return frame.intersection(view.bounds).intersection(view.visibleRect)
    }

    private func step(at point: CGPoint, horizontal: Bool) -> (view: LoomView, scroll: Element, offset: CGFloat, next: CGFloat)? {
        guard let view, !view.isReordering, !view.isRevealActive, let scroll = view.element(id: scrollId), scroll.kind.isScroll else { return nil }
        let viewport = frame
        let position = horizontal ? point.x - viewport.minX : point.y - viewport.minY
        let length = horizontal ? viewport.width : viewport.height
        let offset = horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y
        let contentLength = horizontal ? scroll.contentSize.width : scroll.contentSize.height
        let next = chatListFolderDropScrollOffset(position: position, length: length, offset: offset, contentLength: contentLength)
        return (view, scroll, offset, next)
    }

    func wantsScroll(at point: CGPoint, horizontal: Bool) -> Bool {
        guard let step = step(at: point, horizontal: horizontal) else { return false }
        return step.next != step.offset
    }

    func scroll(at point: CGPoint, horizontal: Bool) -> Bool {
        guard let step = step(at: point, horizontal: horizontal), step.next != step.offset else { return false }
        if horizontal { step.view.scroll(step.scroll, byX: step.next - step.offset) }
        else { step.view.scroll(step.scroll, by: step.next - step.offset) }
        return true
    }
}

func chatListFolderDropScrollOffset(position: CGFloat, length: CGFloat, offset: CGFloat, contentLength: CGFloat) -> CGFloat {
    guard length > 0, position >= 0, position <= length, contentLength > length else { return offset }
    let edge = min(36, length / 3)
    let speed: CGFloat
    if position < edge { speed = -8 * (1 - position / edge) }
    else if position > length - edge { speed = 8 * (1 - (length - position) / edge) }
    else { speed = 0 }
    return min(max(0, offset + speed), contentLength - length)
}
