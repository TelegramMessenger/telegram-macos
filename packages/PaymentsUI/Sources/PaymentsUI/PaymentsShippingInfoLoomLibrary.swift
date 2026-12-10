import Foundation
import AppKit
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum PaymentsShippingInfoLoomLibrary {
    final class ValidationResult {
        fileprivate var validated: (id: Int, info: BotPaymentRequestedInfo, result: BotPaymentValidatedFormInfo)?

        func deliver(_ value: Value, to completion: (BotPaymentRequestedInfo, BotPaymentValidatedFormInfo) -> Void) {
            guard let validated, value.asInt == validated.id else { return }
            self.validated = nil
            completion(validated.info, validated.result)
        }
    }

    static func initialInfo(invoice: BotPaymentInvoice, formInfo: BotPaymentRequestedInfo, field: String) -> Value {
        let requested = invoice.requestedFields
        let address = formInfo.shippingAddress.map { address in
            Value.record([
                "streetLine1": .string(address.streetLine1), "streetLine2": .string(address.streetLine2),
                "city": .string(address.city), "state": .string(address.state),
                "countryIso2": .string(address.countryIso2), "postCode": .string(address.postCode),
            ])
        }
        return .record([
            "requested": .record([
                "address": .bool(requested.contains(.shippingAddress)), "name": .bool(requested.contains(.name)),
                "email": .bool(requested.contains(.email)), "phone": .bool(requested.contains(.phone)),
            ]),
            "address": address ?? .null,
            "name": formInfo.name.map(Value.string) ?? .null,
            "email": formInfo.email.map(Value.string) ?? .null,
            "phone": formInfo.phone.map(Value.string) ?? .null,
            "field": .string(field),
        ])
    }

    static func focus(_ args: [Value], _ call: LoomCall) {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view),
              let id = args.first?.asString else { return }
        DispatchQueue.main.async { [weak screen] in
            guard let view = screen?.loomView, view.window != nil else { return }
            view.reveal(id: id, animated: false, flash: false)
            view.focusField(id: id)
        }
    }

    static func make(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, initial: Value, result: ValidationResult) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.shippingInfo])
        libraries.implementSource("shippingInfo.initial") { _, _, update in
            update(initial)
            return {}
        }
        libraries.implementSource("shippingInfo.countries") { _, _, update in
            update(PaymentsCardLoomLibrary.billingCountries())
            return {}
        }
        libraries.implementAction("shippingInfo.pickCountry", PaymentsCardLoomLibrary.pickCountry(context: context))
        libraries.implementAction("shippingInfo.focus", focus)
        libraries.implementSource("shippingInfo.validate") { [weak context] args, call, update in
            guard let context, case let .record(request)? = args.first,
                  let id = request["id"]?.asInt, case let .record(fields)? = request["info"] else { return {} }

            let info = requestedInfo(fields)
            let saveInfo = request["saveInfo"]?.isTruthy == true
            let view = call.origin as? NSView
            let screen = view.flatMap { LoomScreenController.owner(of: $0) }
            let window = (view?.window as? Window) ?? context.window
            let analytics = screen?.analyticsContext ?? Analytics.shared.unresolvedContext()
            var cancelled = false
            var finished = false

            func publish(_ status: String, validated: BotPaymentValidatedFormInfo? = nil) {
                guard !cancelled, !finished else { return }
                finished = true
                DispatchQueue.main.async { [weak view] in
                    guard !cancelled, view?.window != nil else { return }
                    if let validated {
                        result.validated = (id, info, validated)
                    }
                    let delivery = analytics.beginPresentation()
                    defer { delivery.end() }
                    update(.record(["id": .int(id), "status": .string(status)]))
                }
            }

            let signal = context.engine.payments.validateBotPaymentForm(saveInfo: saveInfo, source: source, formInfo: info)
                |> deliverOnMainQueue
                |> afterDisposed {
                    DispatchQueue.main.async {
                        publish("cancelled")
                    }
                }
            let validation = showModalProgress(signal: signal, for: window)
            let disposable = analytics.preservingPresentation(validation).start(next: { validated in
                publish("success", validated: validated)
            }, error: { error in
                switch error {
                case .shippingNotAvailable: publish("shippingNotAvailable")
                case .addressStateInvalid: publish("stateInvalid")
                case .addressPostcodeInvalid: publish("postcodeInvalid")
                case .addressCityInvalid: publish("cityInvalid")
                case .nameInvalid: publish("nameInvalid")
                case .emailInvalid: publish("emailInvalid")
                case .phoneInvalid: publish("phoneInvalid")
                case .generic: publish("generic")
                }
            }, completed: {
                publish("cancelled")
            })
            return {
                cancelled = true
                disposable.dispose()
            }
        }
        return libraries
    }

    private static func requestedInfo(_ fields: LoomRecord) -> BotPaymentRequestedInfo {
        let address = fields["address1"]?.asString.map { street in
            BotPaymentShippingAddress(
                streetLine1: street,
                streetLine2: fields["address2"]?.text ?? "",
                city: fields["city"]?.text ?? "",
                state: fields["region"]?.text ?? "",
                countryIso2: fields["country"]?.text ?? "",
                postCode: fields["postcode"]?.text ?? ""
            )
        }
        return BotPaymentRequestedInfo(name: fields["name"]?.asString, phone: fields["phone"]?.asString, email: fields["email"]?.asString, shippingAddress: address)
    }
}
