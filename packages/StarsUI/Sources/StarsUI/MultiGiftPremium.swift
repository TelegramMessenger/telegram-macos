import Foundation
import Cocoa
import TelegramCore
import TGUIKit
import SwiftSignalKit
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import SelectPeersUI


public enum MultigiftType {
    case premium
    case stars
    case both
}

public func multigift(context: any AccountContextProtocol, type: MultigiftType = .both, selected: [PeerId] = [], morphSource: (() -> NSView?)? = nil) {
    
    
    var type = type
    if context.appConfiguration.getBoolValue("stargifts_blocked", orElse: true) {
        type = .premium
    }
    
    let birthdays: Signal<[UIChatListBirthday], NoError> = context.account.stateManager.contactBirthdays |> map {
        return $0.filter {
            $0.value.isEligble
        }
    } |> take(1) |> mapToSignal { values in
        return context.account.postbox.transaction { transaction in
            var birthdays:[UIChatListBirthday] = []
            for (key, value) in values {
                if let peer = transaction.getPeer(key) {
                    birthdays.append(.init(birthday: value, peer: .init(peer)))
                }
            }
            return birthdays
        }
    } |> deliverOnMainQueue
    
    let accountHasBirthday = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.peerId)) |> map { $0 != nil }
    
    _ = combineLatest(queue: .mainQueue(), birthdays, accountHasBirthday).startStandalone(next: { birthdays, accountHasBirthday in
        
        let today = birthdays.filter({ $0.birthday.isToday })
        let tomorrow = birthdays.filter({ $0.birthday.isTomorrow() })
        let yesterday = birthdays.filter({ $0.birthday.isYesterday() })
        var blocks: [SelectPeersBlock] = []
        blocks.append(.init(separator: L.premium.giftContactSelectionThisIsYou, peerIds: [context.peerId]))

        
        if !today.isEmpty {
            blocks.append(.init(separator: L.birthday.separatorToday, peerIds: today.map { $0.peer.id }))
        }
        if !yesterday.isEmpty {
            blocks.append(.init(separator: L.birthday.separatorYesterday, peerIds: yesterday.map { $0.peer.id }))
        }
        if !tomorrow.isEmpty {
            blocks.append(.init(separator: L.birthday.separatorTomorrow, peerIds: tomorrow.map { $0.peer.id }))
        }
        
        let additionTopItem: SelectPeers_AdditionTopItem?
        if !accountHasBirthday {
            additionTopItem = .init(title: L.birthday.addYourBirthday, color: theme.colors.accent, icon: TelegramThemeHooks.shared.image(.iconCalendar).precomposed(theme.colors.accent, flipVertical: true), callback: {
                guard let controller = (AppActions.perform(.featureMakeCalendarController, context, (Date(), 1900, true, 310, { date in
                    AppActions.perform(.starsUpdateBirthday, context, date)
                })) ?? nil) as? ModalViewController else { return }
                showModal(with: controller, for: context.window)
            })
        } else {
            additionTopItem = nil
        }
        
        let limit: Int32
        switch type {
        case .premium:
            limit = 10
        case .stars:
            limit = 1
        case .both:
            limit = 1
        }
        
        let behaviour = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [], limit: limit, blocks: blocks, additionTopItem: additionTopItem, defaultSelected:  selected, isLookSavedMessage: false, savedStatus: L.premium.giftContactSelectionBuySelf)
        
        
        let title: String
        switch type {
        case .premium:
            title = L.premium.giftTitle
        case .stars:
            title = L.stars.giftTitle
        case .both:
            title = L.gifting.title
        }
        
        _ = selectModalPeers(window: context.window, context: context, title: title, behavior: behaviour, confirmation: { peerIds in
            switch type {
            case .premium:
                if let controller = PremiumGiftingController(context: context, peerIds: peerIds) {
                    showModal(with: controller, for: context.window)
                }
            case .stars:
                let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerIds[0])) |> deliverOnMainQueue
                _ = signal.start(next: { peer in
                    if let peer, let controller = Star_ListScreen(context: context, source: .gift(peer)) {
                        showModal(with: controller, for: context.window)
                    }
                })
            case .both:
                if let gifting = GiftingController(context: context, peerId: peerIds[0], isBirthday: birthdays.contains(where: { $0.peer.id == peerIds[0] })) {
                    showModal(with: gifting, for: context.window)
                }
            }
            return .single(false)
        }, selectedPeerIds: Set(behaviour.defaultSelected), morphSource: morphSource)
    })
}
