import Foundation
import LoomUI
import TelegramCore
import TelegramEngineBackend
import SwiftSignalKit
import Postbox
import TelegramScreenBackend
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI; import PlatformServices


public enum MultigiftType {
    case premium
    case stars
    case both
}

public func multigift(context: any AccountContextProtocol, type: MultigiftType = .both, selected: [PeerId] = [], morphSource: (() -> PlatformHost?)? = nil) {
    
    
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
        var blocks: [PeerPickerBlock] = []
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
        
        let additionTopItem: PeerPickerTopAction?
        if !accountHasBirthday {
            additionTopItem = .init(title: L.birthday.addYourBirthday, color: theme.colors.accent, icon: TelegramThemeHooks.shared.image(.iconCalendar).precomposed(theme.colors.accent, flipVertical: true), callback: {
                LoomScreens.open("calendar.picker", context: context, state: ["height": 310, "lowYear": 1900, "canBeNoYear": true]) { result in
                    guard let seconds = result.asDouble else { return }
                    DispatchQueue.main.async { AppActions.perform(.featureUpdateAccountBirthday, context, Date(timeIntervalSince1970: seconds)) }
                }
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
        
        let title: String
        switch type {
        case .premium:
            title = L.premium.giftTitle
        case .stars:
            title = L.stars.giftTitle
        case .both:
            title = L.gifting.title
        }
        
        let source: PeerPickerSource = .contacts(settings: [.contacts, .remote, .excludeBots], blocks: blocks, defaultSelected: selected, topAction: additionTopItem, isLookSavedMessage: false, savedStatus: L.premium.giftContactSelectionBuySelf)
        let confirmation: ([PeerId]) -> Signal<Bool, NoError> = { peerIds in
            switch type {
            case .premium:
                LoomScreens.open("premium.gifting", context: context, native: ["order": PremiumGiftOrder(context: context, recipients: peerIds)])
            case .stars:
                let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerIds[0])) |> deliverOnMainQueue
                _ = signal.start(next: { peer in
                    if let peer, let controller = LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.gift(peer)]) {
                        LoomScreens.present(controller, for: context.hostWindow)
                    }
                })
            case .both:
                let birthday = birthdays.contains { $0.peer.id == peerIds[0] }
                LoomScreens.open("stars.gifting", context: context, native: ["peerId": peerIds[0], "birthday": birthday], presentation: .modal)
            }
            return .single(false)
        }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { LoomPeerPicker.present(window: context.hostWindow, context: context, title: title, source: source, limit: limit, confirmation: confirmation, selectedPeerIds: Set(selected)) }
    })
}
