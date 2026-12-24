import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientReplyKeyboard {
    let message: Message
    let rows: [[ReplyMarkupButton]]
    let isPersistent: Bool
    private let screen: Screen
    private unowned let app: ClientApp
    private(set) var isShown = true
    private var width: CGFloat = 0

    init?(_ app: ClientApp, _ message: Message, press: @escaping (ReplyMarkupButton) -> Void) throws {
        guard let markup = message.visibleButtonKeyboardMarkup else { return nil }
        let rows = markup.rows.map(\.buttons).filter { !$0.isEmpty }
        guard !rows.isEmpty else { return nil }
        (self.app, self.message, self.rows, isPersistent) = (app, message, rows, markup.flags.contains(.persistent))
        screen = try app.screen("chat.input.keyboard", background: "card", libraries: { _ in })
        screen.resized = { [weak self] size in
            guard let self, abs(size.width - self.width) > 0.5 else { return }
            self.width = size.width
            self.update()
        }
        screen.emitted = { [weak self] name, arguments in
            guard name == "partKeyboardPress", let self, arguments.count > 3, arguments[3].asString == self.revision, let row = arguments[1].asInt, let column = arguments[2].asInt,
                  self.rows.indices.contains(row), self.rows[row].indices.contains(column) else { return false }
            press(self.rows[row][column])
            if markup.flags.contains(.once), !self.isPersistent, self.isShown { self.toggle() }
            return true
        }
        app.place(screen, "keyboard")
        present()
    }

    private var revision: String { String(message.stableVersion) + "." + String(message.stableId) }

    private func update() { _ = screen.send("update", [ClientKeyboard.panel(rows, revision: revision, width: width), 0]) }

    private func present() {
        app.show(["keyboard": ["height": .double(Double(ClientKeyboard.height(rows.count))), "shown": .bool(isShown), "toggle": .bool(!isPersistent)]])
    }

    func toggle() {
        guard !isPersistent || !isShown else { return }
        isShown.toggle()
        present()
    }
}

extension ClientMain {
    func history(_ history: ClientHistory, react reaction: MessageReaction.Reaction, to message: Message) {
        guard message.id.namespace == Namespaces.Message.Cloud, reaction != .stars else { return }
        let isTags = message.areReactionsTags(accountPeerId: account.peerId), current = message.effectiveReactions(isTags: isTags) ?? []
        let chosen = ReactionRules.toggled(reaction, in: current, limit: reactionLimit)
        let allowed = ReactionRules.offered(nil, settings: history.reactions, present: current, isPremium: true)
        if case .limited? = history.reactions?.allowedReactions, chosen.contains(reaction), !allowed.contains(reaction), !current.contains(where: { $0.value == reaction }) { return }
        let _ = updateMessageReactionsInteractively(account: account, messageIds: [message.id], reactions: chosen.map(ReactionRules.update), isLarge: false, storeAsRecentlyUsed: true).start()
    }

    func vote(_ answers: [Data], _ message: Message, _ failed: @escaping (RequestMessageSelectPollOptionError) -> Void) {
        let request = app.sample ? ClientSample.vote(account.postbox, message.id, answers) : engine.messages.requestMessageSelectPollOption(messageId: message.id, opaqueIdentifiers: answers)
        let _ = (request |> deliverOnMainQueue).start(error: failed)
    }

    func history(_ history: ClientHistory, vote answers: [Data], in message: Message, _ failed: @escaping () -> Void) {
        vote(answers, message) { [weak self] error in
            failed()
            guard let self else { return }
            switch error {
            case .generic: self.failed()
            case .restrictedToSubscribers:
                self.notice("ChatMessageMenuItems.OnlySubscribersOfCanVote", self.labels.title(message.forwardInfo?.author ?? message.peers[message.id.peerId]))
            }
        }
    }

    func history(_ history: ClientHistory, wait poll: TelegramMediaPoll) { app.toast(labels.text("ChatPoll.ResultsAfterEnd")) }

    func history(_ history: ClientHistory, keyboard message: Message?) {
        guard self.history == nil || self.history === history else { return }
        if let message, let keyboard, keyboard.message.id == message.id, keyboard.message.stableVersion == message.stableVersion { return }
        keyboard = nil
        if let message {
            do {
                keyboard = try ClientReplyKeyboard(app, message) { [weak self] in
                    if let self, let history = self.history { self.history(history, press: $0, in: message) }
                }
            } catch {
                Log.warn("\(error)")
            }
        }
        if keyboard == nil { app.show(["keyboard": .null]) }
    }

    func history(_ history: ClientHistory, press button: ReplyMarkupButton, in message: Message) {
        guard message.id.namespace == Namespaces.Message.Cloud else { return notice("Chat.Scheduled.InlineButton.Error") }
        let group = message.id.peerId.namespace != Namespaces.Peer.CloudUser
        switch button.action {
        case .text: history.send(button.title, reply: group ? message.id : nil)
        case let .url(link), let .urlAuth(link, _): self.history(history, visit: ClientLink.masked + link)
        case let .callback(requiresPassword, data): if !requiresPassword { call(message, isGame: false, data: data) }
        case .openWebApp: call(message, isGame: true, data: nil)
        case .requestPhone: sharePhone(message, history)
        case let .switchInline(samePeer, query, _):
            guard let name = (message.attributes.lazy.compactMap { ($0 as? InlineBotMessageAttribute)?.peerId }.first.flatMap { message.peers[$0] } ?? message.author)?.addressName else { return }
            let text = "@" + name + " " + query
            if samePeer {
                draft {
                    $0.edit = nil
                    $0.input = Updated_ChatTextInputState(string: text, selectionRange: text.utf16.count ..< text.utf16.count)
                }
                persistDraft()
                app.focus("draft")
            } else {
                share(text, replaces: true)
            }
        case let .openUserProfile(id): pages.profile(id)
        case let .copyText(text):
            _ = Screen.copy(text)
            app.toast(labels.text("Share.Link.Copied"))
        case .requestMap, .payment, .setupPoll, .openWebView, .requestPeer, .disabled: break
        }
    }

    private func call(_ message: Message, isGame: Bool, data: MemoryBuffer?) {
        let request = app.sample ? ClientSample.answer(data) : engine.messages.requestMessageActionCallback(messageId: message.id, isGame: isGame, password: nil, data: data)
        answering.set((request |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            switch result {
            case .none: break
            case let .alert(text): self.app.ask(ClientDialog(text: text, single: true)) { _ in }
            case let .toast(text): self.app.toast(text)
            case let .url(link): if let history = self.history { self.history(history, visit: ClientLink.masked + link) }
            }
        }, error: { [weak self] _ in
            guard let self else { return }
            self.app.toast(self.labels.text("BotsActions.AnswerTimedOut"))
        }))
    }

    private func sharePhone(_ message: Message, _ history: ClientHistory) {
        let bot = labels.title(message.author)
        let text = app.strings.formatted("Conversation.ShareBotContactConfirmation", [.string(bot)]) ?? ""
        app.ask(ClientDialog(title: labels.text("Conversation.ShareBotContactConfirmationTitle"), text: text, ok: labels.text("Conversation.ShareBotContactConfirmationOK"))) { [weak self, weak history] in
            guard $0 == "ok", let self else { return }
            let _ = (self.account.postbox.loadedPeerWithId(self.account.peerId) |> take(1) |> deliverOnMainQueue).start(next: { [weak history] peer in
                guard let user = peer as? TelegramUser, let phone = user.phone else { return }
                let contact = TelegramMediaContact(firstName: user.firstName ?? "", lastName: user.lastName ?? "", phoneNumber: phone, peerId: user.id, vCardData: nil)
                history?.send([.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: contact), threadId: history?.place.threadId, replyToMessageId: EngineMessageReplySubject(messageId: message.id, quote: nil, innerSubject: nil), replyToStoryId: nil,
                                        localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
            })
        }
    }
}
