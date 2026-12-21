import Cocoa
import LoomCore
import LoomUI

enum ChatScreenSlot: String, CaseIterable {
    case history
    case chrome
    case monoforum
    case input
    case header
    case overlay

    var media: String {
        "screen:" + rawValue
    }
}

final class ChatScreenSlots {
    private typealias Member = (id: String, control: LoomSplitSlot, order: Int)
    private let chromeControl: LoomDocumentModalView.HostedControl?
    private var attachedThrough = 0
    private weak var rootView: LoomView?
    private var members: [ChatScreenSlot: [Member]] = [:]
    private var mounted = 0
    private var published: Value = .null
    private(set) var viewportFrame = NSRect.zero
    var viewportOrigin: NSPoint { viewportFrame.origin }
    var viewportSize: NSSize { viewportFrame.size }

    init(chrome: LoomView?) {
        chromeControl = chrome.map { LoomDocumentModalView.HostedControl(view: $0) }
    }

    func control(named name: String) -> LoomNativeControl? {
        if name == ChatScreenSlot.chrome.media { return chromeControl }
        return members.values.lazy.flatMap { $0 }.first { $0.id == name }?.control
    }

    func controls(in slot: ChatScreenSlot) -> [LoomNativeControl] {
        if slot == .chrome { return chromeControl.map { [$0] } ?? [] }
        guard let rootView, let list = members[slot] else { return [] }
        return list.compactMap { $0.control.view.superview === rootView ? $0.control : nil }
    }

    func contains(_ id: ObjectIdentifier) -> Bool {
        if let chrome = chromeControl?.view, ObjectIdentifier(chrome) == id { return true }
        guard let rootView else { return false }
        return members.values.contains { list in
            list.contains { ObjectIdentifier($0.control.view) == id && $0.control.view.superview === rootView }
        }
    }

    func mountHistoryAccessory(_ control: LoomSplitSlot, above anchor: ObjectIdentifier) {
        insert(control, slot: .history, positioned: .above, relativeTo: anchor)
    }

    func mount(_ control: LoomSplitSlot, slot: ChatScreenSlot, positioned place: NSWindow.OrderingMode = .above, relativeTo other: ObjectIdentifier? = nil) {
        let child = control.view
        guard let rootView, child.superview !== rootView, slot != .chrome else { return }
        if slot == .history, let model = child.enclosingChatHistoryModel, child === model.container {
            model.projectedViewportFrame = viewportFrame
        }
        child.setFrameOrigin(frameInRoot(child.frame).origin)
        insert(control, slot: slot, positioned: place, relativeTo: other)
        child.nextResponder = rootView
    }

    func mountHeader(_ control: LoomSplitSlot, frame: NSRect) {
        guard let rootView, control.view.superview !== rootView else { return }
        control.view.frame = frame
        insert(control, slot: .header, positioned: .above, relativeTo: nil)
        control.view.nextResponder = rootView
    }

    private func insert(_ control: LoomSplitSlot, slot: ChatScreenSlot, positioned place: NSWindow.OrderingMode, relativeTo other: ObjectIdentifier?) {
        prune()
        for key in members.keys {
            members[key]?.removeAll { $0.control.view === control.view }
        }
        mounted += 1
        let member: Member = ("\(slot.media):\(mounted)", control, mounted)
        var list = members[slot] ?? []
        if let other, let index = list.firstIndex(where: { ObjectIdentifier($0.control.view) == other }) {
            list.insert(member, at: place == .below ? index : index + 1)
        } else {
            list.append(member)
        }
        members[slot] = list
        sync()
    }

    private func prune() {
        for key in members.keys {
            members[key]?.removeAll { $0.order <= attachedThrough && $0.control.view.superview == nil }
        }
    }

    private func sync() {
        var record = LoomRecord()
        for slot in ChatScreenSlot.allCases where slot != .chrome {
            record[slot.rawValue] = .list((members[slot] ?? []).map { .string($0.id) })
        }
        let value = Value.record(record)
        guard value != published else { return }
        published = value
        if let rootView {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            _ = rootView.handle("slots", [value])
            rootView.updateNow()
            CATransaction.commit()
        }
        attachedThrough = mounted
    }

    func headerContentFrame(of id: ObjectIdentifier) -> NSRect? {
        guard let child = members[.header]?.first(where: { ObjectIdentifier($0.control.view) == id })?.control.view else { return nil }
        return child.frame.offsetBy(dx: -viewportOrigin.x, dy: -viewportOrigin.y)
    }

    func frameInRoot(_ frame: NSRect) -> NSRect {
        frame.offsetBy(dx: viewportOrigin.x, dy: viewportOrigin.y)
    }

    func ensure(in loom: LoomView, rect: NSRect) {
        rootView = loom
        loom.nativesFollowPaintOrder = true
        if members.values.contains(where: { $0.contains { $0.order <= attachedThrough && $0.control.view.superview == nil } }) {
            prune()
            sync()
        }
        let offset = CGPoint(x: rect.minX - viewportOrigin.x, y: rect.minY - viewportOrigin.y)
        viewportFrame = rect
        for (slot, list) in members {
            for member in list where member.control.view.superview === loom {
                let view = member.control.view
                if slot == .history, let model = view.enclosingChatHistoryModel, view === model.container {
                    model.projectedViewportFrame = rect
                }
                if offset != .zero {
                    view.setFrameOrigin(NSPoint(x: view.frame.minX + offset.x, y: view.frame.minY + offset.y))
                }
                if slot != .header, slot != .monoforum, view.nextResponder !== loom {
                    view.nextResponder = loom
                }
            }
        }
        if let chrome = chromeControl?.view as? LoomView {
            chrome.bypassesLoomParentResponder = false
            if chrome.superview !== loom {
                loom.addSubview(chrome)
            }
            if chrome.frame != rect {
                chrome.frame = rect
            }
        }
    }

    var accessibleControls: [LoomNativeControl] {
        ChatScreenSlot.allCases.flatMap { slot -> [LoomNativeControl] in
            let direct = controls(in: slot)
            guard slot == .history else { return direct }
            return direct.filter { $0.view.enclosingChatHistoryModel?.isViewportAccessory($0.view) != true }
        }
    }
}
