import AlertsUI
import Foundation
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit
import TelegramUtils

enum UsernameLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let peerId = context.peerId
        libraries.implementSource("usernames.list") { _, _, update in
            let disposable = (context.account.viewTracker.peerView(peerId) |> deliverOnMainQueue).start(next: { view in
                guard let peer = view.peers[peerId] else { return }
                update(list(username: peer.username ?? "", usernames: peer.usernames))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("usernames.check") { args, _, update in
            guard let name = args.first?.asString else {
                update(.record(["state": .string("none")]))
                return {}
            }
            update(state("none", name))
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
            let current = context.account.postbox.transaction { transaction -> [TelegramPeerUsername] in
                transaction.getPeer(peerId)?.usernames ?? []
            }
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
            "ready": .bool(true),
            "username": .string(username),
            "items": .list(usernames.map { item in
                .record([
                    "id": .string(item.username),
                    "username": .string(item.username),
                    "active": .bool(item.flags.contains(.isActive)),
                    "editable": .bool(item.flags.contains(.isEditable)),
                ])
            }),
        ])
    }

    static func checked(_ status: AddressNameValidationStatus, name: String) -> Value {
        switch status {
        case let .availability(availability):
            switch availability {
            case .available:
                return state("success", name, availability: "available")
            case .invalid:
                return state("fail", name, format: "invalidCharacters", availability: "invalid")
            case .taken:
                return state("fail", name, availability: "taken")
            case .purchaseAvailable:
                return state("fail", name, availability: "purchaseAvailable")
            }
        case let .invalidFormat(error):
            if name.isEmpty {
                return state("none", name)
            }
            return state("fail", name, format: format(error), availability: "invalid")
        case .checking:
            return state("progress", name)
        }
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

    private static func state(_ state: String, _ name: String, format: String = "", availability: String = "") -> Value {
        .record(["state": .string(state), "username": .string(name), "format": .string(format), "availability": .string(availability)])
    }
}
