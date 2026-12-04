import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import SwiftSignalKit
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram

public enum ContactsLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.contacts])
        libraries.implement("contacts.formatPhone") { [weak context] args in
            let number = args[0].text.filter { "0123456789+ ".contains($0) }
            guard !number.isEmpty, let context else { return .string(number) }
            return .string(AppActions.perform(.chatListFormatPhoneNumber, context, number) ?? number)
        }
        return libraries
    }

    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("contacts.importPhone") { args, call, _ in
            guard case let .record(request) = args[1], let id = request["id"],
                  let firstName = request["firstName"]?.asString,
                  let lastName = request["lastName"]?.asString,
                  let phone = request["phone"]?.asString,
                  let note = request["note"]?.asString,
                  let context = account(call) else { return {} }
            let event = args[0].text
            var settled = false
            func reply(_ peerId: PeerId?, cancelled: Bool = false) {
                guard !settled else { return }
                settled = true
                call.send(event, [id, peerId.map { .string(String($0.toInt64())) } ?? .null, .bool(cancelled)])
            }

            let entities = LoomRichText.messageEntities(note, request["noteEntities"])
            let signal = context.engine.contacts.importContact(firstName: firstName, lastName: lastName, phoneNumber: phone, noteText: note, noteEntities: entities)
            |> deliverOnMainQueue
            |> afterDisposed {
                DispatchQueue.main.async { reply(nil, cancelled: true) }
            }
            let disposable = showModalProgress(signal: signal, for: context.window).start(next: { peerId in
                reply(peerId)
            })
            return {
                settled = true
                disposable.dispose()
            }
        }
    }

    private static func account(_ call: LoomCall) -> (any AccountContextProtocol)? {
        guard let view = call.origin as? NSView else { return nil }
        return LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol
    }
}
