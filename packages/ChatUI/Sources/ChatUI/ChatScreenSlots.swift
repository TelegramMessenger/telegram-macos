import Foundation
import PlatformServices
import LoomCore
import LoomUI

enum ChatScreenSlot: String, CaseIterable {
    case history
    case input
    case header
    case overlay

    var media: String {
        "screen:" + rawValue
    }
}

enum ChatScreenPlacement: String {
    case fill
    case plugin
    case selector
}

final class ChatScreenSlots {
    private struct Member {
        let id: String
        let control: LoomNativeControl
        let order: Int
        let placement: ChatScreenPlacement?
        var silent: Bool

        var value: Value {
            ["id": .string(id), "kind": placement.map { .string($0.rawValue) } ?? .null, "silent": .bool(silent)]
        }
    }

    private var attachedThrough = 0
    private weak var rootView: LoomView?
    private var members: [ChatScreenSlot: [Member]] = [:]
    private var mounted = 0
    private var published: Value = .null
    var viewportFrame: NSRect { NSRect(origin: .zero, size: rootView?.frame.size ?? .zero) }

    func control(named name: String) -> LoomNativeControl? {
        members.values.lazy.flatMap { $0 }.first { $0.id == name }?.control
    }

    func contains(_ id: ObjectIdentifier) -> Bool {
        guard let rootView else { return false }
        return members.values.contains { list in
            list.contains { ObjectIdentifier($0.control.view) == id && $0.control.view.superview === rootView }
        }
    }

    func mountHistoryAccessory(_ control: LoomSplitSlot, above anchor: ObjectIdentifier) {
        insert(control, slot: .history, silent: true, relativeTo: anchor)
    }

    func silence(_ control: LoomNativeControl, _ silent: Bool) {
        for (slot, list) in members {
            for index in list.indices where list[index].control.view === control.view { members[slot]?[index].silent = silent }
        }
        sync()
    }

    func covers(_ point: CGPoint) -> Bool {
        let sunk = Set((members[.history] ?? []).map { ObjectIdentifier($0.control.view) })
        return rootView?.subviews.contains { view in
            (view is LoomView || contains(ObjectIdentifier(view))) && !sunk.contains(ObjectIdentifier(view)) && view.hitTest(point) != nil
        } == true
    }

    func mount(_ control: LoomNativeControl, slot: ChatScreenSlot, placement: ChatScreenPlacement? = nil,
               below: Bool = false, relativeTo other: ObjectIdentifier? = nil) {
        guard let rootView, control.view.superview !== rootView else { return }
        insert(control, slot: slot, placement: placement, below: below, relativeTo: other)
        control.view.nextResponder = rootView
    }

    func show(_ control: LoomNativeControl?, slot: ChatScreenSlot, as placement: ChatScreenPlacement) {
        if let previous = members[slot]?.first(where: { $0.placement == placement }) { unmount(previous.control, animated: control == nil) }
        if let control { mount(control, slot: slot, placement: placement) }
    }

    func unmount(_ control: LoomNativeControl, animated: Bool) {
        if !animated { control.view.removeFromSuperview() }
        forget(control)
        sync()
    }

    private func forget(_ control: LoomNativeControl) {
        for key in members.keys {
            members[key]?.removeAll { $0.control.view === control.view }
        }
    }

    private func insert(_ control: LoomNativeControl, slot: ChatScreenSlot, placement: ChatScreenPlacement? = nil,
                        below: Bool = false, silent: Bool = false, relativeTo other: ObjectIdentifier?) {
        prune()
        forget(control)
        mounted += 1
        if slot == .history {
            control.view.wantsLayer = true
            control.view.layer?.zPosition = -1
        }
        let member = Member(id: "\(slot.media):\(mounted)", control: control, order: mounted, placement: placement, silent: silent)
        var list = members[slot] ?? []
        if let other, let index = list.firstIndex(where: { ObjectIdentifier($0.control.view) == other }) {
            list.insert(member, at: below ? index : index + 1)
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
        for slot in ChatScreenSlot.allCases {
            record[slot.rawValue] = .list((members[slot] ?? []).map(\.value))
        }
        let value = Value.record(record)
        guard value != published else { return }
        published = value
        if let rootView {
            Platform.current.compositor.batch(animated: false) {
                _ = rootView.handle("slots", [value])
                rootView.updateNow()
            }
        }
        attachedThrough = mounted
    }

    func ensure(in loom: LoomView) {
        rootView = loom
        loom.nativesFollowPaintOrder = true
        if members.values.contains(where: { $0.contains { $0.order <= attachedThrough && $0.control.view.superview == nil } }) {
            prune()
            sync()
        }
        for (slot, list) in members where slot != .header {
            for member in list where member.control.view.superview === loom && member.control.view.nextResponder !== loom {
                member.control.view.nextResponder = loom
            }
        }
    }
}
