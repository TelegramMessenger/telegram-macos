import Foundation
import ChatCore
import LoomAppKit
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit

final class ChatInputSelectionProvider: ChatInputMorphPanel {
    private weak var interaction: ChatInteraction?
    private let screen: ChatInputPartScreen
    private let environment: LoomUIEnvironment
    private var selection: Value
    private var chatTheme: TelegramPresentationTheme
    private var size: NSSize = .zero
    private(set) var morphSlots: ChatInputGlassSlots?
    private var morphGlassHidden = false
    private let updates = MetaDisposable()

    private static func facts(_ state: ChatPresentationInterfaceState) -> Value? {
        guard let selection = state.selectionState else { return nil }
        return ["count": .int(selection.selectedIds.count), "report": .bool(state.reportMode != nil),
                "canDelete": .bool(state.canInvokeBasicActions.delete), "canForward": .bool(state.canInvokeBasicActions.forward),
                "peerKind": .string(state.selectionPeerKind)]
    }

    init?(chatInteraction: ChatInteraction, theme: TelegramPresentationTheme) {
        guard let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
              let screen = ChatInputPartScreen(.bundled(id: "chat.input.selection", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: .zero) else { return nil }
        (self.screen, self.environment) = (screen, environment)
        self.interaction = chatInteraction
        self.chatTheme = theme
        self.selection = Self.facts(chatInteraction.presentation) ?? .null
        screen.onEvent = { [weak self] name, args in
            if name == "partTap", let id = args.last?.asString { self?.perform(id) }
        }
        let changes = chatInteraction.presentationUpdates |> deliverOnMainQueue |> map { Self.facts($0.value) } |> distinctUntilChanged
        let coalesced = changes |> mapToSignal { value in
            Signal<Value?, NoError>.single(value) |> delay(0, queue: .mainQueue())
        }
        updates.set((coalesced |> distinctUntilChanged).start(next: { [weak self] value in
            guard let self, let value else { return }
            self.selection = value
            self.updateLayout(size: self.size, transition: .immediate)
        }))
        syncGlass()
    }

    deinit { updates.dispose() }

    func attach(to document: ChatInputDocumentHost, animated: Bool) {
        screen.attach(to: document, role: "selection", frame: NSRect(origin: .zero, size: size), animated: animated)
    }

    func detach(animated: Bool) {
        updates.dispose()
        screen.detach(fade: animated ? 0.2 : 0)
    }

    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {
        chatTheme = theme
        if let interaction, let value = Self.facts(interaction.presentation) { selection = value }
        syncGlass()
        updateLayout(size: size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        let frame = NSRect(origin: .zero, size: size)
        if screen.isAttached { screen.roleFrame = frame }
        guard size.width > 0, size.height > 0 else { return }
        let delete = TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).size
        let forward = TelegramThemeHooks.shared.image(.iconMessageActionPanelForward).size
        let plan = ChatInputRootPlanner.shared.resolve("selectionLayout", [
            selection, loomD(size.width), loomD(size.height), loomD(ChatInputMetrics.inputBottomInset),
            [loomD(delete.width), loomD(delete.height)], [loomD(forward.width), loomD(forward.height)],
            ChatInputButtonsLoomMotion.record(transition)
        ], document: nil, theme: screen.theme ?? environment.context.theme, cache: false)
        guard let value = plan["panel"], let text = ChatInputRootPlanner.rect(plan["text"]) else { return }
        morphSlots = ChatInputGlassSlots(attach: ChatInputRootPlanner.rect(plan["attach"]), text: text, voice: ChatInputRootPlanner.rect(plan["voice"]))
        inCATransaction(animated: transition.isAnimated) { screen.handle("update", [value]) }
    }

    private func deleteMorphRegion() -> ModalMorphRegion? {
        guard let presenter = screen.presenter,
              let element = presenter.view.element(id: presenter.prefix + "delete"), !element.style.hidden else { return nil }
        let rect = presenter.view.rect(of: element)
        guard rect.intersects(presenter.view.visibleRect) else { return nil }
        return ModalMorphRegion(view: presenter.view, rect: rect, onHold: { [weak screen] held in
            inCATransaction { screen?.handle("hold", [.bool(held)]) }
        })
    }

    private func perform(_ id: String) {
        guard let interaction else { return }
        let action = ChatInputRootPlanner.shared.resolve("selectionTap", [
            .string(id), selection, .bool(interaction.presentation.canInvokeBasicActions.forward)
        ], document: nil, cache: false)
        switch action["kind"]?.asString {
        case "delete": interaction.deleteSelectedMessages(morphRegion: { [weak self] in self?.deleteMorphRegion() })
        case "forward": interaction.forwardSelectedMessages()
        case "report": if let reason = interaction.presentation.reportMode, let ids = interaction.presentation.selectionState?.selectedIds, !ids.isEmpty { interaction.reportMessages(reason, Array(ids)) }
        case "cancel": interaction.update { $0.withoutSelectionState() }
        case "restriction": if let text = action["text"]?.asString { interaction.showRestrictionToast(text) }
        default: break
        }
    }

    private func syncGlass() {
        let tint = chatTheme.colors.background.withAlphaComponent(0.4)
        inCATransaction {
            screen.handle("glass", [["on": true, "hidden": .bool(morphGlassHidden), "tint": ChatInputRootGlassLoomHost.tintValue(tint),
                                     "appearance": .string(ChatInputRootGlassLoomHost.appearance(chatTheme))]])
        }
    }

    func setMorphGlassHidden(_ hidden: Bool) {
        morphGlassHidden = hidden
        syncGlass()
    }
}
