import InAppSettings
import InputView
import Foundation; import InputTextView
import InputDataUI
import PlatformServices
import LoomApp
import LoomCore
import Strings
import LoomNavigation; import TelegramTheme
import TelegramCore
import ChatModeTypes

private enum ChatWindowInputPresentation {
    enum Route: String, CaseIterable {
        case historyWindow, historyUp, historyScroll, replyStep, replyCandidate, replyResult
        case deleteSelection, tabFocus, searchFocus, swipeWindow, swipeProbe, swipeRow
    }

    enum Choice: String {
        case reject, invoke, propagate, tryEdit, scroll, cancelReply, openSearch, focusSearch, validateReply

        var keyResult: KeyHandlerResult {
            switch self {
            case .invoke, .tryEdit, .scroll, .cancelReply: return .invoked
            case .propagate: return .invokeNext
            default: return .rejected
            }
        }
    }

    private static let document = try? LoomScreenSource.bundled(id: "chat.window-input", bundle: .module).bundledDocument()
    private static let tables: [Route: [Choice]] = {
        guard case let .record(routes)? = document?.state.first(where: { $0.name == "routes" })?.initial else { return [:] }
        return Dictionary(uniqueKeysWithValues: Route.allCases.compactMap { route in
            guard let values = routes[route.rawValue]?.asList else { return nil }
            let choices = values.compactMap { $0.asString.flatMap(Choice.init(rawValue:)) }
            guard choices.count == values.count else { return nil }
            return (route, choices)
        })
    }()

    private static let swipeWidthLog = document?.state.first(where: { $0.name == "maximumSwipeWidth" })?.initial.asFiniteDouble.map { log2($0) }
    private static let swipeRuntime = document.map { Rules(document: $0, trust: .app) }

    static func swipeDelta(_ incoming: CGFloat, width: CGFloat) -> CGFloat? {
        guard let runtime = swipeRuntime, let swipeWidthLog else { return nil }
        let incoming = Double(incoming)
        let width = Double(width)
        runtime.set("swipeTranslation", .null)
        guard runtime.handle("translateSwipe", [.double(incoming), .double(width), .double(log2(abs(incoming) + 1)), .double(log2(width)), .double(swipeWidthLog)]),
              let translated = runtime.value(of: "swipeTranslation")?.asDouble else { return nil }
        return CGFloat(translated)
    }

    static func choose(_ route: Route, _ facts: Bool...) -> Choice {
        let index = facts.enumerated().reduce(0) { $1.element ? $0 | (1 << $1.offset) : $0 }
        guard let choices = tables[route], choices.indices.contains(index) else { return .reject }
        return choices[index]
    }
}

extension ChatController {
    private var acceptsHistoryKeys: Bool { ChatWindowInputPresentation.choose(.historyWindow, window != nil, isTextFocusOutsideInput) == .invoke }

    private func scrollHistory(_ scroll: (ChatHistoryViewport) -> Void) -> KeyHandlerResult {
        let choice = ChatWindowInputPresentation.choose(.historyScroll, acceptsHistoryKeys, chatInteraction.presentation.effectiveInput.inputText.isEmpty)
        guard choice == .scroll else { return choice.keyResult }
        scroll(genericView.history)
        return .invoked
    }

    func editOrScrollHistory(command: Bool) -> KeyHandlerResult {
        let presentation = chatInteraction.presentation
        let choice = ChatWindowInputPresentation.choose(.historyUp, acceptsHistoryKeys, command, isComposerEmpty, presentation.state == .normal, presentation.interfaceState.replyMessageId != nil)
        if choice == .tryEdit, historyView?.originalView?.laterId == nil {
            for row in historyMessages() {
                let messages = row.messages
                let candidate = messages.count > 1 ? messages.first { !$0.text.isEmpty } ?? messages.first : row.message
                guard let candidate, canEditMessage(candidate, chatInteraction: chatInteraction, context: context) else { continue }
                chatInteraction.beginEditingMessage(candidate)
                return choice.keyResult
            }
        }
        if choice == .scroll || choice == .tryEdit { genericView.history.scrollUp() }
        return choice.keyResult
    }

    private func stepReply(up: Bool, selecting: Bool) -> KeyHandlerResult {
        let state = chatInteraction.presentation.interfaceState, reply = state.replyMessage
        guard ChatWindowInputPresentation.choose(.replyStep, acceptsHistoryKeys, state.editState != nil, isComposerEmpty, LoomSystem.current == .mac, selecting) == .invoke else { return .rejected }

        var found = false
        self.genericView.history.enumerateItems(reversed: !up, with: { item in
            guard let item = item as? ChatHistoryMessageRow, let message = item.message,
                  canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatLocation, mode: self.chatInteraction.mode),
                  ChatWindowInputPresentation.choose(.replyCandidate, up, reply != nil, reply.map { message.id < $0.id } ?? false, reply.map { message.id > $0.id } ?? false) == .invoke else { return true }
            found = true
            self.chatInteraction.setupReplyMessage(message, EngineMessageReplySubject(messageId: message.id, quote: nil, innerSubject: nil))
            self.genericView.history.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0))
            return false
        })
        let result = ChatWindowInputPresentation.choose(.replyResult, found, reply != nil, up, historyState.isDownOfHistory, LoomSystem.current == .mac)
        if result == .cancelReply { chatInteraction.setupReplyMessage(nil, nil) }
        return result.keyResult
    }

    private func deleteSelectionKeyAction(forward: Bool) -> KeyHandlerResult {
        let selected = chatInteraction.presentation.selectionState?.selectedIds.isEmpty == false
        let choice = ChatWindowInputPresentation.choose(.deleteSelection, forward, !forward && acceptsHistoryKeys, forward && isTextFocusOutsideInput, selected)
        if choice == .invoke { chatInteraction.deleteSelectedMessages() }
        return choice.keyResult
    }

    func installWindowHandlers() {
        let window = context.window
        func on(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags? = nil, priority: HandlerPriority = .low, _ action: @escaping (ChatController, PlatformInputEvent) -> KeyHandlerResult) {
            window.set(key, modifiers, with: self, priority: priority, LoomModals.pageKey(in: window, of: page) { [weak self] event in self.map { action($0, event) } ?? .rejected })
        }
        func on(_ command: String, in window: HandlerWindow, _ action: @escaping (ChatController, PlatformInputEvent?) -> KeyHandlerResult) {
            window.set(shortcut: command, with: self, priority: .medium, handler: LoomModals.pageKey(in: window, of: page) { [weak self] event in self.map { action($0, event) } ?? .rejected })
        }

        on(.UpArrow) { $0.editOrScrollHistory(command: $1.modifiers.contains(.command)) }
        on(.DownArrow) { chat, _ in chat.scrollHistory { $0.scrollDown() } }
        on(.PageUp) { chat, _ in chat.scrollHistory { $0.scrollPage(up: true) } }
        on(.PageDown) { chat, _ in chat.scrollHistory { $0.scrollPage(up: false) } }
        #if !os(macOS)
        on(.Home) { chat, _ in chat.scrollHistory { _ in chat.chatInteraction.scrollToTheFirst() } }
        on(.End) { chat, _ in chat.scrollHistory { _ in chat.chatInteraction.scrollToLatest(false) } }
        #endif
        on(.UpArrow, .command) { $0.stepReply(up: true, selecting: $1.modifiers.contains(.shift)) }
        on(.DownArrow, .command) { $0.stepReply(up: false, selecting: $1.modifiers.contains(.shift)) }
        on(.Delete) { chat, _ in chat.deleteSelectionKeyAction(forward: false) }
        on(.ForwardDelete) { chat, _ in chat.deleteSelectionKeyAction(forward: true) }

        on(.Tab, priority: .high) { chat, _ in
            let window = chat.context.window, input = chat.genericView.inputView.textView.responder
            let choice = ChatWindowInputPresentation.choose(.tabFocus, window.focusTarget === input)
            if choice == .invoke { _ = window.makeFirstResponder(input) }
            return choice.keyResult
        }

        on("search_in_chat", in: window) { chat, _ in
            let scheduled = chat.mode == .scheduled
            let choice = ChatWindowInputPresentation.choose(.searchFocus, scheduled, !scheduled && chat.searchAvailable, chat.chatInteraction.presentation.searchMode.inSearch)
            if choice == .openSearch { chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) } }
            if choice == .focusSearch { chat.genericView.header.applySearchResponder() }
            return choice == .reject ? .rejected : .invoked
        }

        on(.O, .command, priority: .medium) { chat, _ in
            chat.chatInteraction.attachFiles(.media)
            return .invoked
        }

        on("toggle_mute_chat", in: window) { chat, _ in
            guard let peer = chat.chatInteraction.presentation.peer else { return .rejected }
            _ = PeerMuteRules.toggle(chat.context.engine, peerId: peer.associatedPeerId ?? chat.chatLocation.peerId, threadId: chat.chatLocation.threadId).start()
            return .invoked
        }

        on(.All) { $0.acceptsHistoryKeys && $0.genericView.inputView.textView.inputViewProcessFormat($1) ? .invoked : .rejected }

        for window in [window, self.window.flatMap { $0 === window ? nil : $0 }].compactMap({ $0 }) {
            on("edit_media", in: window) { $1?.isARepeat == true ? .invoked : $0.startRecordingShortcut() }
        }

        self.context.window.set(.mouseMoved, with: self, priority: .low) { [weak self] _ in
            self?.readMetricsManager?.recordUserActivity()
            return .rejected
        }

        genericView.history.view.onHorizontalSwipe(in: context.window.native()) { [weak self] state, _ in
            guard let self else { return false }
            let window = self.page?.window
            let allowed = window != nil && self.chatInteraction.presentation.canReplyInRestrictedMode
            guard ChatWindowInputPresentation.choose(.swipeWindow, window != nil, allowed, state.direction == .forward) == .invoke,
                  let window, state.direction == .forward else { return false }
            switch state.phase {
            case .began:
                let mouseInWindow = window.pointerLocation
                let horizontal = window.host(at: mouseInWindow).map { sequence(first: $0, next: \.parentHost).contains { ($0 as? LoomHorizontalScrollConsumer)?.consumesHorizontalScroll(atWindowPoint: mouseInWindow) == true } } == true
                guard ChatWindowInputPresentation.choose(.swipeProbe, horizontal) == .invoke else { return false }
                let row = self.genericView.loomHistoryList.list.item(atWindowPoint: mouseInWindow) as? ChatHistoryMessageRow
                let service = row is ChatLoomHistoryServiceItem
                let sharable = !service && row?.isSharable == true
                let message = sharable || service ? nil : row?.message
                let choice = ChatWindowInputPresentation.choose(.swipeRow, row != nil, service, sharable, message != nil)
                guard let row, choice == .invoke || choice == .validateReply else { return false }
                if choice == .validateReply {
                    guard let message, canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatInteraction.chatLocation, mode: self.chatInteraction.mode) else { return false }
                }
                self.genericView.loomHistoryList.list.revealView(for: row)?.initRevealState()
                self.swipeRevealItem = row
                return true

            case .changed:
                guard let item = self.swipeRevealItem,
                      let view = self.genericView.loomHistoryList.list.revealView(for: item) else {return false}
                
                guard let delta = ChatWindowInputPresentation.swipeDelta(state.distance, width: view.width) else { return false }
                self.moveSwipeReveal(view, delta: delta)
            case .committed, .cancelled:
                guard let item = self.swipeRevealItem else { return false }
                self.swipeRevealItem = nil
                guard let view = self.genericView.loomHistoryList.list.revealView(for: item) else { return false }
                
                self.endSwipeReveal(view)

            }
            return false
        }
    }
}
