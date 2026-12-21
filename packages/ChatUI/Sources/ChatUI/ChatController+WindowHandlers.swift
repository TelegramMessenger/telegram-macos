import InputView
import InputTextView
import Cocoa
import InputDataUI
import LoomCore
import Strings
import LoomAppKit; import TelegramTheme
import TelegramCore
import ChatModeTypes

private enum ChatWindowInputPresentation {
    enum Route: String, CaseIterable {
        case historyWindow, historyUp, editResult, historyScroll, replyStep, replyCandidate, replyResult
        case deleteSelection, tabFocus, searchFocus, swipeWindow, swipeProbe, swipeRow
    }

    enum Choice: String {
        case reject, invoke, propagate, tryEdit, scroll, replyPrevious, replyNext, openSearch, focusSearch, validateReply

        var keyResult: KeyHandlerResult {
            switch self {
            case .invoke: return .invoked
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
    private static let swipeRuntime = document.map { LoomRuntime(document: $0, lazy: true, trust: .app) }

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
    private var acceptsHistoryKeys: Bool {
        let window = self.window
        let modal = window.map { LoomModals.has(in: $0) } ?? false
        let outside = window != nil && !modal && isTextFocusOutsideInput
        return ChatWindowInputPresentation.choose(.historyWindow, window != nil, modal, outside) == .invoke
    }

    private func scrollHistory(_ scroll: (ChatHistoryViewport) -> Void) -> KeyHandlerResult {
        let choice = ChatWindowInputPresentation.choose(.historyScroll, acceptsHistoryKeys, chatInteraction.presentation.effectiveInput.inputText.isEmpty)
        guard choice == .scroll else { return choice.keyResult }
        scroll(genericView.history)
        return .invoked
    }

    private func editOrScrollHistory(command: Bool) -> KeyHandlerResult {
        let presentation = chatInteraction.presentation
        let choice = ChatWindowInputPresentation.choose(.historyUp, acceptsHistoryKeys, command, presentation.effectiveInput.inputText.isEmpty, presentation.state == .normal)
        switch choice {
        case .tryEdit:
            if ChatWindowInputPresentation.choose(.editResult, findAndSetEditableMessage()) == .scroll { genericView.history.scrollUp() }
            return .invoked
        case .scroll:
            genericView.history.scrollUp()
            return .invoked
        default:
            return choice.keyResult
        }
    }

    private func stepReply(up: Bool) -> KeyHandlerResult {
        let state = chatInteraction.presentation.interfaceState
        let choice = ChatWindowInputPresentation.choose(.replyStep, acceptsHistoryKeys, state.editState != nil, state.inputState.inputText.isEmpty, up)
        guard choice == .replyPrevious || choice == .replyNext else { return choice.keyResult }

        var reply = state.replyMessage
        self.genericView.history.enumerateItems(reversed: choice == .replyNext, with: { item in
            guard let item = item as? ChatHistoryMessageRow, let message = item.message,
                  canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatLocation, mode: self.chatInteraction.mode) else { return true }
            let older = reply.map { message.id < $0.id } ?? false
            let newer = reply.map { message.id > $0.id } ?? false
            guard ChatWindowInputPresentation.choose(.replyCandidate, choice == .replyPrevious, reply != nil, older, newer) == .invoke else { return true }

            reply = message
            self.genericView.history.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0))
            return false
        })

        let result = ChatWindowInputPresentation.choose(.replyResult, reply != nil).keyResult
        let subject = reply.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) }
        self.chatInteraction.setupReplyMessage(reply, subject)
        return result
    }

    private func deleteSelectionKeyAction(forward: Bool) -> KeyHandlerResult {
        let selected = chatInteraction.presentation.selectionState?.selectedIds.isEmpty == false
        let choice = ChatWindowInputPresentation.choose(.deleteSelection, forward, !forward && acceptsHistoryKeys, forward && isTextFocusOutsideInput, selected)
        if choice == .invoke { chatInteraction.deleteSelectedMessages() }
        return choice.keyResult
    }

    func installWindowHandlers() {
        self.context.window.set(handler: { [weak self] event -> KeyHandlerResult in
            self?.editOrScrollHistory(command: event.modifierFlags.contains(.command)) ?? .rejected
        }, with: self, for: .UpArrow, priority: .low)

        let historyKeys: [(key: KeyboardKey, flags: NSEvent.ModifierFlags?, action: (ChatController) -> KeyHandlerResult)] = [
            (.DownArrow, nil, { $0.scrollHistory { $0.scrollDown() } }),
            (.PageUp, nil, { $0.scrollHistory { $0.scrollPage(up: true) } }),
            (.PageDown, nil, { $0.scrollHistory { $0.scrollPage(up: false) } }),
            (.UpArrow, [.command], { $0.stepReply(up: true) }),
            (.DownArrow, [.command], { $0.stepReply(up: false) }),
            (.Delete, nil, { $0.deleteSelectionKeyAction(forward: false) }),
            (.ForwardDelete, nil, { $0.deleteSelectionKeyAction(forward: true) }),
        ]
        for item in historyKeys {
            self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
                self.map(item.action) ?? .rejected
            }, with: self, for: item.key, priority: .low, modifierFlags: item.flags)
        }

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            let modal = LoomModals.has()
            let inputView = modal ? nil : self.genericView.inputView.textView.responder
            let focused = inputView.map { self.context.window.firstResponder == $0 } ?? false
            let choice = ChatWindowInputPresentation.choose(.tabFocus, modal, focused)
            if choice == .invoke, let inputView { _ = self.context.window.makeFirstResponder(inputView) }
            return choice.keyResult
        }, with: self, for: .Tab, priority: .high)

        self.context.window.set(shortcut: "search_in_chat", with: self, priority: .medium) { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            let scheduled = self.mode == .scheduled
            let choice = ChatWindowInputPresentation.choose(.searchFocus, scheduled, !scheduled && self.searchAvailable, self.chatInteraction.presentation.searchMode.inSearch)
            switch choice {
            case .openSearch:
                self.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) }
                return .invoked
            case .focusSearch:
                self.genericView.applySearchResponder()
                return .invoked
            default:
                return choice.keyResult
            }
        }

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.chatInteraction.attachFile(true)
            return .invoked
        }, with: self, for: .O, priority: .medium, modifierFlags: [.command])

        self.context.window.set(shortcut: "toggle_mute_chat", with: self, priority: .medium) { [weak self] _ -> KeyHandlerResult in
            guard let self, self.chatInteraction.presentation.peer != nil else { return .rejected }
            let peerId = self.chatInteraction.presentation.peer?.associatedPeerId ?? self.chatLocation.peerId
            _ = self.context.engine.peers.togglePeerMuted(peerId: peerId, threadId: self.chatLocation.threadId).start()
            return .invoked
        }

        let formattingShortcuts: [(shortcut: String, priority: HandlerPriority, transform: InputViewTransformReason)] = [
            ("markdown_bold", .medium, .attribute(.bold)),
            ("markdown_underline", .high, .attribute(.underline)),
            ("markdown_quote", .high, .attribute(.quote)),
            ("markdown_spoiler", .medium, .attribute(.spoiler)),
            ("markdown_strikethrough", .medium, .attribute(.strikethrough)),
            ("markdown_remove_formatting", .medium, .clear),
            ("markdown_url", .medium, .url),
            ("markdown_monospace", .medium, .attribute(.code)),
            ("markdown_italic", .medium, .attribute(.italic)),
        ]
        for item in formattingShortcuts {
            self.context.window.set(shortcut: item.shortcut, with: self, priority: item.priority) { [weak self] _ -> KeyHandlerResult in
                self?.genericView.inputView.textView.inputApplyTransform(item.transform)
                return .invoked
            }
        }

        let recordShortcut: (NSEvent?) -> KeyHandlerResult = { [weak self] event in
            guard event?.isARepeat != true else { return .invoked }
            return self?.startRecordingShortcut() ?? .rejected
        }
        self.context.window.set(shortcut: "edit_media", with: self, priority: .medium, handler: recordShortcut)

        if let window = self.window, window !== self.context.window {
            window.set(shortcut: "edit_media", with: self, priority: .medium, handler: recordShortcut)
        }

        self.context.window.set(mouseHandler: { [weak self] _ in
            self?.readMetricsManager?.recordUserActivity()
            return .rejected
        }, with: self, for: .mouseMoved, priority: .low)

        genericView.history.view.onHorizontalSwipe(in: context.window) { [weak self] state, _ in
            guard let self else { return false }
            let window = self.window
            let allowed = window != nil && self.chatInteraction.presentation.canReplyInRestrictedMode
            guard ChatWindowInputPresentation.choose(.swipeWindow, window != nil, allowed, state.direction == .forward) == .invoke,
                  let window, state.direction == .forward else { return false }
            switch state.phase {
            case .began:
                let mouseInWindow = window.mouseLocationOutsideOfEventStream
                let hit = window.contentView.flatMap { $0.hitTest($0.convert(mouseInWindow, from: nil)) }
                let horizontal = LoomSwipeTracker.isConsumed(at: mouseInWindow, startingAt: hit, parent: \.superview)
                guard ChatWindowInputPresentation.choose(.swipeProbe, horizontal) == .invoke else { return false }
                let row = self.genericView.loomHistoryList.list.item(atWindowPoint: mouseInWindow) as? ChatHistoryMessageRow
                let service = row is ChatHistoryServiceRow
                let sharable = !service && row?.isSharable == true
                let message = sharable || service ? nil : row?.message
                let choice = ChatWindowInputPresentation.choose(.swipeRow, row != nil, service, sharable, message != nil)
                guard let row, choice == .invoke || choice == .validateReply else { return false }
                if choice == .validateReply {
                    guard let message, canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatInteraction.chatLocation, mode: self.chatInteraction.mode) else { return false }
                }
                (self.genericView.loomHistoryList.list.revealView(for: row) ?? row.view as? ChatSwipeReveal)?.initRevealState()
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
