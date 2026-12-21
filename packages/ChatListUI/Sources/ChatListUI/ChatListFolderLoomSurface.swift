import AppKit
import LoomCore
import LoomUI

final class ChatListFolderLoomSurface {
    private struct Ancestor {
        weak var element: Element?
        let id: String
        let key: Value
    }

    private struct Backing {
        weak var element: Element?
        let layer: CALayer
    }

    private(set) weak var view: LoomView?
    private(set) var targetFrame: CGRect = .zero
    private weak var element: Element?
    private let layer: CALayer?
    private let backings: [Backing]
    private let ancestry: [Ancestor]
    private let hiddenKey = "chatFolderDragHidden." + UUID().uuidString
    private var hidden = false

    init?(view: LoomView, element: Element) {
        let layer = element.renderObject as? CALayer
        self.view = view
        self.element = element
        self.layer = layer
        var backings: [Backing] = []
        func collect(_ element: Element) {
            if let layer = element.renderObject as? CALayer {
                backings.append(Backing(element: element, layer: layer))
            } else {
                for child in element.children where element.hostsChosenAlternative(child) && !child.style.hidden { collect(child) }
            }
        }
        collect(element)
        self.backings = backings
        var ancestry: [Ancestor] = []
        var current: Element? = element
        while let ancestor = current {
            ancestry.append(Ancestor(element: ancestor, id: ancestor.style.id, key: ancestor.key))
            current = ancestor.parent
        }
        self.ancestry = ancestry
        guard isCurrent else { return nil }
    }

    var isCurrent: Bool {
        guard let view, let element, element.renderObject === layer,
              ancestry.last?.element === view.runtime.root else { return false }
        var current: Element? = element
        for ancestor in ancestry {
            guard let node = current, node === ancestor.element, node.style.id == ancestor.id, node.key == ancestor.key,
                  !node.style.hidden, node.style.opacity > 0,
                  node.parent?.hostsChosenAlternative(node) != false,
                  node.parent.map({ parent in parent.children.contains(where: { $0 === node }) }) != false else { return false }
            current = node.parent
        }
        for backing in backings {
            guard let content = backing.element, content.renderObject === backing.layer, content.rendered else { return false }
            var ancestor: Element? = content
            while let node = ancestor, node !== element { ancestor = node.parent }
            guard ancestor === element else { return false }
            var parent: CALayer? = backing.layer
            while let node = parent, node !== view.contentLayer { parent = node.superlayer }
            guard parent === view.contentLayer else { return false }
        }
        return !backings.isEmpty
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

    func snapshot(scale: CGFloat? = nil) -> CGImage? {
        guard let view, let frame else { return nil }
        let bounds = layer?.bounds ?? CGRect(origin: .zero, size: frame.size)
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? backings.first?.layer.contentsScale ?? 1)
        let width = ceil(bounds.width * scale), height = ceil(bounds.height * scale)
        guard scale.isFinite, scale > 0, width.isFinite, height.isFinite, width > 0, height > 0,
              width <= 8192, height <= 8192, width * height <= 16_777_216,
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        if let layer {
            if layer.contentsAreFlipped() || layer.isGeometryFlipped || layer.superlayer?.contentsAreFlipped() == true {
                context.translateBy(x: 0, y: bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            layer.render(in: context)
        } else {
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
            for backing in backings {
                guard let element = backing.element else { return nil }
                let child = view.renderedFrame(element).offsetBy(dx: -frame.minX, dy: -frame.minY)
                context.saveGState()
                context.translateBy(x: child.minX - backing.layer.bounds.minX, y: child.minY - backing.layer.bounds.minY)
                backing.layer.render(in: context)
                context.restoreGState()
            }
        }
        return context.makeImage()
    }

    func hide() {
        guard !hidden, isCurrent else { return }
        LoomLayerConceal.hide(backings.map(\.layer), key: hiddenKey)
        hidden = true
    }

    func restore() {
        guard hidden else { return }
        LoomLayerConceal.show(backings.map(\.layer), key: hiddenKey)
        hidden = false
    }

    deinit {
        restore()
    }
}

final class ChatListFolderLoomPointer: LoomViewPlugin {
    struct Candidate {
        let avatar: ChatListFolderLoomSurface
        let decorations: [ChatListFolderLoomSurface]
        let eligible: () -> Bool
        let begin: (NSEvent, Candidate) -> Session?
    }

    struct Session {
        let cancel: () -> Void
        let isPresenting: () -> Bool
    }

    private struct Press {
        let event: NSEvent
        let point: CGPoint
        let candidate: Candidate
        let action: Int32?
        weak var target: Element?
        let targetSurface: ChatListFolderLoomSurface
    }

    var candidate: ((CGPoint) -> Candidate?)?
    private var press: Press?
    private var active: Candidate?
    private var session: Session?
    private var consumed = false

    static func register() {
        _ = registration
    }

    private static let registration: Void = {
        LoomPlugins.register { _, document in
            document.meta["chatListFolderDrag"]?.isTruthy == true ? ChatListFolderLoomPointer() : nil
        }
    }()

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        invalidate()
        consumed = false
        guard event.clickCount == 1, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              !view.isRevealActive, !view.isReordering, let candidate = candidate?(point), candidate.eligible(),
              candidate.avatar.visibleFrame?.contains(point) == true,
              let target = view.interactiveElement(at: point), let targetSurface = ChatListFolderLoomSurface(view: view, element: target) else { return false }
        press = Press(event: event, point: point, candidate: candidate, action: target.style.onTap, target: target, targetSurface: targetSurface)
        return true
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard !consumed else { return true }
        guard let press else { return false }
        guard hypot(point.x - press.point.x, point.y - press.point.y) >= 5 else { return true }
        self.press = nil
        consumed = true
        guard press.candidate.eligible(), press.candidate.avatar.visibleFrame != nil, !view.isRevealActive, !view.isReordering else { return true }
        active = press.candidate
        session = press.candidate.begin(press.event, press.candidate)
        if session == nil { active = nil }
        return true
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        if consumed { return true }
        guard let press else { return false }
        self.press = nil
        guard !view.isRevealActive, !view.isReordering, press.candidate.eligible(), press.candidate.avatar.visibleFrame != nil,
              press.targetSurface.isCurrent, let target = press.target, let action = press.action,
              target.style.onTap == action, view.interactiveElement(at: point) === target else { return true }
        view.runtime.perform(action: action, on: target, directInput: true)
        return true
    }

    func scrollWheel(_ _: LoomView, at _: CGPoint, event _: NSEvent) -> Bool {
        if press != nil {
            press = nil
            consumed = true
        }
        return false
    }

    func didRender(_ view: LoomView) { validate(view) }
    func didScroll(_ view: LoomView, _ scroll: Element) { validate(view) }
    var blocksScrollFastPath: Bool { press != nil || active != nil }
    func transform(for element: Element) -> CATransform3D? { nil }
    func detach(_ view: LoomView) { invalidate() }

    private func validate(_ view: LoomView) {
        if let press, !press.candidate.eligible() || press.candidate.avatar.visibleFrame == nil || !press.targetSurface.isCurrent || view.isRevealActive || view.isReordering {
            self.press = nil
            consumed = true
        }
        if let active, session?.isPresenting() != true || !active.eligible() || active.avatar.visibleFrame == nil || view.window == nil || view.isRevealActive || view.isReordering {
            invalidate()
            consumed = true
        }
    }

    func invalidate() {
        press = nil
        active = nil
        let cancel = session?.cancel
        session = nil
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
        var retained = Set<String>()
        for (id, ids) in targets {
            guard let element = view.element(id: id) else { continue }
            let visibleIds = ids.lazy.filter { !$0.isEmpty }
            if let entry = entries[id], entry.contentIds == ids, entry.row.refresh(element),
               zip(visibleIds, entry.contents).allSatisfy({ contentId, content in
                   guard let element = view.element(id: contentId) else { return false }
                   return content.refresh(element)
               }) {
                retained.insert(id)
                continue
            }
            entries[id] = nil
            guard let row = ChatListFolderLoomSurface(view: view, element: element), row.refresh(element) else { continue }
            let contents: [ChatListFolderLoomSurface] = visibleIds.compactMap { id in
                guard let element = view.element(id: id), let surface = ChatListFolderLoomSurface(view: view, element: element), surface.refresh(element) else { return nil }
                return surface
            }
            guard contents.count == visibleIds.count else { continue }
            entries[id] = Entry(row: row, contents: contents, contentIds: ids)
            retained.insert(id)
        }
        for id in Array(entries.keys) where !retained.contains(id) { entries[id] = nil }
    }

    func row(_ id: String) -> ChatListFolderLoomSurface? { entries[id]?.row }
    func contents(_ id: String) -> [ChatListFolderLoomSurface]? { entries[id]?.contents }
    func id(for row: ChatListFolderLoomSurface) -> String? { entries.first(where: { $0.value.row === row })?.key }

    func appearance(_ id: String, make: (String, () -> [CGImage?]) -> ChatListFolderDropAppearance?) -> ChatListFolderDropAppearance? {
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
