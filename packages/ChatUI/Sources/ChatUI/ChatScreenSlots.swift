import Foundation
import PlatformServices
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

enum ChatScreenPlacement: String {
    case fill
    case topics
    case selector
}

final class ChatScreenSlots {
    private struct Member {
        let id: String
        let control: LoomNativeControl
        let order: Int
        let placement: ChatScreenPlacement?
        let enters: Bool

        var value: Value {
            ["id": .string(id), "kind": placement.map { .string($0.rawValue) } ?? .null, "enters": .bool(enters)]
        }
    }

    private let chromeControl: LoomDocumentModalView.HostedControl?
    private var attachedThrough = 0
    private weak var rootView: LoomView?
    private var members: [ChatScreenSlot: [Member]] = [:]
    private var mounted = 0
    private var published: Value = .null
    var viewportFrame: NSRect { NSRect(origin: .zero, size: rootView?.frame.size ?? .zero) }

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
        insert(control, slot: .history, relativeTo: anchor)
    }

    func mount(_ control: LoomNativeControl, slot: ChatScreenSlot, placement: ChatScreenPlacement? = nil, enters: Bool = false,
               below: Bool = false, relativeTo other: ObjectIdentifier? = nil) {
        guard let rootView, control.view.superview !== rootView, slot != .chrome else { return }
        insert(control, slot: slot, placement: placement, enters: enters, below: below, relativeTo: other)
        control.view.nextResponder = rootView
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

    private func insert(_ control: LoomNativeControl, slot: ChatScreenSlot, placement: ChatScreenPlacement? = nil, enters: Bool = false,
                        below: Bool = false, relativeTo other: ObjectIdentifier?) {
        prune()
        forget(control)
        mounted += 1
        let member = Member(id: "\(slot.media):\(mounted)", control: control, order: mounted, placement: placement, enters: enters)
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
        for slot in ChatScreenSlot.allCases where slot != .chrome {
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
        for (slot, list) in members where slot != .header && slot != .monoforum {
            for member in list where member.control.view.superview === loom && member.control.view.nextResponder !== loom {
                member.control.view.nextResponder = loom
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
