import AppAnalytics
import Cocoa
import InputDataUI
import InAppSettings
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PaymentsCheckoutLoomLibrary {
    static func make(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext, completion: ((PaymentCheckoutCompletionStatus) -> Void)?) -> (state: [String: Value], libraries: LoomLibraries, images: LoomMediaImages, analyticsContext: AnalyticsContext, onResult: (Value) -> Void) {
        let analytics: AnalyticsContext
        if case let .message(id) = source {
            analytics = analyticsContext.restricting(peerId: id.peerId)
        } else {
            analytics = analyticsContext
        }

        let libraries = presentationLibraries(context: context)
        let checkout = Checkout(context: context, source: source, analytics: analytics)
        libraries.implementSource("checkout.form") { _, _, update in
            checkout.load(update)
        }
        libraries.implementAction("checkout.editInfo") { args, call in checkout.editInfo(args[0].text, call: call) }
        libraries.implementAction("checkout.pickShipping") { _, call in checkout.pickShipping(call: call) }
        libraries.implementAction("checkout.pickMethod") { args, call in checkout.pickMethod(args[0].text, call: call) }
        libraries.implementAction("checkout.saveMethod") { args, _ in checkout.saveMethod(version: args[0].asInt) }
        libraries.implementAction("checkout.prepare") { args, call in checkout.prepare(event: args[0].text, call: call) }
        libraries.implementAction("checkout.password") { args, call in
            checkout.password(event: args[0].text, title: args[1].text, description: args[2].text, call: call)
        }
        libraries.implementAction("checkout.submit") { args, call in
            checkout.submit(event: args[0].text, tip: args[1].asInt.map(Int64.init), acceptLiability: args[2].isTruthy, call: call)
        }
        libraries.implementAction("checkout.verify") { args, call in
            checkout.verify(event: args[0].text, url: args[1].text, call: call)
        }
        let preview = preview(context: context, invoice: invoice)
        var callback = completion
        return (preview.state, libraries, preview.images, analytics, { result in
            guard let status = PaymentCheckoutCompletionStatus(rawValue: result.text) else { return }
            let delivery = analytics.beginPresentation()
            defer { delivery.end() }
            let deliver = callback
            callback = nil
            deliver?(status)
        })
    }

    static func presentationLibraries(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.checkout, LoomTelegramLibraries.contacts])
        libraries.implement("contacts.formatPhone") { [weak context] args in
            let number = args[0].text
            guard !number.isEmpty, let context else { return .string(number) }
            return .string(AppActions.perform(.paymentsFormatPhoneNumber, context, number) ?? number)
        }
        libraries.implement("checkout.previewSpans") { args in
            let hooks = LinkHooks.shared
            let links = hooks.globalLinkExecutor()
            let segments: [(String, Bool, String)] = [
                (args[0].text, true, "text"),
                ("\n" + args[1].text + "\n", false, "text"),
                (args[2].text, false, "secondary")
            ]
            return .list(segments.flatMap { text, bold, color -> [Value] in
                let attributed = NSMutableAttributedString(string: text, font: bold ? .medium(.text) : .normal(.text))
                hooks.detectLinks(attributed, [.Links])
                var spans: [Value] = []
                attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
                    let link = value.flatMap(links.resolveLink)
                    spans.append(.record([
                        "text": .string((text as NSString).substring(with: range)),
                        "weight": bold ? .string("medium") : .null,
                        "color": .string(link == nil ? color : "link"),
                        "link": link.map(Value.string) ?? .null
                    ]))
                }
                return spans
            })
        }
        libraries.implement("checkout.termsSpans") { args in
            let parsed = LoomRichMarkdown.parse(args[0].text)
            let text = parsed.string as NSString
            return .list(parsed.runs.map { run in
                .record([
                    "text": .string(text.substring(with: run.range).replacingOccurrences(of: "{merchant}", with: args[1].text)),
                    "weight": run.weight == nil ? .null : .string("medium"),
                    "link": run.link == nil ? .null : args[2],
                    "color": .string(run.link == nil ? "text" : "link")
                ])
            })
        }
        libraries.implement("checkout.tipRows") { args in
            guard let labels = args[0].asList, let width = args[1].asDouble else { return .list([]) }
            var rows: [Value] = []
            var row: [(Int, CGFloat)] = []
            var used: CGFloat = 0
            func appendRow() {
                guard !row.isEmpty else { return }
                let extra = max(0, floor((width - used) / Double(row.count)))
                rows.append(.list(row.map { index, width in
                    .record(["index": .int(index), "width": .double(width + extra)])
                }))
                row.removeAll()
                used = 0
            }
            for (index, label) in labels.enumerated() {
                let text = NSAttributedString(string: label.text, font: .medium(.text))
                let textWidth = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)?.size.width ?? 0
                let minimum = textWidth + 20
                let count = CGFloat(row.count + 1)
                let candidateWidth = max(used + 5 + minimum, count * minimum + (count - 1) * 5)
                if !row.isEmpty && candidateWidth > width { appendRow() }
                if !row.isEmpty { used += 5 }
                row.append((index, minimum))
                used += minimum
            }
            appendRow()
            return .list(rows)
        }
        return libraries
    }

    static func preview(context: any AccountContextProtocol, invoice: TelegramMediaInvoice) -> (state: [String: Value], images: LoomMediaImages) {
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        var state: [String: Value] = ["invoiceTitle": .string(invoice.title), "invoiceDescription": .string(invoice.description)]
        if let photo = invoice.photo {
            let dimensions = photo.dimensions?.size ?? CGSize(width: 200, height: 200)
            let size = dimensions.aspectFitted(CGSize(width: 108, height: 108))
            let account = context.account
            let key = "checkoutInvoice"
            images.update([key: .init(media: invoice, dimensions: dimensions, signal: { scale in
                Signal { subscriber in
                    let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start()
                    let image = chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion)
                    return ActionDisposable {
                        image.dispose()
                        fetch.dispose()
                    }
                }
            })])
            state["photo"] = .record(["image": .string(LoomMediaImages.name(key)), "width": .double(size.width), "height": .double(size.height)])
        }
        return (state, images)
    }

    private final class Checkout {
        let context: any AccountContextProtocol
        let source: BotPaymentInvoiceSource
        let analytics: AnalyticsContext
        let formRequest = MetaDisposable()
        let cachedPassword = MetaDisposable()
        let preparation = MetaDisposable()

        var form: BotPaymentForm?
        var merchant: Peer?
        var info = BotPaymentRequestedInfo(name: nil, phone: nil, email: nil, shippingAddress: nil)
        var validatedInfo: BotPaymentValidatedFormInfo?
        var shipping: BotPaymentShippingOption?
        var method: BotCheckoutPaymentMethod?
        var methodVersion = 0
        var update: ((Value) -> Void)?
        var credentials: BotPaymentCredentials?
        var liabilityPeer: PeerId?
        let submission = CheckoutPaymentSubmission()

        init(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, analytics: AnalyticsContext) {
            self.context = context
            self.source = source
            self.analytics = analytics
        }

        deinit {
            formRequest.dispose()
            cachedPassword.dispose()
            preparation.dispose()
        }

        private func window(_ call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }

        private func present(_ controller: @autoclosure () -> ModalViewController, call: LoomCall) {
            showModal(with: paymentChildController(analyticsContext: analytics, create: controller), for: window(call))
        }

        func load(_ update: @escaping (Value) -> Void) -> () -> Void {
            self.update = update
            let params: [String: Any] = [
                "bg_color": Int32(bitPattern: theme.colors.background.argb),
                "text_color": Int32(bitPattern: theme.colors.text.argb),
                "link_color": Int32(bitPattern: theme.colors.link.argb),
                "button_color": Int32(bitPattern: theme.colors.accent.argb),
                "button_text_color": Int32(bitPattern: theme.colors.underSelectedColor.argb)
            ]
            let context = self.context
            let source = self.source
            let request = context.engine.payments.fetchBotPaymentForm(source: source, themeParams: params)
            |> mapToSignal { form -> Signal<(BotPaymentForm, BotPaymentValidatedFormInfo?, Peer?), BotPaymentFormRequestError> in
                let validated: Signal<BotPaymentValidatedFormInfo?, NoError>
                if let info = form.savedInfo {
                    validated = context.engine.payments.validateBotPaymentForm(saveInfo: true, source: source, formInfo: info)
                    |> map { Optional($0) }
                    |> `catch` { _ in .single(nil) }
                } else {
                    validated = .single(nil)
                }
                let merchant = context.account.postbox.transaction { transaction -> Peer? in
                    form.paymentBotId.flatMap { transaction.getPeer($0) }
                }
                return combineLatest(validated, merchant)
                |> map { (form, $0.0, $0.1) }
                |> castError(BotPaymentFormRequestError.self)
            }
            var received = false
            formRequest.set(analytics.preservingPresentation(request |> take(1) |> deliverOnMainQueue).start(next: { [weak self] form, validated, merchant in
                received = true
                guard let self else { return }
                self.form = form
                self.validatedInfo = validated
                self.merchant = merchant
                self.info = form.savedInfo ?? self.info
                self.method = form.savedCredentials.first.map(BotCheckoutPaymentMethod.savedCredentials)
                self.publish()
            }, error: { _ in
                update(.record(["status": .string("failed")]))
            }, completed: {
                if !received { update(.record(["status": .string("failed")])) }
            }))
            return { [weak self] in
                self?.update = nil
                self?.formRequest.set(nil)
                self?.cachedPassword.set(nil)
                self?.preparation.set(nil)
            }
        }

        private func publish() {
            guard let form else { return }
            func prices(_ items: [BotPaymentPrice]) -> Value {
                .list(items.map { .record(["label": .string($0.label), "amount": .int(Int($0.amount))]) })
            }
            let invoice = form.invoice
            let fields: [(BotPaymentInvoiceFields, String)] = [(.shippingAddress, "address"), (.name, "name"), (.email, "email"), (.phone, "phone")]
            let address = info.shippingAddress.map {
                Value.list([$0.city, $0.streetLine1, $0.streetLine2, $0.state].map(Value.string))
            } ?? .null
            let tip: Value = invoice.tip.map { tip -> Value in .record(["max": .int(Int(tip.max)), "suggested": .list(tip.suggested.map { amount -> Value in .int(Int(amount)) })]) } ?? .null
            let terms: Value = invoice.termsInfo.map { terms -> Value in .record(["url": .string(terms.termsUrl), "recurring": .bool(terms.isRecurrent)]) } ?? .null
            let required: [Value] = fields.compactMap { field -> Value? in invoice.requestedFields.contains(field.0) ? .string(field.1) : nil }
            let infoRecord: Value = .record(["address": address, "name": info.name.map(Value.string) ?? .null, "email": info.email.map(Value.string) ?? .null, "phone": info.phone.map(Value.string) ?? .null])
            let shippingRecord: Value = shipping.map { option -> Value in .record(["title": .string(option.title), "prices": prices(option.prices)]) } ?? .null
            let methodRecord: Value = method.map { selected -> Value in .record(["title": .string(selected.title), "version": .int(methodVersion)]) } ?? .null
            update?(.record([
                "status": .string("ready"),
                "currency": .string(invoice.currency),
                "prices": prices(invoice.prices),
                "tip": tip,
                "terms": terms,
                "merchant": .string(merchant?.displayTitle ?? ""),
                "required": .list(required),
                "info": infoRecord,
                "hasShipping": .bool(validatedInfo?.shippingOptions != nil),
                "shipping": shippingRecord,
                "method": methodRecord
            ]))
        }

        func editInfo(_ field: String, call: LoomCall) {
            guard let form else { return }
            let focus: String?
            switch field {
            case "address": focus = "address1"
            case "name": focus = "name"
            case "email": focus = "email"
            case "phone": focus = "phone"
            default: focus = nil
            }
            let result = PaymentsShippingInfoLoomLibrary.ValidationResult()
            guard let controller = LoomScreens.controller(
                "payments.shippinginfo",
                context: context,
                state: PaymentsShippingInfoLoomLibrary.initialState(invoice: form.invoice, formInfo: info, focus: focus),
                native: ["source": source, "result": result],
                onResult: { [weak self] value in
                    result.deliver(value, to: { info, validated in
                        guard let self else { return }
                        self.info = info
                        self.validatedInfo = validated
                        self.shipping = self.shipping.flatMap { selected in validated.shippingOptions?.first { $0.id == selected.id } }
                        self.credentials = nil
                        self.publish()
                    })
                }
            ) as? ModalViewController else { return }
            present(controller, call: call)
        }

        func pickShipping(call: LoomCall) {
            guard let form, let options = validatedInfo?.shippingOptions else { return }
            let optionValues: [Value] = options.enumerated().map { index, option in
                .record(["id": .int(index), "title": .string(option.title), "prices": .list(option.prices.map { .int(Int($0.amount)) })])
            }
            guard let modal = LoomScreens.controller(
                "payments.shippingmethod",
                context: context,
                state: ["currency": .string(form.invoice.currency), "options": .list(optionValues)],
                onResult: { [weak self] value in
                    guard let index = value.asInt, options.indices.contains(index) else { return }
                    self?.shipping = options[index]
                    self?.credentials = nil
                    self?.publish()
                }
            ) as? ModalViewController else { return }
            present(modal, call: call)
        }

        func pickMethod(_ event: String, call: LoomCall) {
            guard let form else { return }
            let openWeb: (String, BotPaymentForm) -> Void = { [weak self] url, form in
                guard let self, let modal = PaymentWebInteractionController(context: self.context, url: url, intent: .addPaymentMethod { [weak self] token in
                    guard let self else { return }
                    self.setMethod(.webToken(.init(title: token.title, data: token.data, saveOnServer: false)))
                    if form.canSaveCredentials && !form.passwordMissing {
                        call.send(event, [.int(self.methodVersion)])
                    }
                }) else { return }
                self.present(modal, call: call)
            }
            guard let (key, fields, provider) = parseRequestedPaymentMethod(paymentForm: form) else {
                if let url = form.url { openWeb(url, form) }
                return
            }
            var methods: [BotCheckoutPaymentMethod] = []
            for credential in form.savedCredentials where !methods.contains(.savedCredentials(credential)) {
                methods.append(.savedCredentials(credential))
            }
            methods.append(contentsOf: form.additionalPaymentMethods.map(BotCheckoutPaymentMethod.other))
            let addCard: () -> Void = { [weak self] in
                guard let self,
                      let modal = LoomScreens.controller(
                          "payments.card",
                          context: self.context,
                          state: [
                              "hasHolder": .bool(fields.contains(.cardholderName)),
                              "hasCountry": .bool(fields.contains(.country)),
                              "hasZip": .bool(fields.contains(.zipCode)),
                              "passwordMissing": .bool(form.passwordMissing),
                          ],
                          native: [
                              "publishableKey": key,
                              "isTesting": form.invoice.isTest,
                              "provider": provider,
                          ],
                          onResult: { [weak self] result in
                              if let method = PaymentsCardLoomLibrary.method(result) {
                                  self?.setMethod(method)
                              }
                          }
                      ) as? ModalViewController else { return }
                self.present(modal, call: call)
            }
            let selectCard: (BotPaymentSavedCredentials) -> Void = { [weak self] credential in
                self?.setMethod(.savedCredentials(credential))
            }
            if let modal = LoomScreens.modal(
                "payments.selectmethod",
                context: context,
                native: [
                    "form": form,
                    "methods": methods,
                    "select": selectCard,
                    "addNew": addCard,
                    "addPaymentMethod": openWeb,
                ]
            ) {
                present(modal, call: call)
            }
        }

        private func setMethod(_ method: BotCheckoutPaymentMethod) {
            self.method = method
            methodVersion += 1
            credentials = nil
            publish()
        }

        func saveMethod(version: Int?) {
            guard version == methodVersion, case var .webToken(token) = method else { return }
            token.saveOnServer = true
            setMethod(.webToken(token))
        }

        func prepare(event: String, call: LoomCall) {
            credentials = nil
            liabilityPeer = nil
            guard let method else {
                reply(event, "unavailable", call: call)
                return
            }
            switch method {
            case let .savedCredentials(.card(id, title)):
                cachedPassword.set(analytics.preservingPresentation(context.engine.auth.cachedTwoStepPasswordToken() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] token in
                    guard let self else { return }
                    let now = self.context.account.network.getApproximateRemoteTimestamp()
                    if let token, token.validUntilDate > now {
                        self.checkLiability(event: event, credentials: .saved(id: id, tempPassword: token.token), call: call)
                    } else {
                        self.reply(event, "password", [.string(title)], call: call)
                    }
                }))
            case let .webToken(token):
                checkLiability(event: event, credentials: .generic(data: token.data, saveOnServer: token.saveOnServer), call: call)
            case .other:
                reply(event, "unavailable", call: call)
            }
        }

        func password(event: String, title: String, description: String, call: LoomCall) {
            guard case let .savedCredentials(.card(id, _)) = method else {
                reply(event, "retry", call: call)
                return
            }
            var accepted = false
            let modal = InputPasswordController(context: context, title: title, desc: description, checker: { [weak self] password in
                Signal { subscriber in
                    guard let self else { subscriber.putCompletion(); return EmptyDisposable }
                    let signal = self.context.engine.auth.requestTemporaryTwoStepPasswordToken(password: password, period: 60, requiresBiometrics: false)
                    return self.analytics.preservingPresentation(signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] token in
                        accepted = true
                        subscriber.putCompletion()
                        self?.checkLiability(event: event, credentials: .saved(id: id, tempPassword: token.token), call: call)
                    }, error: { error in
                        switch error {
                        case .invalidPassword: subscriber.putError(.wrong)
                        default: subscriber.putError(.generic)
                        }
                    })
                }
            })
            guard let modal else { reply(event, "unavailable", call: call); return }
            let onDeinit = modal.onDeinit
            modal.onDeinit = { [weak self] in
                onDeinit?()
                if !accepted { self?.reply(event, "retry", call: call) }
            }
            present(modal, call: call)
        }

        private func checkLiability(event: String, credentials: BotPaymentCredentials, call: LoomCall) {
            self.credentials = credentials
            guard let merchant, let provider = form?.providerId else {
                self.credentials = nil
                reply(event, "unavailable", call: call)
                return
            }
            let accepted = ApplicationSpecificNotice.getBotPaymentLiability(accountManager: context.sharedContext.accountManager, peerId: merchant.id)
            let peer = context.account.postbox.transaction { $0.getPeer(provider) }
            preparation.set(analytics.preservingPresentation(combineLatest(accepted, peer) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] accepted, provider in
                guard let self else { return }
                if accepted {
                    self.reply(event, "ready", call: call)
                } else if let provider {
                    self.liabilityPeer = merchant.id
                    self.reply(event, "liability", [.string(merchant.compactDisplayTitle), .string(provider.compactDisplayTitle)], call: call)
                } else {
                    self.credentials = nil
                    self.reply(event, "unavailable", call: call)
                }
            }))
        }

        func submit(event: String, tip: Int64?, acceptLiability: Bool, call: LoomCall) {
            guard let form, let credentials, liabilityPeer == nil || acceptLiability, submission.begin() else {
                reply(event, "retry", call: call)
                return
            }
            self.credentials = nil
            let lifetime = analytics.beginPresentation()
            defer { lifetime.end() }
            if acceptLiability, let liabilityPeer {
                _ = ApplicationSpecificNotice.setBotPaymentLiability(accountManager: context.sharedContext.accountManager, peerId: liabilityPeer).startStandalone()
            }

            let amount = form.invoice.tip.map { min(max(0, tip ?? 0), $0.max) }
            let signal = context.engine.payments.sendBotPaymentForm(source: source, formId: form.id, validatedInfoId: validatedInfo?.id, shippingOptionId: shipping?.id, tipAmount: amount, credentials: credentials)
            let progress = showModalProgress(signal: Signal<Never, NoError>.never(), for: window(call)).start()
            var received = false
            _ = analytics.preservingPresentation(signal |> take(1) |> deliverOnMainQueue).startStandalone(next: { result in
                received = true
                progress.dispose()
                switch result {
                case .done:
                    self.submission.finish()
                    self.reply(event, "paid", call: call)
                case let .externalVerificationRequired(url):
                    self.reply(event, "verify", [.string(url)], call: call)
                }
            }, error: { error in
                progress.dispose()
                self.submission.finish()
                self.reply(event, "failed", Self.paymentError(error), call: call)
            }, completed: {
                progress.dispose()
                if !received {
                    self.submission.finish()
                    self.reply(event, "failed", [.string("UnknownError")], call: call)
                }
            })
        }

        func verify(event: String, url: String, call: LoomCall) {
            guard submission.isInFlight else { return }
            var resolved = false
            let resolve: (Bool) -> Void = { [weak self] verified in
                guard let self, !resolved else { return }
                resolved = true
                self.submission.finish()
                self.reply(event, verified ? "paid" : "retry", call: call)
            }
            guard let modal = PaymentWebInteractionController(context: context, url: url, intent: .externalVerification(resolve)) else {
                resolve(false)
                return
            }
            let onDeinit = modal.onDeinit
            modal.onDeinit = {
                onDeinit?()
                resolve(false)
            }
            present(modal, call: call)
        }

        private func reply(_ event: String, _ status: String, _ arguments: [Value] = [], call: LoomCall) {
            call.send(event, [.string(status)] + arguments)
        }

        private static func paymentError(_ error: SendBotPaymentFormError) -> [Value] {
            let key: String
            switch error {
            case .alreadyPaid: key = "Checkout.ErrorInvoiceAlreadyPaid"
            case .generic: key = "UnknownError"
            case .paymentFailed: key = "Checkout.ErrorPaymentFailed"
            case .precheckoutFailed: key = "Checkout.ErrorPrecheckoutFailed"
            case .starGiftOutOfStock: key = "Gift.SoldOut.Error"
            case .disallowedStarGift: key = "Gift.Send.Disallow.Error"
            case .starGiftUserLimit: key = "Gift.Options.Gift.BuyLimitReached"
            case let .serverProvided(text): return [.null, .string(text)]
            }
            return [.string(key)]
        }
    }
}
