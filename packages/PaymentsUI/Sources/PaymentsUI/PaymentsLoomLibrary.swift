import TelegramCore
import LoomCore
import LoomTelegram

enum PaymentsLoomLibrary {
    static func make(form: BotPaymentForm, methods: [BotCheckoutPaymentMethod], select: @escaping (BotPaymentSavedCredentials) -> Void, addNew: @escaping () -> Void, addPaymentMethod: @escaping (String, BotPaymentForm) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.payments])
        let rows: Value = .list(methods.enumerated().map { index, method in
            let kind: String
            switch method {
            case .savedCredentials: kind = "savedCard"
            case .other: kind = "provider"
            case .webToken: kind = "webToken"
            }
            return .record(["id": .int(index), "title": .string(method.title), "kind": .string(kind)])
        })
        libraries.implementSource("payments.methods") { _, _, update in
            update(rows)
            return {}
        }
        libraries.implementAction("payments.selectSavedCard") { args, _ in
            guard let index = args.first?.asInt, methods.indices.contains(index),
                  case let .savedCredentials(credentials) = methods[index] else { return }
            select(credentials)
        }
        libraries.implementAction("payments.openProvider") { args, _ in
            guard let index = args.first?.asInt, methods.indices.contains(index),
                  case let .other(method) = methods[index] else { return }
            addPaymentMethod(method.url, form)
        }
        libraries.implementAction("payments.addCard") { _, _ in
            addNew()
        }
        return libraries
    }
}
