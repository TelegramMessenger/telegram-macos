import Cocoa
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import DocumentXPC
import FeatureNavigation
import InputDataUI
import TelegramUtils
import TGUIKit
import PhoneNumberUtils
import Postbox
import AlertsUI

enum ChatTodoActions {
    static var loomSpaceBetweenOptions: CGFloat {
        return 5
    }

    static func markCompleted(_ option: TelegramMediaTodo.Item, todo: TelegramMediaTodo, message: Message, canFinish: Bool, interaction chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext

        if let contents = chatInteraction.mode.customChatContents, contents.toggleChecklistItem(message.id, item: option.id) {
            return
        }

        if message.forwardInfo != nil {
            showModalText(for: context.window, text: L.chat.messageTodoEditForwardedError)
            return
        } else if !canFinish, let author = message.author {
            let title = L.chat.messageTodoEditRestrictedError(author.displayTitle)
            showModalText(for: context.window, text: title)
            return
        } else if !context.isPremium {
            showModalText(for: context.window, text: L.chat.messageTodoCompletePremium, callback: { _ in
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
    static func openContact(_ contact: TelegramMediaContact, interaction chatInteraction: ChatInteraction, cached: DocumentContact?, morphSource: (() -> NSView?)? = nil) {
        if let peerId = contact.peerId {
            chatInteraction.openInfo(peerId, true , nil, nil)
        } else if contact.vCardData != nil {
            preview(contact, context: chatInteraction.interactionContext, cached: cached, morphSource: morphSource)
        } else {
            copyToClipboard(formatPhoneNumber(contact.phoneNumber))
            showModalText(for: chatInteraction.interactionContext.window, text: L.share.linkCopied)
        }
    }

    private static func preview(_ contact: TelegramMediaContact, context: any AccountContextProtocol, cached: DocumentContact?, morphSource: (() -> NSView?)? = nil) {
        guard let vCard = contact.vCardData else { return }
        let request = MetaDisposable()
        let isOpen = Atomic(value: true)
        let cached = cached ?? DocumentClient.fast.cachedContact(vCard: vCard)
        let initial = cached ?? DocumentContact(fields: [.init(kind: .phone, label: "_$!<Main>!$_", value: String(decoding: contact.phoneNumber.utf16.prefix(2048), as: UTF16.self), identifier: "phone")], organizationName: "", jobTitle: "", birthday: nil)
        let updates = Promise(initial)
        let updatesSignal: Signal<DocumentContact, NoError> = updates.get()
        guard let modal = LoomScreens.controller(
            "chat.vcard",
            context: context,
            state: ["contactName": .record(["firstName": .string(contact.firstName), "lastName": .string(contact.lastName)])],
            native: ["vCard": initial, "updates": updatesSignal],
            onClose: {
                _ = isOpen.swap(false)
                request.dispose()
            }
        ) as? LoomModalController else { return }
        showModal(with: modal, for: context.window, morphSource: morphSource)
        guard cached == nil else { return }
        let cancellation = DocumentClient.fast.parseContact(vCard: vCard) { value in
            DispatchQueue.main.async {
                guard isOpen.with({ $0 }), let value, value.isValid else { return }
                updates.set(.single(value))
            }
        }
        request.set(ActionDisposable { cancellation.cancel() })
    }
}

enum ChatGiveawayActions {
    static func learnMore(message: Message, giveaway: TelegramMediaGiveaway, context: any AccountContextProtocol) {
        let signal = context.engine.payments.premiumGiveawayInfo(peerId: message.id.peerId, messageId: message.id)


        _ = showModalProgress(signal: signal, for: context.window).start(next: { info in
            
            guard let info = info else {
                return
            }
            
            let untilDate = stringForFullDate(timestamp: giveaway.untilDate)
            _ = stringForFullDate(timestamp: message.timestamp)


            let title: String
            let text: String
            var warning: String?
            
            var peerName = ""
            if let peerId = giveaway.channelPeerIds.first, let peer = message.peers[peerId] {
                peerName = peer.compactDisplayTitle
            }
            
            var months: Int32 = 0
            switch giveaway.prize {
            case let .premium(monthsValue):
                months = monthsValue
            case .stars:
                break
            }

            
            var ok: String = L.alert.ok
            var _: String? = nil
            var cancel: String? = nil
            var prizeSlug: String? = nil
            
            let openSlug:(String)->Void = { slug in
                ChatHistoryLink.execute(inapp: ChatHistoryLink.gift(link: "", slug: slug, context: context))
            }
            
            var additionalPrize: String = ""
            
            if let prize = giveaway.prizeDescription {
                additionalPrize = L.giveaway.additionalPrize(peerName, "\(giveaway.quantity) \(prize)") + "\n\n"
            }
  
            switch info {
            case let .ongoing(start, status):
                let startDate = stringForFullDate(timestamp: start)
                
                title = L.chat.giveawayInfoTitle
                let intro: String
                
                let intro1: String
                let intro2: String
                switch giveaway.prize {
                case .premium:
                    intro1 = L.chat.giveawayInfoSubscriptions(Int(giveaway.quantity))
                    intro2 = L.chat.giveawayInfoMonths(Int(months))
                case let .stars(amount):
                    intro1 = L.chat.giveawayMessageStars(Int(amount))
                    intro2 = ""
                }
                
                if case .almostOver = status {
                    switch giveaway.prize {
                    case .premium:
                        intro = L.chat.giveawayInfoEndedIntro(peerName, intro1, intro2)
                    case .stars(_):
                        intro = L.chat.giveawayInfoEndedIntroStars(peerName, intro1)
                    }
                } else {
                    switch giveaway.prize {
                    case .premium:
                        intro = L.chat.giveawayInfoOngoingIntro(peerName, intro1, intro2)
                    case .stars(_):
                        intro = L.chat.giveawayInfoOngoingIntroStars(peerName, intro1)
                    }
                }
                
                let ending: String
                if giveaway.flags.contains(.onlyNewSubscribers) {
                    let randomUsers = L.chat.giveawayInfoRandomUsers(Int(giveaway.quantity))
                    if giveaway.channelPeerIds.count > 1 {
                        ending = L.chat.giveawayInfoOngoingNewMany(untilDate, randomUsers, peerName, L.chat.giveawayInfoOtherChannels(giveaway.channelPeerIds.count - 1), startDate)
                    } else {
                        ending = L.chat.giveawayInfoOngoingNew(untilDate, randomUsers, peerName, startDate)
                    }
                } else {
                    let randomSubscribers = L.chat.giveawayInfoRandomSubscribers(Int(giveaway.quantity))
                    if giveaway.channelPeerIds.count > 1 {
                        ending = L.chat.giveawayInfoOngoingMany(untilDate, randomSubscribers, peerName, L.chat.giveawayInfoOtherChannels(giveaway.channelPeerIds.count - 1))
                    } else {
                        ending = L.chat.giveawayInfoOngoing(untilDate, randomSubscribers, peerName)
                    }
                }

                
                var participation: String
                switch status {
                case .notQualified:
                    if giveaway.channelPeerIds.count > 1 {
                        participation = L.chat.giveawayInfoNotQualifiedMany(peerName, L.chat.giveawayInfoOtherChannels(giveaway.channelPeerIds.count - 1), untilDate)
                    } else {
                        participation = L.chat.giveawayInfoNotQualified(peerName, untilDate)
                    }
                case let .notAllowed(reason):
                    switch reason {
                    case let .joinedTooEarly(joinedOn):
                        let joinDate = stringForFullDate(timestamp: joinedOn)
                        participation = L.chat.giveawayInfoNotAllowedJoinedEarly(joinDate)
                    case let .channelAdmin(adminId):
                        let _ = adminId
                        participation = L.chat.giveawayInfoNotAllowedAdmin(peerName)
                    case .disallowedCountry:
                        participation = L.chat.giveawayInfoNotAllowedCountry
                    }
                case .participating:
                    if giveaway.channelPeerIds.count > 1 {
                        participation = L.chat.giveawayInfoParticipatingMany(peerName, L.chat.giveawayInfoOtherChannels(giveaway.channelPeerIds.count - 1))
                    } else {
                        participation = L.chat.giveawayInfoParticipating(peerName)
                    }
                case .almostOver:
                    participation = L.chat.giveawayInfoAlmostOver
                }
                
                if !participation.isEmpty {
                    participation = "\n\n\(participation)"
                }
                
                text = "\(intro)\n\n\(additionalPrize)\(ending)\(participation)"
            case let .finished(status, start, finish, _, activatedCount):
                let startDate = stringForFullDate(timestamp: start)
                let finishDate = stringForFullDate(timestamp: finish)
                
                title = L.chat.giveawayInfoEndedTitle
                
                let intro: String
                switch giveaway.prize {
                case .premium:
                    intro = L.chat.giveawayInfoEndedIntro(peerName, L.chat.giveawayInfoSubscriptions(Int(giveaway.quantity)), L.chat.giveawayInfoMonths(Int(months)))
                case let .stars(amount):
                    intro = L.chat.giveawayInfoEndedIntroStars(peerName, "\(amount)")
                }
                                
                var ending: String
                if giveaway.flags.contains(.onlyNewSubscribers) {
                    let randomUsers = L.chat.giveawayInfoRandomUsers(Int(giveaway.quantity))
                    if giveaway.channelPeerIds.count > 1 {
                        ending = L.chat.giveawayInfoEndedNewMany(finishDate, randomUsers, peerName, startDate)
                    } else {
                        ending = L.chat.giveawayInfoEndedNew(finishDate, randomUsers, peerName, startDate)
                    }
                } else {
                    let randomSubscribers = L.chat.giveawayInfoRandomSubscribers(Int(giveaway.quantity))
                    if giveaway.channelPeerIds.count > 1 {
                        ending = L.chat.giveawayInfoEndedMany(finishDate, randomSubscribers, peerName)
                    } else {
                        ending = L.chat.giveawayInfoEnded(finishDate, randomSubscribers, peerName)
                    }

                }
                
                if let activatedCount, activatedCount > 0 {
                    ending += " " + L.chat.giveawayInfoActivatedLinks(Int(activatedCount))
                }
                
                var result: String
                switch status {
                case .refunded:
                    result = ""
                    warning = L.chat.giveawayInfoRefunded
                    ok = L.modal.ok
                case .notWon:
                    result = "\n\n" + L.chat.giveawayInfoDidntWin
                case let .wonPremium(slug):
                    result = "\n\n" + L.chat.giveawayInfoWon("🏆")
                    ok = L.chat.giveawayInfoViewPrize
                    cancel = L.alert.cancel
                    prizeSlug = slug
                case .wonStars:
                    result = "\n\n" + L.chat.giveawayInfoWon("🏆")
                    ok = L.chat.giveawayInfoViewPrize
                    cancel = L.navigation.close
                    prizeSlug = nil
                }
                
                text = "\(intro)\n\n\(additionalPrize)\(ending)\(result)"
            }

            if let cancel = cancel, prizeSlug == nil {
                verifyAlert(for: context.window, header: title, information: text, ok: ok, cancel: cancel, successHandler: { _ in
                    ChatNavigationHooks.shared.showStarsAccount(context)
                })
            } else if let cancel = cancel, let prizeSlug = prizeSlug {
                verifyAlert(for: context.window, header: title, information: text, ok: ok, cancel: cancel, successHandler: { _ in
                    openSlug(prizeSlug)
                })
            } else {
                alert(for: context.window, header: title, info: text, ok: ok, disclaimer: warning)
            }
        })
    }
}
