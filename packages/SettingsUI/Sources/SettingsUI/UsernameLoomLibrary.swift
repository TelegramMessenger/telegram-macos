import AlertsUI
import Foundation
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum UsernameLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let peerId = context.peerId
        libraries.implementSource("usernames.list") { _, _, update in
            let disposable = (context.engine.usernamePeer(peerId) |> deliverOnMainQueue).start(next: { peer in
                guard let peer else { return }
                update(list(username: peer.username ?? "", usernames: peer.usernames))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("usernames.check") { args, _, update in
            guard let name = args.first?.asString else {
                update(.null)
                return {}
            }
            update(.record(["username": .string(name)]))
            let disposable = (context.engine.peers.validateAddressNameInteractive(domain: .account, name: name) |> deliverOnMainQueue).start(next: { status in
                update(checked(status, name: name))
            })
            return { disposable.dispose() }
        }
        libraries.implement("usernames.filter") { args in
            .string(filter(args.first?.text ?? ""))
        }
        libraries.implementAction("usernames.save") { args, _ in
            _ = context.engine.peers.updateAddressName(domain: .account, name: args.first?.text ?? "").start()
        }
        libraries.implementAction("usernames.setActive") { args, _ in
            guard args.count > 1, let name = args[0].asString else { return }
            _ = context.engine.peers.toggleAddressNameActive(domain: .account, name: name, active: args[1].isTruthy).start()
        }
        libraries.implementAction("usernames.reorder") { args, _ in
            guard case let .list(values)? = args.first else { return }
            let current = context.engine.usernamesForReordering(peerId)
            let names = values.compactMap { $0.asString }
            _ = (current |> castError(ReorderAddressNamesError.self) |> mapToSignal { usernames -> Signal<Void, ReorderAddressNamesError> in
                let ordered = names.compactMap { name in usernames.first(where: { $0.username == name }) }
                return context.engine.peers.reorderAddressNames(domain: .account, names: ordered)
            }).start()
        }
        libraries.implementAction("usernames.fragment") { args, _ in
            guard let name = args.first?.asString else { return }
            LinkHooks.shared.openExternalLink("fragment.com/username/\(name)", false)
        }
        return libraries
    }

    static func filter(_ value: String) -> String {
        var set = CharacterSet.alphanumerics
        set.insert("_")
        return value.trimmingCharacters(in: set.inverted)
    }

    static func list(username: String, usernames: [TelegramPeerUsername]) -> Value {
        .record([
            "username": .string(username),
            "items": .list(usernames.map { item in
                .record([
                    "username": .string(item.username),
                    "active": .bool(item.flags.contains(.isActive)),
                    "editable": .bool(item.flags.contains(.isEditable)),
                ])
            }),
        ])
    }

    static func checked(_ status: AddressNameValidationStatus, name: String) -> Value {
        var fields: [String: Value] = ["username": .string(name)]
        switch status {
        case .checking:
            fields["kind"] = .string("checking")
        case let .invalidFormat(error):
            fields["kind"] = .string("invalidFormat")
            fields["format"] = .string(format(error))
        case let .availability(availability):
            fields["kind"] = .string("availability")
            fields["availability"] = .string(availabilityCode(availability))
        }
        return .record(fields)
    }

    private static func format(_ error: AddressNameFormatError) -> String {
        switch error {
        case .startsWithUnderscore: return "underscoreStart"
        case .endsWithUnderscore: return "underscoreEnd"
        case .startsWithDigit: return "digitStart"
        case .invalidCharacters: return "invalidCharacters"
        case .tooShort: return "tooShort"
        }
    }

    private static func availabilityCode(_ availability: AddressNameAvailability) -> String {
        switch availability {
        case .available: return "available"
        case .invalid: return "invalid"
        case .taken: return "taken"
        case .purchaseAvailable: return "purchaseAvailable"
        }
    }
}

private extension TelegramEngine {
    func usernamePeer(_ peerId: PeerId) -> Signal<Peer?, NoError> {
        account.viewTracker.peerView(peerId)
        |> map { $0.peers[peerId] }
    }

    func usernamesForReordering(_ peerId: PeerId) -> Signal<[TelegramPeerUsername], NoError> {
        account.postbox.transaction { transaction in
            transaction.getPeer(peerId)?.usernames ?? []
        }
    }
}
