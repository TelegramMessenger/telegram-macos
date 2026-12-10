import Cocoa
import InputDataUI
import InputTextView
import InputView
import LoomCore
import PhoneNumberUtils
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public enum NewContactLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("contacts.candidate") { args, call, update in
            guard let screen = owner(call), let context = screen.account as? any AccountContextProtocol,
                  let id = args.first?.asString.flatMap(Int64.init) else { return {} }
            let peerId = PeerId(id)
            let avatars: LoomPeerAvatars
            if let existing = screen.images as? LoomPeerAvatars {
                avatars = existing
            } else {
                avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
            }
            let candidate = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                                                          TelegramEngine.EngineData.Item.Peer.PeerSettings(id: peerId))
            let disposable = (candidate |> deliverOnMainQueue).start(next: { peer, settings in
                guard case let .user(user)? = peer else {
                    update(.null)
                    return
                }
                avatars.update([user])
                update(.record([
                    "firstName": user.firstName.map(Value.string) ?? .null,
                    "lastName": user.lastName.map(Value.string) ?? .null,
                    "phone": user.phone.map(Value.string) ?? .null,
                    "displayPhone": user.phone.map { .string(formatPhoneNumber($0)) } ?? .null,
                    "avatar": .string(LoomPeerAvatars.name(peerId)),
                    "addExceptionWhenAddingContact": .bool(settings?.contains(.addExceptionWhenAddingContact) == true),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("contacts.add") { args, call in
            guard args.count >= 7 else { return }
            let event = args[0].text
            guard let context = owner(call)?.account as? any AccountContextProtocol,
                  let id = args[1].asString.flatMap(Int64.init) else {
                call.send(event, [.string("failed")])
                return
            }
            let noteText = args[5].text
            let noteEntities = LoomRichText.messageEntities(noteText, args.count > 7 ? args[7] : nil)
            let window = context.window
            let resolved = Atomic(value: false)
            let request = context.engine.contacts.addContactInteractively(
                peerId: PeerId(id), firstName: args[2].text, lastName: args[3].text, phoneNumber: args[4].text,
                noteText: noteText, noteEntities: noteEntities, addToPrivacyExceptions: args[6].isTruthy
            ) |> deliverOnMainQueue |> afterDisposed {
                if !resolved.swap(true) { call.send(event, [.string("cancelled")]) }
            }
            _ = showModalProgress(signal: request, for: window).startStandalone(error: { _ in
                if !resolved.swap(true) { call.send(event, [.string("failed")]) }
            }, completed: { [weak window] in
                guard !resolved.swap(true) else { return }
                call.send(event, [.string("saved")])
                DispatchQueue.main.async { [weak window] in
                    guard let window else { return }
                    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 2.0).startStandalone()
                }
            })
        }
    }

    private static func owner(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
    }
}
