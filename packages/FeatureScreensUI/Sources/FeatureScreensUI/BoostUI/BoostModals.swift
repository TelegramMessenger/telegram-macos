import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

final class BoostsOverview: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, peer: EngineRawPeer, boosts: ChannelBoostStatus, arguments: LoomScreenArguments

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peer = arguments.native("peer", as: EngineRawPeer.self),
              let boosts = arguments.native("boosts", as: ChannelBoostStatus.self) else { return nil }
        (self.context, self.peer, self.boosts, self.arguments) = (context, peer, boosts, arguments)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let myStatus: MyBoostStatus? = arguments.native("myStatus"), source: BoostChannelSource = arguments.native("source") ?? .basic
        (screen.images as? LoomPeerAvatarSource)?.update([peer]); screen.environment = InputDataUIHooks.loomEnvironment(arguments.native("theme") ?? theme)
        let location: String? = if case let .peer(id)? = context.openChatLocation { String(id.toInt64()) } else { nil }
        let facts = BoostOverviewFacts(
            peer: .init(id: String(peer.id.toInt64()), channelId: String(peer.id.id._internalGetInt64Value()), username: peer.addressName, title: peer.displayTitle,
                        compactTitle: peer.compactDisplayTitle, group: peer.isGroup || peer.isSupergroup, creator: peer.groupAccess.isCreator),
            target: source.facts, location: location, infoOnly: arguments.native("infoOnly") ?? false, onlyFeatures: arguments.native("onlyFeatures") ?? false,
            linkPrefix: context.meUrlPrefix, colorLevels: context.peerNameColors.displayOrder.map { context.peerNameColors.nameColorsChannelMinRequiredBoostLevel[$0] })
        screen.state.merge(["status": BoostStatusFacts.value(boosts, myStatus), "facts": facts.loomValue]) { $1 }
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .boost(inputPeer, inputSlot) = write.fields else { return false }
        if let target = backend.peerId(inputPeer), let slot = Int32(exactly: inputSlot) {
            backend.complete(call, backend.engine.peers.applyChannelBoost(peerId: target, slots: [slot]) |> take(1) |> mapToSignal { updated -> AppValueSignal in
                guard let updated else { return .single(.null) }
                return backend.engine.peers.getChannelBoostStatus(peerId: target) |> then(.single(nil)) |> take(1) |> map { BoostStatusFacts.value($0, updated) }
            }, value: { $0 })
        } else {
            call.reply(.null)
        }
        return true
    }
}

final class BoostReassignPage: LoomBoundLibrary, LoomPageBackend {
    private var shownBoosts: [MyBoostStatus.Boost] = []

    init?(_ arguments: LoomScreenArguments) { guard arguments.context != nil else { return nil } }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .myBoosts = read.fields else { return nil }
        return (combineLatest(backend.engine.peers.getMyBoostStatus(), backend.hooks.visibility |> take(1)) |> deliverOnMainQueue).start(next: { [weak self, weak backend] status, visibility in
            let boosts = (status?.boosts ?? []).filter { $0.peer.map { visibility.allowsActivity(from: $0.id) } ?? true }
            self?.shownBoosts = boosts
            let slots: [Value] = boosts.map { boost in
                let fields: [String: Value] = ["slot": .integer(boost.slot), "expires": .integer(boost.expires), "cooldownUntil": .optionalInt(boost.cooldownUntil)]
                guard let peer = boost.peer else { return .record(fields) }
                return LoomAppDataInviteRecords.peerName(peer, id: peer.id.toInt64(), avatar: peer.id.avatarName, fields: fields.merging(["peerId": .peerKey(peer.id)]) { own, _ in own })
            }
            emit(LoomAppDataUpdate(.record(["ready": true, "timeDifference": .double(backend?.hooks.context?.timeDifference ?? 0), "slots": .list(slots)]), native: boosts.compactMap { $0.peer?._asPeer() }))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .applyBoosts(inputPeer, inputSlots) = write.fields else { return false }
        let slots = inputSlots.compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
        let now = backend.hooks.serverNow, shown = shownBoosts
        guard let target = backend.peerId(inputPeer), !slots.isEmpty,
              slots.allSatisfy({ slot in shown.contains { $0.slot == slot && $0.peer != nil && LoomServerClock.boostIsReady(cooldownUntil: $0.cooldownUntil, now: now) } }) else {
            call.reply(false)
            return true
        }
        backend.complete(call, backend.engine.peers.applyChannelBoost(peerId: target, slots: slots) |> map { $0 != nil } |> then(.single(false)) |> take(1), value: Value.bool)
        return true
    }
}

private struct BoostStatusFacts: LoomEncodableRecord {
    struct Slot: Encodable { let id: Int32, peerId: String? }
    let level, count, floor, next: Int?, boosted: Bool?, slots: [Slot]
    static func value(_ status: ChannelBoostStatus?, _ mine: MyBoostStatus?) -> Value {
        BoostStatusFacts(level: status?.level, count: status?.boosts, floor: status?.currentLevelBoosts, next: status?.nextLevelBoosts, boosted: status?.boostedByMe,
                         slots: (mine?.boosts ?? []).map { Slot(id: $0.slot, peerId: $0.peer.map { String($0.id.toInt64()) }) }).loomValue
    }
}

private struct BoostOverviewFacts: LoomEncodableRecord {
    struct Peer: Encodable { let id, channelId: String, username: String?, title, compactTitle: String, group, creator: Bool }
    struct Target: Encodable { let kind: String, amount: Int32 }
    let peer: Peer, target: Target, location: String?, infoOnly, onlyFeatures: Bool, linkPrefix: String, colorLevels: [Int32?]
}

private extension BoostChannelSource {
    var facts: BoostOverviewFacts.Target {
        let (kind, amount): (String, Int32) = switch self {
        case let .nameColor(v): ("nameColor", v) case let .nameIcon(v): ("nameIcon", v) case let .profileColor(v): ("profileColor", v)
        case let .profileIcon(v): ("profileIcon", v) case let .emojiStatus(v): ("emojiStatus", v) case let .emojiPack(v): ("emojiPack", v)
        case let .wallpaper(v): ("wallpaper", v) case let .autotranslation(v): ("autotranslation", v) case let .noAds(v): ("noAds", v)
        case let .unblockText(v): ("unblockText", v) case let .unblockSlowmode(v): ("unblockSlowmode", v)
        case let .reactions(v): ("reactions", v) case .basic: ("basic", 0) case .story: ("story", 0) case .wearStatus: ("wearStatus", 0)
        }
        return .init(kind: kind, amount: amount)
    }
}
