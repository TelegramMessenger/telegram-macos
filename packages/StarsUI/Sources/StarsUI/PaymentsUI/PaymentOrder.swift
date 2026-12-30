import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramEngineBackend

enum CheckoutReply {
    case paid, retry, failed(SendBotPaymentFormError)
}

final class PaymentOrder {
    private typealias Backend = LoomAppDataAccountBackend
    private typealias Item = TelegramEngine.EngineData.Item.Peer
    private let engine: TelegramEngine
    private let sheet: PaymentSheet
    private let emit: (LoomAppDataUpdate) -> Void
    private let cachedPassword = MetaDisposable()
    private let preparation = MetaDisposable()
    private var merchant: EnginePeer?
    private var validated: BotPaymentValidatedFormInfo?
    private var shipping: BotPaymentShippingOption?
    private var customer = BotPaymentRequestedInfo(name: nil, phone: nil, email: nil, shippingAddress: nil)
    private var version = 0
    private var saved: BotPaymentSavedCredentials?
    private var token: (title: String, data: String, save: Bool)?
    private var credentials: BotPaymentCredentials?
    private var liability: EnginePeer.Id?

    init(_ sheet: PaymentSheet, _ emit: @escaping (LoomAppDataUpdate) -> Void) {
        (engine, self.sheet, self.emit) = (sheet.context.engine, sheet, emit)
    }

    func load() -> Disposable {
        var unresolved = false
        if PendingPurchases.shared.run(sheet.key, receive: { [sheet, emit] (result: CheckoutReply?) in
            guard let result else { unresolved = true; return emit(LoomAppDataUpdate(["status": "unresolved"])) }
            let status: Value
            switch result { case .paid: status = "paid"; case .failed: status = "failed"; case .retry: status = "cancelled" }
            sheet.report(status)
            emit(LoomAppDataUpdate(["status": status]))
        }) {
            if !unresolved { sheet.rejoined = true; emit(LoomAppDataUpdate(["status": "pending"])) }
            return EmptyDisposable
        }
        let source = sheet.source
        let request = engine.payments.fetchBotPaymentForm(source: source, themeParams: sheet.parameters)
        |> mapToSignal { [engine] form -> Signal<(BotPaymentForm, BotPaymentValidatedFormInfo?, EnginePeer?), BotPaymentFormRequestError> in
            let validated: Signal<BotPaymentValidatedFormInfo?, NoError> = form.savedInfo.map {
                engine.payments.validateBotPaymentForm(saveInfo: true, source: source, formInfo: $0)
                |> map(Optional.some) |> `catch` { _ in .single(nil) }
            } ?? .single(nil)
            let merchant = form.paymentBotId.map { engine.data.get(Item.Peer(id: $0)) } ?? .single(nil)
            return combineLatest(validated, merchant) |> map { (form, $0.0, $0.1) } |> castError(BotPaymentFormRequestError.self)
        }
        var received = false
        let failed = { [weak self] in self?.emit(LoomAppDataUpdate(["status": "failed"])) }
        return sheet.preserve(request |> take(1) |> deliverOnMainQueue).start(next: { [weak self] form, validation, merchant in
            guard let self else { return }
            received = true
            sheet.form = form
            self.merchant = merchant
            validated = validation
            customer = form.savedInfo ?? customer
            saved = form.savedCredentials.first
            publish()
        }, error: { _ in failed() }, completed: { if !received { failed() } })
    }

    func edit(_ info: BotPaymentRequestedInfo, _ validated: BotPaymentValidatedFormInfo) {
        customer = info
        self.validated = validated
        shipping = shipping.flatMap { old in validated.shippingOptions?.first { $0.id == old.id } }
        invalidate()
    }

    func select(_ card: BotPaymentSavedCredentials) {
        saved = card
        token = nil
        invalidate(method: true)
    }

    func tokenize(_ title: String, _ data: String, _ save: Bool) -> Int {
        saved = nil
        token = (title, data, save)
        invalidate(method: true)
        return version
    }

    func authorize(_ password: String, _ call: LoomCall) -> Signal<Never, AuthorizationPasswordVerificationError> {
        guard case let .card(id, _)? = saved else { return .fail(.invalidPassword) }
        let attempt = version
        let request = engine.auth.requestTemporaryTwoStepPasswordToken(password: password, period: 60, requiresBiometrics: false)
        return sheet.preserve(request |> take(1) |> deliverOnMainQueue) |> mapToSignal { [weak self] token in
            guard let self, version == attempt else { return .fail(.invalidPassword) }
            check(.saved(id: id, tempPassword: token.token), call)
            return .complete()
        }
    }

    func dispose() {
        cachedPassword.dispose()
        preparation.dispose()
    }

    private func invalidate(method: Bool = false) {
        cachedPassword.set(nil)
        preparation.set(nil)
        credentials = nil
        liability = nil
        if method { version += 1 }
        publish()
    }

    private func publish() {
        guard let form = sheet.form else { return }
        let invoice = form.invoice, fields = invoice.requestedFields
        let title: String?
        if case let .card(_, name)? = saved { title = name } else { title = token?.title }
        var contact = Backend.customer(customer, postal: true)
        let requested = Backend.requested(fields)
        contact["requested"] = requested
        sheet.info = .record(contact)
        let options = validated?.shippingOptions
        sheet.shipping = ["currency": .string(invoice.currency), "options": .list((options ?? []).enumerated().map { index, option in
            ["id": .int(index), "title": .string(option.title), "prices": .list(option.prices.map { .integer($0.amount) })]
        })]
        let tip: Value = invoice.tip.map { ["max": .integer($0.max), "suggested": .list($0.suggested.map { .integer($0) })] } ?? .null
        let terms: Value = invoice.termsInfo.map { ["url": .string($0.termsUrl), "recurring": .bool($0.isRecurrent)] } ?? .null
        let method: Value = title.map { ["title": .string($0), "version": .int(version)] } ?? .null
        let record: Value = [
            "status": "ready", "currency": .string(invoice.currency), "prices": Backend.prices(invoice.prices),
            "tip": tip, "terms": terms, "merchant": .optionalString(merchant.map { $0._asPeer().displayTitle }),
            "requestedFields": requested, "info": .record(Backend.customer(customer)),
            "shippingOptionIds": options.map { .list($0.map { .string($0.id) }) } ?? .null,
            "shipping": Backend.shipping(shipping), "method": method
        ]
        emit(LoomAppDataUpdate(record))
    }

    func selectShipping(_ index: Int) {
        guard let options = validated?.shippingOptions, options.indices.contains(index) else { return }
        shipping = options[index]
        invalidate()
    }

    func save(_ selected: Int) {
        guard selected == version, token != nil else { return }
        token?.save = true
        invalidate(method: true)
    }

    func prepare(_ call: LoomCall) {
        credentials = nil
        liability = nil
        if case let .card(id, title)? = saved {
            let cached = sheet.preserve(engine.auth.cachedTwoStepPasswordToken() |> take(1) |> deliverOnMainQueue)
            cachedPassword.set(cached.start(next: { [weak self] value in
                guard let self else { return }
                if let value, value.validUntilDate > engine.account.network.getApproximateRemoteTimestamp() {
                    check(.saved(id: id, tempPassword: value.token), call)
                } else { call.send("prepared", ["password", .string(title)]) }
            }))
        } else if let token {
            check(.generic(data: token.data, saveOnServer: token.save), call)
        } else { call.send("prepared", ["unavailable"]) }
    }

    private func check(_ credentials: BotPaymentCredentials, _ call: LoomCall) {
        guard let merchant, let provider = sheet.form?.providerId else { return call.send("prepared", ["unavailable"]) }
        let accepted = sheet.liability(merchant.id, accept: false)
        let peer = engine.data.get(Item.Peer(id: provider))
        preparation.set(sheet.preserve(combineLatest(accepted, peer) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] accepted, provider in
            guard let self else { return }
            guard accepted || provider != nil else { return call.send("prepared", ["unavailable"]) }
            self.credentials = credentials
            if !accepted, let provider {
                liability = merchant.id
                call.send("prepared", ["liability", .string(merchant._asPeer().compactDisplayTitle), .string(provider._asPeer().compactDisplayTitle)])
            } else { call.send("prepared", ["ready"]) }
        }))
    }

    func submit(_ tip: Int?, _ accepted: Bool, _ call: LoomCall) {
        guard !sheet.submission.isInFlight else { return }
        guard let form = sheet.form, let credentials, liability == nil || accepted, sheet.submission.begin() else { return call.send("payment", ["retry"]) }
        self.credentials = nil
        if accepted, let liability { _ = sheet.preserve(sheet.liability(liability, accept: true)).startStandalone() }
        let amount = form.invoice.tip.map { min(max(0, Int64(tip ?? 0)), $0.max) }
        PendingPurchases.shared.run(sheet.key, receive: { [sheet] (result: CheckoutReply?) in
            sheet.submission.finish()
            switch result {
            case .paid: call.send("payment", ["paid"]); sheet.report("paid")
            case .failed(let error):
                call.send("payment", [.string("failed")] + StarsPaymentFormFailure(error).checkoutArguments)
                sheet.report("failed")
            case .retry:
                if sheet.detached { sheet.report("cancelled") } else { call.send("payment", ["retry"]) }
            case nil: call.send("payment", ["unresolved"])
            }
        }) { [self] finish in
            let payment = engine.payments.sendBotPaymentForm(source: sheet.source, formId: form.id, validatedInfoId: validated?.id, shippingOptionId: shipping?.id, tipAmount: amount, credentials: credentials)
            var received = false
            _ = sheet.preserve(payment |> take(1) |> deliverOnMainQueue).startStandalone(next: { [sheet] result in
                received = true
                switch result {
                case .done: finish(.paid)
                case let .externalVerificationRequired(url): sheet.check(url, call, finish)
                }
            }, error: { finish(.failed($0)) }, completed: { if !received { finish(.failed(.generic)) } })
        }
    }
}
