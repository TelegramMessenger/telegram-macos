import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend

extension CreationPhoto: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .privacyTimer else { return nil }
        return (backend.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { settings in
            let timeout = settings.messageAutoremoveTimeout
            emit(LoomAppDataUpdate(["available": .bool(timeout != nil), "timeout": .integer(timeout ?? 0)]))
        }).dispose
    }

    func perform(_: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let peers = backend.engine.peers, created: Signal<PeerId, Value>
        switch write.fields {
        case let .createChannel(title, about, username):
            created = peers.createChannel(title: title, description: about.isEmpty ? nil : about) |> mapError(Self.failure) |> mapToSignal { id -> Signal<PeerId, Value> in
                guard !username.isEmpty else { return .single(id) }
                return peers.updateAddressName(domain: .peer(id), name: username) |> map { _ in id } |> `catch` { _ in .single(id) }
            }
        case let .createGroup(title, ids, timer, username, forum, supergroup):
            let members = ids.compactMap { backend.peerId($0.text) }, period = timer.asInt.flatMap(Int32.init(exactly:))
            guard supergroup else {
                created = peers.createGroup(title: title, peerIds: members, ttlPeriod: period) |> mapError(Self.failure) |> deliverOnMainQueue |> mapToSignal { [context] group -> Signal<PeerId, Value> in
                    guard let group else { return .fail("failed") }
                    MemberInviteFailure(group.result.forbiddenPeers.map { ($0.peer.id, .restricted($0)) }).show(for: group.peerId, context: context)
                    return .single(group.peerId)
                }
                break
            }
            let name = username.isEmpty ? nil : username, categories = context.peerChannelMemberCategoriesContextsManager
            created = peers.createSupergroup(title: title, description: nil, username: name, isForum: forum, ttlPeriod: period) |> mapError(Self.failure) |> beforeNext { [context] id in
                if let name { _ = peers.updateAddressName(domain: .peer(id), name: name).startStandalone() }
                if !members.isEmpty { _ = categories.addMembersAllowPartial(peerId: id, memberIds: members).startStandalone(next: { MemberInviteFailure($0).show(for: id, context: context) }) }
            }
        default: return false
        }
        call.complete(created |> then(.fail("failed")) |> take(1), value: { .peerKey($0) }, error: { $0 })
        return true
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

    func observe(_: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { nil }
    func perform(_: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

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
