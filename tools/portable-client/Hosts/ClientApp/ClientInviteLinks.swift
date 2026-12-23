import Foundation
import LoomCore

extension ClientPages {
    func openInviteLinks(_ state: [String: Value]) {
        if let screen = make("invite.links", state, extend: { [weak self] in self?.connectInvite($0) }) {
            push("invite.links", screen)
        }
    }

    func showInviteModal(_ id: String, _ state: [String: Value], event: String, origin: Screen?) {
        guard id == "invite.details" || id == "invite.edit" else { return unavailable() }
        let button = id == "invite.edit" ? "EditInvitation.OK.Create" : "ExportedInvitation.Done"
        let made = make(id, state, extend: { [weak self] in self?.connectInvite($0) })
        guard let made else { return }
        show(made, button: button, size: CGSize(width: 340, height: 350), isAbove: true) { result in
            if !event.isEmpty { _ = origin?.send(event, [result]) }
        }
    }

    func forwardInviteModal(_ id: String, _ state: [String: Value], tag: String) {
        guard id == "invite.edit" else { return unavailable() }
        let made = make(id, state, extend: { [weak self] in self?.connectInvite($0) })
        guard let made else { return }
        replaceModal(made, button: "EditInvitation.OK.Create", size: CGSize(width: 340, height: 350), tag: tag)
    }

    func connectInvite(_ libraries: LoomLibraries) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func values(_ arguments: [Value], _ index: Int) -> [String: Value] {
            arguments.indices.contains(index) ? arguments[index].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] : [:]
        }
        for name in ["ui.open", "ui.push"] {
            libraries.implementAction(name) { [weak self] arguments, _ in
                let target = text(arguments, 0)
                if target == "invite.links" { self?.openInviteLinks(values(arguments, 1)) }
                else { self?.open(target, values(arguments, 1)) }
            }
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            let target = text(arguments, 0)
            if target == "invite.details" || target == "invite.edit" {
                self?.showInviteModal(target, values(arguments, 1), event: text(arguments, 2), origin: call.origin as? Screen)
            } else {
                self?.unavailable()
            }
        }
        libraries.implementAction("ui.forward") { [weak self] arguments, _ in
            self?.forwardInviteModal(text(arguments, 0), values(arguments, 1), tag: text(arguments, 2))
        }
        libraries.implementAction("ui.share") { [weak self] _, _ in self?.unavailable() }
        libraries.implementAction("ui.success") { _, _ in }
        libraries.implementAction("ui.pickDate") { [weak self] arguments, call in
            let event = text(arguments, 0)
            let now = Int(Date().timeIntervalSince1970)
            let raw = arguments.indices.contains(1) ? (arguments[1].asDouble.map { Int($0) } ?? arguments[1].asInt) : nil
            let initial = raw ?? (now + 604_800)
            let state: [String: Value] = ["initialDate": .int(initial), "now": .int(now), "onlyFuture": true]
            self?.pickInviteDate(state) { value in
                if !event.isEmpty, value != .null { call.send(event, [value]) }
            }
        }
        libraries.implementAction("ui.pickNumber") { [weak self] arguments, call in
            let event = text(arguments, 0)
            let current = arguments.indices.contains(1) ? arguments[1].asInt : nil
            let title = text(arguments, 2)
            let placeholder = text(arguments, 3)
            let doneTitle = text(arguments, 4)
            let state: [String: Value] = [
                "promptTitle": .string(title), "placeholder": .string(placeholder),
                "text": .string(current.map(String.init) ?? ""), "allowEmpty": true, "limit": .int(10),
            ]
            self?.prompt(state, button: doneTitle.isEmpty ? "Modal.Save" : doneTitle) { value in
                guard !event.isEmpty, let raw = value.asString else { return }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    call.send(event, [.null])
                } else if let number = Int(trimmed), number >= 1 {
                    call.send(event, [.int(number)])
                }
            }
        }
    }

    private func pickInviteDate(_ state: [String: Value], _ done: @escaping (Value) -> Void) {
        let screen = make("calendar.picker", state, background: "card") { [weak self] libraries in
            libraries.implementAction("navigate.back") { _, _ in self?.closeModal() }
        }
        if let screen { show(screen, size: CGSize(width: 300, height: 300), isAbove: true, done) }
    }
}
