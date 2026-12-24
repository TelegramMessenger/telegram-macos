import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LoomPaymentHost: AnyObject {
    var source: BotPaymentInvoiceSource { get }
    var parameters: [String: Any] { get }
    var form: BotPaymentForm? { get set }
    var info: Value { get set }
    var shipping: Value { get set }
    var verification: String? { get set }
    var edited: ((BotPaymentRequestedInfo, BotPaymentValidatedFormInfo) -> Void)? { get set }
    var selected: ((BotPaymentSavedCredentials) -> Void)? { get set }
    var tokenized: ((String, String, Bool) -> Int)? { get set }
    var password: ((String, LoomCall) -> Signal<Never, AuthorizationPasswordVerificationError>)? { get set }
    func preserve<T, E>(_ signal: Signal<T, E>) -> Signal<T, E>
    func liability(_ peer: PeerId, accept: Bool) -> Signal<Bool, NoError>
    func merchantTitle(_ peer: Peer, compact: Bool) -> String
    func beginPayment() -> Bool
    func endPayment()
    func failure(_ error: SendBotPaymentFormError) -> [Value]
}

final class LoomPaymentOrder {
    private let engine: TelegramEngine
    private let host: any LoomPaymentHost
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
    private var liability: PeerId?

    init(engine: TelegramEngine, host: any LoomPaymentHost, emit: @escaping (LoomAppDataUpdate) -> Void) {
        self.engine = engine
        self.host = host
        self.emit = emit
    }

    func load() -> Disposable {
        let source = host.source
        let request = engine.payments.fetchBotPaymentForm(source: source, themeParams: host.parameters)
        |> mapToSignal { [engine] form -> Signal<(BotPaymentForm, BotPaymentValidatedFormInfo?, EnginePeer?), BotPaymentFormRequestError> in
            let validated: Signal<BotPaymentValidatedFormInfo?, NoError> = form.savedInfo.map {
                engine.payments.validateBotPaymentForm(saveInfo: true, source: source, formInfo: $0)
                |> map(Optional.some) |> `catch` { _ in .single(nil) }
            } ?? .single(nil)
            let merchant = form.paymentBotId.map { engine.data.get(EngineItem.Peer.Peer(id: $0)) } ?? .single(nil)
            return combineLatest(validated, merchant) |> map { (form, $0.0, $0.1) } |> castError(BotPaymentFormRequestError.self)
        }
        host.edited = { [weak self] info, validated in
            guard let self else { return }
            customer = info
            self.validated = validated
            shipping = shipping.flatMap { old in validated.shippingOptions?.first { $0.id == old.id } }
            invalidate()
        }
        host.selected = { [weak self] card in
            guard let self else { return }
            saved = card
            token = nil
            invalidate(method: true)
        }
        host.tokenized = { [weak self] title, data, save in
            guard let self else { return -1 }
            saved = nil
            token = (title, data, save)
            invalidate(method: true)
            return version
        }
        host.password = { [weak self] password, call in
            guard let self, case let .card(id, _)? = saved else { return .fail(.invalidPassword) }
            let attempt = version
            let authorization = engine.auth.requestTemporaryTwoStepPasswordToken(password: password, period: 60, requiresBiometrics: false)
            return preserveToken(authorization, id: id, attempt: attempt, call: call)
        }
        var received = false
        let failed = { [weak self] in self?.emit(LoomAppDataUpdate(["status": "failed"])) }
        return host.preserve(request |> take(1) |> deliverOnMainQueue).start(next: { [weak self] form, validation, merchant in
            guard let self else { return }
            received = true
            host.form = form
            self.merchant = merchant
            validated = validation
            customer = form.savedInfo ?? customer
            saved = form.savedCredentials.first
            publish()
        }, error: { _ in failed() }, completed: { if !received { failed() } })
    }

    private func preserveToken(_ request: Signal<TemporaryTwoStepPasswordToken, AuthorizationPasswordVerificationError>, id: String, attempt: Int, call: LoomCall) -> Signal<Never, AuthorizationPasswordVerificationError> {
        host.preserve(request |> take(1) |> deliverOnMainQueue)
        |> mapToSignal { [weak self] token in
            guard let self, version == attempt else { return .fail(.invalidPassword) }
            check(.saved(id: id, tempPassword: token.token), call)
            return .complete()
        }
    }

    func dispose() {
        cachedPassword.dispose()
        preparation.dispose()
        host.edited = nil
        host.selected = nil
        host.tokenized = nil
        host.password = nil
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
        guard let form = host.form else { return }
        let invoice = form.invoice, fields = invoice.requestedFields
        let title: String?
        if case let .card(_, name)? = saved { title = name } else { title = token?.title }
        var contact = LoomAppDataAccountBackend.customer(customer, postal: true)
        let requested = LoomAppDataAccountBackend.requested(fields)
        contact["requested"] = requested
        host.info = .record(contact)
        let options = validated?.shippingOptions
        host.shipping = ["currency": .string(invoice.currency), "options": .list((options ?? []).enumerated().map { index, option in
            ["id": .int(index), "title": .string(option.title), "prices": .list(option.prices.map { .integer($0.amount) })]
        })]
        let tip: Value = invoice.tip.map { ["max": .integer($0.max), "suggested": .list($0.suggested.map { .integer($0) })] } ?? .null
        let terms: Value = invoice.termsInfo.map { ["url": .string($0.termsUrl), "recurring": .bool($0.isRecurrent)] } ?? .null
        let method: Value = title.map { ["title": .string($0), "version": .int(version)] } ?? .null
        let record: Value = [
            "status": "ready", "currency": .string(invoice.currency), "prices": LoomAppDataAccountBackend.prices(invoice.prices),
            "tip": tip, "terms": terms, "merchant": .optionalString(merchant.map { host.merchantTitle($0._asPeer(), compact: false) }),
            "requestedFields": requested, "info": .record(LoomAppDataAccountBackend.customer(customer)),
            "shippingOptionIds": options.map { .list($0.map { .string($0.id) }) } ?? .null,
            "shipping": LoomAppDataAccountBackend.shipping(shipping), "method": method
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
            let cached = host.preserve(engine.auth.cachedTwoStepPasswordToken() |> take(1) |> deliverOnMainQueue)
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
        guard let merchant, let provider = host.form?.providerId else { return call.send("prepared", ["unavailable"]) }
        let accepted = host.liability(merchant.id, accept: false)
        let peer = engine.data.get(EngineItem.Peer.Peer(id: provider))
        preparation.set(host.preserve(combineLatest(accepted, peer) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] accepted, provider in
            guard let self else { return }
            guard accepted || provider != nil else { return call.send("prepared", ["unavailable"]) }
            self.credentials = credentials
            if !accepted, let provider {
                liability = merchant.id
                call.send("prepared", ["liability", .string(host.merchantTitle(merchant._asPeer(), compact: true)), .string(host.merchantTitle(provider._asPeer(), compact: true))])
            } else { call.send("prepared", ["ready"]) }
        }))
    }

    func submit(_ tip: Int?, _ accepted: Bool, _ call: LoomCall) {
        guard let form = host.form, let credentials, liability == nil || accepted, host.beginPayment() else { return call.send("payment", ["retry"]) }
        self.credentials = nil
        if accepted, let liability { _ = host.preserve(host.liability(liability, accept: true)).startStandalone() }
        let amount = form.invoice.tip.map { min(max(0, Int64(tip ?? 0)), $0.max) }
        let payment = engine.payments.sendBotPaymentForm(source: host.source, formId: form.id, validatedInfoId: validated?.id, shippingOptionId: shipping?.id, tipAmount: amount, credentials: credentials)
        var received = false
        func fail(_ error: SendBotPaymentFormError) {
            host.endPayment()
            call.send("payment", [.string("failed")] + host.failure(error))
        }
        _ = host.preserve(payment |> take(1) |> deliverOnMainQueue).startStandalone(next: { [host] result in
            received = true
            switch result {
            case .done:
                host.endPayment()
                call.send("payment", ["paid"])
            case let .externalVerificationRequired(url):
                host.verification = url
                call.send("payment", ["verify"])
            }
        }, error: fail, completed: { if !received { fail(.generic) } })
    }
}
