import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

public final class PaymentReceipt: LoomBoundLibrary {
    private let preview: (state: [String: Value], images: LoomMediaImages)

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let invoice: TelegramMediaInvoice = arguments.native("invoice") else { return nil }
        preview = LoomMediaImages.invoice(context: context, invoice: invoice)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(preview.state) { $1 }
        screen.images = preview.images
    }
}

private extension LoomMediaImages {
    static func invoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice) -> (state: [String: Value], images: LoomMediaImages) {
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        var state: [String: Value] = ["invoiceTitle": .string(invoice.title), "invoiceDescription": .string(invoice.description)]
        guard let photo = invoice.photo else { return (state, images) }
        let dimensions = photo.dimensions?.size ?? CGSize(width: 200, height: 200)
        let key = "checkoutInvoice"
        images.update([key: .init(media: invoice, dimensions: dimensions, signal: { [account = context.account] scale in
            starsWebPhoto(account: account, photo: photo, scale: scale)
        })])
        state["photo"] = ["image": .string(LoomMediaImages.name(key)), "width": .double(dimensions.width), "height": .double(dimensions.height)]
        return (state, images)
    }
}

extension PaymentSheet {
    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let invoice: TelegramMediaInvoice = arguments.native("invoice"),
              let source: BotPaymentInvoiceSource = arguments.state["slug"]?.asString.map({ .slug($0) }) ?? arguments.native("source") else { return nil }
        self.init(context: context, source: source, invoice: invoice, analytics: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        onPending = arguments.native("onPending")
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let preview = LoomMediaImages.invoice(context: context, invoice: invoice)
        screen.state.merge(preview.state) { $1 }
        (screen.libraries, screen.images) = (controls, preview.images)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.adoptAnalytics(analytics)
        guard let modal = screen.hostModal else { return }
        modal.adoptAnalyticsPresentation(analytics)
        deliver = screen.onResult
        screen.onResult = { [weak self] result in
            if result == "pending" { self?.detach() }
            else { self?.report(result) }
        }
    }
}

public final class PaymentSheet: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol
    let submission = CheckoutPaymentSubmission()
    let analytics: AnalyticsContext
    let source: BotPaymentInvoiceSource
    private let invoice: TelegramMediaInvoice
    var form: BotPaymentForm?
    var info: Value = .null
    var shipping: Value = .null
    private var deliver: ((Value) -> Void)?, onPending: (() -> Void)?
    private(set) var detached = false
    private var verification: (String, (CheckoutReply) -> Void)?
    var key: PendingPurchases.Key { .init(context.account, source) }

    func report(_ result: Value) {
        guard ["paid", "cancelled", "failed"].contains(result.text), let callback = deliver else { return }
        deliver = nil
        analytics.withPresentation { callback(result) }
    }

    func check(_ url: String, _ call: LoomCall, _ finish: @escaping (CheckoutReply) -> Void) {
        verification = (url, finish)
        if detached || order == nil { verify(call) }
        else { call.send("payment", ["verify"]) }
    }

    private var order: PaymentOrder?
    var rejoined = false
    private func detach() {
        guard !detached else { return }
        detached = true
        onPending?()
        onPending = nil
    }

    public func close() {
        if submission.isInFlight || rejoined { detach() }
        else { deliver = nil }
    }

    init(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, invoice: TelegramMediaInvoice, analytics: AnalyticsContext) {
        (self.context, self.invoice) = (context, invoice)
        self.source = source
        if case let .message(id) = source { self.analytics = analytics.restricting(peerId: id.peerId) }
        else { self.analytics = analytics }
    }

    var parameters: [String: Any] {
        ["bg_color": Int32(bitPattern: theme.colors.background.argb), "text_color": Int32(bitPattern: theme.colors.text.argb),
         "link_color": Int32(bitPattern: theme.colors.link.argb), "button_color": Int32(bitPattern: theme.colors.accent.argb),
         "button_text_color": Int32(bitPattern: theme.colors.underSelectedColor.argb)]
    }

    func preserve<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> { analytics.preservingPresentation(signal) }
    func liability(_ peer: EnginePeer.Id, accept: Bool) -> Signal<Bool, NoError> {
        let manager = context.sharedContext.accountManager
        if accept { return ApplicationSpecificNotice.setBotPaymentLiability(accountManager: manager, peerId: peer) |> map { true } }
        return ApplicationSpecificNotice.getBotPaymentLiability(accountManager: manager, peerId: peer)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .checkout else { return nil }
        let order = PaymentOrder(self, emit)
        self.order = order
        let load = order.load()
        return { [weak self] in
            load.dispose()
            guard let self, self.order === order else { return }
            order.dispose()
            self.order = nil
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let order else { return false }
        switch action.fields {
        case .selectShipping(let index): order.selectShipping(index)
        case .savePaymentMethod(let version): order.save(version)
        case .preparePayment: order.prepare(call)
        case .submitPayment(let tip, let accept): order.submit(tip, accept, call)
        default: return false
        }
        return true
    }

    var controls: LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.bind.app.paymentInfo { [self] field, call in
            guard case var .record(fields) = info else { return }
            fields["field"] = .string(field)
            let request = CheckoutShippingRequest(source, .record(fields), analytics: analytics)
            guard let modal = LoomScreens.controller("payments.shippinginfo", context: context, onResult: { [weak self] value in
                guard let (id, info, validation) = request.response, value.asInt == id else { return }
                request.response = nil
                self?.order?.edit(info, validation)
            }) as? LoomScreenModal else { return }
            _ = modal.screen.hostObject("page") { request }
            present(modal, call)
        }
        libraries.bind.app.paymentShipping { [self] call in
            guard case let .record(fields) = shipping else { return }
            present(LoomScreens.modal("payments.shippingmethod", context: context, state: fields.dictionary, onResult: {
                call.send("shippingSelected", [$0])
            }), call)
        }
        libraries.bind.app.paymentMethod(pickMethod)
        libraries.bind.app.paymentPassword(prompt)
        libraries.bind.app.paymentVerification(verify)
        return libraries
    }

    private func present(_ modal: ModalPresentable?, _ call: LoomCall) {
        guard let modal else { return }
        modal.adoptAnalyticsPresentation(analytics)
        LoomScreens.present(modal, for: call.window(in: context))
    }

    private func pickMethod(_ call: LoomCall) {
        guard let form else { return }
        func openWeb(_ url: String) {
            let session = PaymentWebSession(url, analytics: analytics)
            LoomScreens.present("payments.web", context: context, native: ["session": session], window: call.window(in: context), onResult: { [weak self] result in
                guard result == .bool(true), let token = session.token, let version = self?.order?.tokenize(token.title, token.data, false) else { return }
                call.send("offerSave", [.int(version), .bool(form.canSaveCredentials), .bool(form.passwordMissing)])
            })
        }
        guard let (key, fields, provider) = parseRequestedPaymentMethod(paymentForm: form) else {
            if let url = form.url { openWeb(url) }
            return
        }
        var saved: [BotPaymentSavedCredentials] = []
        for card in form.savedCredentials where !saved.contains(card) { saved.append(card) }
        var rows: [Value] = saved.map { card in
            switch card { case let .card(_, title): return ["title": .string(title), "kind": "savedCredentials"] }
        }
        rows += form.additionalPaymentMethods.map { ["title": .string($0.title), "kind": "other"] }
        present(LoomScreens.modal("payments.selectmethod", context: context, state: ["methods": .list(rows)], onResult: { [self] result in
            let index = result.asList?.last?.asInt
            switch result.asList?.first?.asString ?? result.asString {
            case "select":
                if let index, saved.indices.contains(index) { order?.select(saved[index]) }
            case "provider":
                if let index, rows.indices.contains(index), index >= saved.count { openWeb(form.additionalPaymentMethods[index - saved.count].url) }
            case "addNew":
                let state: [String: Value] = [
                    "hasHolder": .bool(fields.contains(.cardholderName)), "hasCountry": .bool(fields.contains(.country)),
                    "hasZip": .bool(fields.contains(.zipCode)), "passwordMissing": .bool(form.passwordMissing)
                ]
                guard let modal = LoomScreens.controller("payments.card", context: context, state: state, onResult: { [weak self] result in
                    guard case let .record(fields) = result, let title = fields["title"]?.asString, let data = fields["data"]?.asString else { return }
                    _ = self?.order?.tokenize(title, data, fields["saveOnServer"]?.isTruthy == true)
                }) as? LoomScreenModal else { return }
                _ = modal.screen.hostObject("page") { CheckoutCardProvider(key, form.invoice.isTest, provider) }
                present(modal, call)
            default: break
            }
        }), call)
    }

    private func prompt(_ title: String, _ description: String, _ call: LoomCall) {
        var accepted = false
        let check: (String) -> Signal<Never, String> = { [weak self] password in
            Signal { subscriber in
                guard let request = self?.order?.authorize(password, call) else { subscriber.putError(""); return EmptyDisposable }
                return request.start(error: { subscriber.putError($0 == .generic ? "" : $0 == .invalidPassword ? "wrong" : "limitExceeded") }, completed: {
                    accepted = true
                    subscriber.putCompletion()
                })
            }
        }
        guard let modal = LoomScreens.modal("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(description)], native: ["check": check]) else { return call.send("prepared", ["unavailable"]) }
        let previous = modal.onDeinit
        modal.onDeinit = { previous?(); if !accepted { call.send("prepared", ["retry"]) } }
        present(modal, call)
    }

    private func verify(_ call: LoomCall) {
        guard submission.isInFlight, let (url, finish) = verification else { return }
        verification = nil
        let resolve: (Bool) -> Void = { finish($0 ? .paid : .retry) }
        let session = PaymentWebSession(url, analytics: analytics, verification: true, meUrlHost: context.meUrlHost)
        let modal = LoomScreens.present("payments.web", context: context, state: ["intent": "externalVerification"],
            native: ["session": session], window: call.window(in: context), onResult: { result in
                resolve(result == .bool(true) && session.verified)
            }, onClose: { resolve(false) })
        if modal == nil { resolve(false) }
    }
}
