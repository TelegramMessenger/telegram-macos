import FeatureNavigation
import Foundation
import LoomUI
import TelegramCore
import TelegramEngineBackend
import SwiftSignalKit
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

public func multigift(context: any AccountContextProtocol, type: MultigiftType = .both, selected: [EnginePeer.Id] = [], morphSource: (() -> PlatformHost?)? = nil) {
    
    
    var type = type
    if context.appConfiguration.getBoolValue("stargifts_blocked", orElse: true) {
        type = .premium
    }
    
    let birthdays: Signal<[UIChatListBirthday], NoError> = context.account.stateManager.contactBirthdays |> map {
        return $0.filter {
            $0.value.isEligble
        }
    } |> take(1) |> mapToSignal { values in
        return context.engine.data.get(EngineDataMap(values.keys.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { peers in
            values.compactMap { key, value in
                (peers[key] ?? nil).map { UIChatListBirthday(birthday: value, peer: $0) }
            }
        }
    } |> deliverOnMainQueue
    
    let accountHasBirthday = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.peerId)) |> map { $0 != nil }
    
    _ = combineLatest(queue: .mainQueue(), birthdays, accountHasBirthday).startStandalone(next: { birthdays, accountHasBirthday in
        
        let today = birthdays.filter({ $0.birthday.isToday })
        let tomorrow = birthdays.filter({ $0.birthday.isTomorrow() })
        let yesterday = birthdays.filter({ $0.birthday.isYesterday() })
        let blocks: [PeerPickerBlock] = [(.you, [context.peerId]), (.birthdayToday, today.map { $0.peer.id }), (.birthdayYesterday, yesterday.map { $0.peer.id }), (.birthdayTomorrow, tomorrow.map { $0.peer.id })]
        let addBirthday: PeerPickerTopAction? = accountHasBirthday ? nil : ("addBirthday", { context.addBirthday(height: 310) })
        
        let (limit, purpose): (Int32, String) = switch type {
        case .premium: (10, "gift.premium")
        case .stars: (1, "gift.stars")
        case .both: (1, "gift.any")
        }
        let source: PeerPickerSource = .contacts(settings: [.contacts, .remote, .excludeBots], blocks: blocks, defaultSelected: selected, topAction: addBirthday, isLookSavedMessage: false, savedStatus: L.premium.giftContactSelectionBuySelf)
        let confirmation: ([EnginePeer.Id]) -> Signal<Bool, NoError> = { peerIds in
            switch type {
            case .premium:
                LoomScreens.open("premium.gifting", context: context, native: ["order": PremiumGiftOrder(context: context, recipients: peerIds)])
            case .stars:
                let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerIds[0])) |> deliverOnMainQueue
                _ = signal.start(next: { peer in
                    if let peer { context.showStars(.gift(peer)) }
                })
            case .both:
                let birthday = birthdays.contains { $0.peer.id == peerIds[0] }
                LoomScreens.open("stars.gifting", context: context, native: ["peerId": peerIds[0], "birthday": birthday], presentation: .modal)
            }
            return .single(false)
        }
        _ = LoomModalMorphContext.withSource(morphSource ?? LoomModalMorphContext.current) { LoomPeerPicker.present(window: context.hostWindow, context: context, title: "", source: source, limit: limit, confirmation: confirmation, selectedPeerIds: Set(selected), purpose: purpose) }
    })
}
