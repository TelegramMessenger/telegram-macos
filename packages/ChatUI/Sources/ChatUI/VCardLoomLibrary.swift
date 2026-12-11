import Cocoa
import DocumentXPC
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TGUIKit

public enum VCardLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("vcard.displayText") { args in
            .string(args[0].text.trimmed.fullTrimmed)
        }
        libraries.implementAction("vcard.setTitle") { args, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view),
                  screen.screenId == "chat.vcard", let title = args.first?.asString else { return }
            screen.titleText = title
            screen.hostModal?.modal?.updateHeader(animated: false)
        }
        libraries.implementAction("vcard.copy") { args, _ in
            copyToClipboard(args[0].text)
        }
    }

    static func make(arguments: LoomScreenArguments) -> LoomLibraries? {
        guard let vCard = arguments.native("vCard", as: DocumentContact.self) else {
            return nil
        }
        let updates = arguments.native("updates", as: Signal<DocumentContact, NoError>.self)
        return details(vCard, updates: updates)
    }

    static func details(_ initial: DocumentContact, updates: Signal<DocumentContact, NoError>?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.vcard])
        libraries.implementSource("vcard.details") { _, call, update in
            if call.current == .null, initial.isValid {
                update(value(initial))
            }
            guard let updates else { return {} }
            let disposable = (updates |> deliverOnMainQueue).start(next: { card in
                if card.isValid {
                    update(value(card))
                }
            })
            return { disposable.dispose() }
        }
        return libraries
    }

    private static let birthdayLock = NSLock()
    private static let birthdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        return formatter
    }()

    static func formatBirthday(_ components: DateComponents) -> String? {
        guard let date = Calendar.current.date(from: components) else { return nil }
        birthdayLock.lock()
        defer { birthdayLock.unlock() }
        return birthdayFormatter.string(from: date)
    }

    private static func value(_ card: DocumentContact) -> Value {
        let birthday: Value = card.birthday.flatMap(formatBirthday).map(Value.string) ?? .null
        return .record([
            "fields": .list(card.fields.map { field in
                .record([
                    "id": .string(field.identifier),
                    "kind": .string(field.kind.rawValue),
                    "label": field.label.map(Value.string) ?? .null,
                    "value": .string(field.value),
                ])
            }),
            "organization": .string(card.organizationName),
            "jobTitle": .string(card.jobTitle),
            "birthday": birthday,
        ])
    }
}
