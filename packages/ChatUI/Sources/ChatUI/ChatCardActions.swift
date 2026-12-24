import ChatCore
import Foundation
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import DocumentXPC
import InputDataUI
import LoomCore
import LoomTelegram
import TelegramUtils
import PlatformServices
import TelegramHelpers
import Postbox

enum ChatTodoActions {
    static func markCompleted(_ option: TelegramMediaTodo.Item, todo: TelegramMediaTodo, message: Message, canFinish: Bool, interaction chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext

        if let contents = chatInteraction.mode.customChatContents, contents.toggleChecklistItem(message.id, item: option.id) {
            return
        }

        if message.forwardInfo != nil {
            LoomAppUI.toast(L.chat.messageTodoEditForwardedError, for: context.window)
            return
        } else if !canFinish, let author = message.author {
            let title = L.chat.messageTodoEditRestrictedError(author.displayTitle)
            LoomAppUI.toast(title, for: context.window)
            return
        } else if !context.isPremium {
            LoomAppUI.toast(L.chat.messageTodoCompletePremium, for: context.window, callback: { _ in
                AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .todo, true, nil, nil))
            })
            return
        }

        
        
        let completed = todo.completions.map { $0.id }
        let isCompleted = completed.contains(option.id)
        
        if todo.completions.count + 1 == todo.items.count, !isCompleted {
            PlayConfetti(for: chatInteraction.interactionContext.window)
        }
        
        _ = context.engine.messages.requestUpdateTodoMessageItems(messageId: message.id, completedIds: !isCompleted ? [option.id] : [], incompletedIds: isCompleted ? [option.id] : []).start()

    }
}

enum ChatContactActions {
    private struct Card: LoomEncodableRecord {
        let fields: [DocumentContact.Field]
        let organization: String
        let jobTitle: String
        let birthday: Double?

        init(_ contact: DocumentContact) {
            fields = contact.fields
            organization = contact.organizationName
            jobTitle = contact.jobTitle
            birthday = contact.birthday.flatMap { TelegramBirthday(day: Int32($0.day ?? 1), month: Int32($0.month ?? 1), year: $0.year.map(Int32.init)).dateForPicker }?.timeIntervalSince1970
        }
    }

    static func openContact(_ contact: TelegramMediaContact, interaction chatInteraction: ChatInteraction, cached: DocumentContact?) {
        if let peerId = contact.peerId {
            chatInteraction.openInfo(peerId, true , nil, nil)
        } else if contact.vCardData != nil {
            preview(contact, context: chatInteraction.interactionContext, cached: cached)
        } else {
            Platform.current.pasteboard.copy(formatPhoneNumber(contact.phoneNumber))
            LoomAppUI.toast(L.share.linkCopied, for: chatInteraction.interactionContext.window)
        }
    }

    private static func preview(_ contact: TelegramMediaContact, context: any AccountContextProtocol, cached: DocumentContact?) {
        guard let vCard = contact.vCardData else { return }
        let request = MetaDisposable()
        let isOpen = Atomic(value: true)
        let cached = cached ?? DocumentClient.fast.cachedContact(vCard: vCard)
        let initial = cached ?? DocumentContact(fields: [.init(kind: .phone, label: "_$!<Main>!$_", value: String(decoding: contact.phoneNumber.utf16.prefix(2048), as: UTF16.self), identifier: "phone")], organizationName: "", jobTitle: "", birthday: nil)
        guard let modal = LoomScreens.controller(
            "chat.vcard",
            context: context,
            state: [
                "contactName": .record(["firstName": .string(contact.firstName), "lastName": .string(contact.lastName)]),
                "card": initial.isValid ? Card(initial).loomValue : .null,
            ],
            onClose: {
                _ = isOpen.swap(false)
                request.dispose()
            }
        ) as? LoomScreenModal else { return }
        LoomScreens.present(modal, for: context.window)
        guard cached == nil else { return }
        let cancellation = DocumentClient.fast.parseContact(vCard: vCard) { [weak modal] value in
            DispatchQueue.main.async {
                guard isOpen.with({ $0 }), let value, value.isValid else { return }
                modal?.screen.set("card", Card(value).loomValue)
            }
        }
        request.set(ActionDisposable { cancellation.cancel() })
    }
}

enum ChatControllerToasts {
    private static let document = ChatPresentationDocument("chat.controller.toasts", bundle: .module)

    static func text(_ fields: [String: Value]) -> String? {
        output(fields)?.asString
    }

    static func output(_ fields: [String: Value]) -> Value? {
        document.format(.record(LoomRecord(fields)))
    }

    static func peer(_ peer: Peer?) -> Value {
        .record([
            "isChannel": .bool(peer?.isChannel == true),
            "isGroup": .bool(peer?.isGroup == true),
            "isSupergroup": .bool(peer?.isSupergroup == true),
            "isBot": .bool(peer?.isBot == true),
        ])
    }
}

enum ChatGiveawayActions {
    private static let document = ChatPresentationDocument("chat.giveaway.presentation", bundle: .module)

    private static func data(info: PremiumGiveawayInfo, giveaway: TelegramMediaGiveaway, message: Message) -> Value {
        let peer = giveaway.channelPeerIds.first.flatMap { message.peers[$0]?.compactDisplayTitle } ?? ""
        var fields: [String: Value] = [
            "peer": .string(peer),
            "quantity": .int(Int(giveaway.quantity)),
            "channels": .int(giveaway.channelPeerIds.count),
            "onlyNew": .bool(giveaway.flags.contains(.onlyNewSubscribers)),
            "prize": giveaway.prizeDescription.map(Value.string) ?? .null,
            "until": .int(Int(giveaway.untilDate)),
        ]
        switch giveaway.prize {
        case let .premium(months):
            fields["kind"] = .string("premium")
            fields["months"] = .int(Int(months))
        case let .stars(amount):
            fields["kind"] = .string("stars")
            fields["stars"] = .int(Int(amount))
        }
        switch info {
        case let .ongoing(start, status):
            fields["completed"] = .bool(false)
            fields["start"] = .int(Int(start))
            switch status {
            case .notQualified:
                fields["status"] = .string("notQualified")
            case .participating:
                fields["status"] = .string("participating")
            case .almostOver:
                fields["status"] = .string("almostOver")
            case let .notAllowed(reason):
                switch reason {
                case let .joinedTooEarly(joined):
                    fields["status"] = .string("joinedTooEarly")
                    fields["join"] = .int(Int(joined))
                case .channelAdmin:
                    fields["status"] = .string("channelAdmin")
                case .disallowedCountry:
                    fields["status"] = .string("disallowedCountry")
                }
            }
        case let .finished(status, start, finish, _, activated):
            fields["completed"] = .bool(true)
            fields["start"] = .int(Int(start))
            fields["finish"] = .int(Int(finish))
            fields["activated"] = activated.map { .int(Int($0)) } ?? .null
            switch status {
            case .notWon:
                fields["status"] = .string("notWon")
            case let .wonPremium(slug):
                fields["status"] = .string("wonPremium")
                fields["slug"] = .string(slug)
            case .wonStars:
                fields["status"] = .string("wonStars")
            case .refunded:
                fields["status"] = .string("refunded")
            }
        }
        return .record(fields)
    }

    static func learnMore(message: Message, giveaway: TelegramMediaGiveaway, context: any AccountContextProtocol, chatInteraction: ChatInteraction) {
        let signal = context.engine.payments.premiumGiveawayInfo(peerId: message.id.peerId, messageId: message.id)
        _ = chatInteraction.messageWait(signal, on: message.id)?.start(next: { info in
            guard let info, case let .record(output)? = document.format(data(info: info, giveaway: giveaway, message: message)),
                  let title = output["title"]?.asString, let text = output["text"]?.asString,
                  let ok = output["ok"]?.asString else { return }
            if let cancel = output["cancel"]?.asString {
                LoomAppUI.ask(text, title: title, ok: ok, cancel: cancel, for: context.window) { answer in
                    guard answer.ok else { return }
                    if let slug = output["slug"]?.asString {
                        ChatHistoryLink.execute(inapp: ChatHistoryLink.gift(link: "", slug: slug, context: context))
                    } else {
                        ChatNavigationHooks.shared.showStarsAccount(context)
                    }
                }
            } else {
                LoomAppUI.info(text, title: title, ok: ok, disclaimer: output["warning"]?.asString, for: context.window)
            }
        })
    }
}
