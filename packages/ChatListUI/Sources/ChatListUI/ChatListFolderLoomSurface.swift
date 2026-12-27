import PlatformServices; import Foundation; import LoomCore
import InputDataUI
import LoomUI

final class ChatListFolderLoomSurface {
    private struct Ancestor {
        weak var element: Element?
        let id: String
        let key: Value
    }

    private(set) weak var view: LoomView?
    private(set) var targetFrame: CGRect = .zero
    fileprivate private(set) weak var element: Element?
    private let backing: LoomElementBacking
    private let ancestry: [Ancestor]

    init?(view: LoomView, element: Element) {
        self.view = view
        self.element = element
        backing = LoomElementBacking(element, in: view)
        ancestry = sequence(first: element, next: \.parent).map {
            Ancestor(element: $0, id: $0.style.id, key: $0.key)
        }
        guard isCurrent else { return nil }
    }

    var isCurrent: Bool {
        guard let view, let element, backing.isAttached,
              ancestry.last?.element === view.runtime.root else { return false }
        var current: Element? = element
        for ancestor in ancestry {
            guard let node = current, node === ancestor.element, node.style.id == ancestor.id, node.key == ancestor.key,
                  !node.style.hidden, node.style.opacity > 0,
                  node.parent?.hostsChosenAlternative(node) != false,
                  node.parent.map({ parent in parent.children.contains(where: { $0 === node }) }) != false else { return false }
            current = node.parent
        }
        return true
    }

    var frame: CGRect? {
        guard isCurrent, let view, let element else { return nil }
        let frame = view.renderedFrame(element)
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite, !frame.isEmpty else { return nil }
        return frame
    }

    var visibleFrame: CGRect? {
        frame.flatMap(clippedFrame)
    }

    private func clippedFrame(_ frame: CGRect) -> CGRect? {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
        var visible = frame.intersection(view.bounds).intersection(view.visibleRect)
        for ancestor in ancestry.dropFirst() {
            if let element = ancestor.element, element.kind.isScroll || element.style.clip {
                visible = visible.intersection(view.renderedFrame(element))
            }
        }
        return visible.isNull || visible.isEmpty ? nil : visible
    }

    var screenFrame: CGRect? {
        guard let frame, clippedFrame(frame) != nil, let view, let window = view.window, window.isVisible else { return nil }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    fileprivate func refresh(_ element: Element) -> Bool {
        guard self.element === element, let frame, clippedFrame(frame) != nil else { return false }
        targetFrame = frame
        return true
    }

    func snapshot(scale: CGFloat? = nil) -> LoomPixelImage? { frame.flatMap { _ in backing.picture(scale: scale) } }
    func hide() { if isCurrent { backing.hide() } }
    func restore() { backing.show() }
}

final class ChatListFolderLoomPointer: LoomViewPlugin {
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
    private var press: (event: PlatformInputEvent, point: CGPoint, candidate: Candidate, target: ChatListFolderLoomSurface, tap: Int32?, hold: DispatchWorkItem?)?
    private var drag: (candidate: Candidate, session: Session)?
    private var consumed = false

    static func register() { _ = registration }

    private static let registration: Void = {
        LoomPlugins.register { _, document in
            document.meta["chatListFolderDrag"]?.isTruthy == true ? ChatListFolderLoomPointer() : nil
        }
    }()

    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
        invalidate()
        consumed = false
        guard let event = event.platformEvent, event.clickCount == 1, event.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
              !view.isRevealActive, !view.isReordering, let candidate = candidate?(point), candidate.eligible(),
              candidate.avatar.visibleFrame?.contains(point) == true,
              let target = view.interactiveElement(at: point),
              let targetSurface = ChatListFolderLoomSurface(view: view, element: target) else { return false }
        press = (event, point, candidate, targetSurface, target.style.onTap, nil)
        if let action = target.style.onLongPress, let delay = LoomPointerPress.holdDelay(of: target) {
            let hold = DispatchWorkItem { [weak self, weak view, weak targetSurface] in
                guard let self, let view, let targetSurface, self.press?.target === targetSurface else { return }
                self.validate(view)
                guard self.press != nil, let target = targetSurface.element, target.style.onLongPress == action, !target.style.disabled else { return }
                (self.press, self.consumed) = (nil, true)
                view.runtime.perform(action: action, on: target, directInput: true)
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
        self.press = nil
        guard let target = press.target.element, let action = press.tap,
              target.style.onTap == action, view.interactiveElement(at: point) === target else { return true }
        view.runtime.perform(action: action, on: target, directInput: true)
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
        if let press, interrupted || !press.candidate.eligible() || press.candidate.avatar.visibleFrame == nil || !press.target.isCurrent {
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

    private weak var view: LoomView?
    private var entries: [String: Entry] = [:]

    init(view: LoomView) { self.view = view }

    func update(_ targets: [(String, [String])]) {
        guard let view else { clear(); return }
        var updated: [String: Entry] = [:]
        updated.reserveCapacity(targets.count)
        for (id, ids) in targets {
            guard let element = view.element(id: id) else { continue }
            let visibleIds = ids.lazy.filter { !$0.isEmpty }
            if let entry = entries[id], entry.contentIds == ids, entry.row.refresh(element),
               zip(visibleIds, entry.contents).allSatisfy({ contentId, content in
                   guard let element = view.element(id: contentId) else { return false }
                   return content.refresh(element)
               }) {
                updated[id] = entry
                continue
            }
            guard let row = ChatListFolderLoomSurface(view: view, element: element), row.refresh(element) else { continue }
            let contents: [ChatListFolderLoomSurface] = visibleIds.compactMap { id in
                guard let element = view.element(id: id), let surface = ChatListFolderLoomSurface(view: view, element: element), surface.refresh(element) else { return nil }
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
        guard let view, !view.isReordering, !view.isRevealActive, let scroll = view.element(id: scrollId) else { return .zero }
        return view.renderedFrame(scroll).intersection(view.bounds).intersection(view.visibleRect)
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
