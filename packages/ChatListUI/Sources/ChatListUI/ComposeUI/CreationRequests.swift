import InputDataUI
import Localization
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend

extension CreationPhoto: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if case let .names(inputIds) = read.fields {
            let accountPeerId = backend.engine.account.peerId, ids = [accountPeerId] + inputIds.compactMap { backend.peerId($0.text) }
            return (combineLatest(backend.engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))), backend.hooks.visibility) |> take(1) |> deliverOnMainQueue).start(next: { peers, visibility in
                guard peers.first.flatMap({ $0 })?.id == accountPeerId else { return emit(LoomAppDataUpdate([])) }
                emit(LoomAppDataUpdate(.list(peers.compactMap { $0.flatMap { $0.id == accountPeerId || visibility.isVisible($0.id) ? LoomAppDataInviteRecords.peerName($0, id: $0.id.toInt64(), avatar: $0.id.avatarName) : nil } })))
            }).dispose
        }
        if case let .publicChannels(required) = read.fields {
            let records = LoomAppDataRecords(accountPeerId: backend.engine.account.peerId)
            return ((required ? .single([]) |> then(backend.publicChannelsAtLimit()) : .single([])) |> deliverOnMainQueue).start(next: { peers in
                emit(LoomAppDataUpdate(["ready": true, "requiresUsername": .bool(required), "channels": .list(peers.map { peer in records.peer(peer, presence: nil) {
                    if case let .channel(channel) = peer { $0["created"] = .integer(channel.creationDate) }
                    $0["username"] = .optionalString(peer.addressName)
                } })], native: peers.map { $0._asPeer() }))
            }).dispose
        }
        guard read.operation == .privacyTimer else { return nil }
        return (backend.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { settings in
            let timeout = settings.messageAutoremoveTimeout
            emit(LoomAppDataUpdate(["available": .bool(timeout != nil), "timeout": .integer(timeout ?? 0)]))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let peers = backend.engine.peers, created: Signal<EnginePeer.Id, Value>
        switch write.fields {
        case let .createChannel(title, about, username):
            created = peers.createChannel(title: title, description: about.isEmpty ? nil : about) |> mapError(Self.failure) |> mapToSignal { id -> Signal<EnginePeer.Id, Value> in
                guard !username.isEmpty else { return .single(id) }
                return peers.updateAddressName(domain: .peer(id), name: username) |> map { _ in id } |> deliverOnMainQueue |> `catch` { [context = self.context] _ in
                    Self.linkRefused(id, translate(key: "Groups.Actions.ChannelUsernameUnavailable", [title, username]), isChannel: true, context)
                    return .single(id)
                }
            }
        case let .createGroup(title, ids, timer, username, forum, supergroup):
            let members = ids.compactMap { backend.peerId($0.text) }, period = timer.asInt.flatMap(Int32.init(exactly:))
            guard supergroup else {
                created = peers.createGroup(title: title, peerIds: members, ttlPeriod: period) |> mapError(Self.failure)
                |> beforeNext { [weak self] in self?.missing = $0?.result.forbiddenPeers.map { ($0.peer.id, .restricted($0)) } ?? [] }
                |> mapToSignal { result -> Signal<EnginePeer.Id, Value> in result.map { .single($0.peerId) } ?? .fail("failed") }
                break
            }
            let name = username.isEmpty ? nil : username, context = context, categories = context.peerChannelMemberCategoriesContextsManager
            created = peers.createSupergroup(title: title, description: nil, username: name, isForum: forum, ttlPeriod: period) |> mapError(Self.failure) |> beforeNext { id in
                if let name { _ = (peers.updateAddressName(domain: .peer(id), name: name) |> deliverOnMainQueue).startStandalone(error: { _ in Self.linkRefused(id, L.unscoped.unknownError, isChannel: false, context) }) }
                if !members.isEmpty { _ = categories.addMembersAllowPartial(peerId: id, memberIds: members).startStandalone(next: { context.openPrivacyLimited(id, $0) }) }
            }
        default: return false
        }
        call.complete(created |> then(.fail("failed")) |> take(1), value: { .peerKey($0) }, error: { $0 })
        return true
    }

    private static func linkRefused(_ id: EnginePeer.Id, _ text: String, isChannel: Bool, _ context: any AccountContextProtocol) {
        LoomAppUI.info(text, for: context.window) { _ in
            let state: [String: Value] = ["peerId": .string(String(id.toInt64())), "isChannel": .bool(isChannel)]
            guard let page = LoomScreens.controller("channel.visibility", context: context, state: state) as? LoomScreenController else { return }
            page.onResult = { [weak page] _ in page?.navigationController?.back() }
            context.bindings.rootNavigation().push(page)
        }
    }

    private static func failure(_ error: CreateChannelError) -> Value {
        switch error {
        case .tooMuchJoined: "limit"
        case let .serverProvided(text): ["message": .string(text)]
        default: "failed"
        }
    }

    private static func failure(_ error: CreateGroupError) -> Value {
        switch error {
        case .privacy: "privacy"
        case .tooMuchJoined: "limit"
        case let .serverProvided(text): ["message": .string(text)]
        default: "failed"
        }
    }
}

final class BotCreation: LoomBoundLibrary, LoomPageBackend {
    init?(_: LoomScreenArguments) {}

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .botUsername(name, _) = read.fields else { return nil }
        emit(LoomAppDataUpdate(["username": .string(name), "status": "checking"]))
        return (backend.engine.peers.checkBotUsername(name) |> delay(0.3, queue: .concurrentDefaultQueue()) |> deliverOnMainQueue).start(next: { result in
            let (status, limit): (Value, Value) = switch result {
            case .available: ("valid", .null)
            case .invalid, .purchaseAvailable: ("invalid", .null)
            case .taken: ("taken", .null)
            case .suffixNotAllowed: ("suffixNotAllowed", .null)
            case .premiumRequired: ("premiumRequired", .null)
            case let .suffixLimitExceeded(value): ("suffixLimit", .optionalInt(value))
            }
            emit(LoomAppDataUpdate(["username": .string(name), "status": status, "limit": limit]))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .createBot(key, name, username, viaDeeplink) = write.fields, let manager = backend.peerId(key) else { return false }
        let created = backend.engine.peers.createBot(name: name, username: username, managerPeerId: manager, viaDeeplink: viaDeeplink)
        call.waiveTimeout()
        backend.whenVisible(manager, otherwise: { call.fail("hidden") }) {
            call.complete(created |> take(1), value: { .peerKey($0.id) }, error: { error in
                switch error {
                case .limitExceeded: "limitExceeded"
                case .occupied: "taken"
                case .suffixNotAllowed: "suffixNotAllowed"
                case .premiumRequired: "premiumRequired"
                case let .suffixLimitExceeded(limit): ["code": "suffixLimit", "limit": .optionalInt(limit)]
                case .generic: "failed"
                }
            })
        }
        return true
    }
}
