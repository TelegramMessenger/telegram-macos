import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors

extension LoomMediaImages {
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

public final class PaymentSheet {
    private let context: any AccountContextProtocol
    private let submission = CheckoutPaymentSubmission()
    let analytics: AnalyticsContext
    public let source: BotPaymentInvoiceSource
    public var form: BotPaymentForm?
    public var info: Value = .null
    public var shipping: Value = .null
    public var verification: String?
    public var edited: ((BotPaymentRequestedInfo, BotPaymentValidatedFormInfo) -> Void)?
    public var selected: ((BotPaymentSavedCredentials) -> Void)?
    public var tokenized: ((String, String, Bool) -> Int)?
    public var password: ((String, LoomCall) -> Signal<Never, AuthorizationPasswordVerificationError>)?

    init(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, analytics: AnalyticsContext) {
        self.context = context
        self.source = source
        if case let .message(id) = source { self.analytics = analytics.restricting(peerId: id.peerId) }
        else { self.analytics = analytics }
    }

    public var parameters: [String: Any] {
        ["bg_color": Int32(bitPattern: theme.colors.background.argb), "text_color": Int32(bitPattern: theme.colors.text.argb),
         "link_color": Int32(bitPattern: theme.colors.link.argb), "button_color": Int32(bitPattern: theme.colors.accent.argb),
         "button_text_color": Int32(bitPattern: theme.colors.underSelectedColor.argb)]
    }

    public func preserve<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> { analytics.preservingPresentation(signal) }
    public func merchantTitle(_ peer: Peer, compact: Bool) -> String { compact ? peer.compactDisplayTitle : peer.displayTitle }
    public func beginPayment() -> Bool { submission.begin() }
    public func endPayment() { submission.finish() }
    public func failure(_ error: SendBotPaymentFormError) -> [Value] { StarsPaymentFormFailure(error).checkoutArguments }
    public func liability(_ peer: PeerId, accept: Bool) -> Signal<Bool, NoError> {
        let manager = context.sharedContext.accountManager
        if accept { return ApplicationSpecificNotice.setBotPaymentLiability(accountManager: manager, peerId: peer) |> map { true } }
        return ApplicationSpecificNotice.getBotPaymentLiability(accountManager: manager, peerId: peer)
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
                self?.edited?(info, validation)
            }) as? LoomScreenModal else { return }
            _ = modal.screen.hostObject("shipping") { request }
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
        presentPaymentChild(modal, analyticsContext: analytics, for: call.window(in: context))
    }

    private func pickMethod(_ call: LoomCall) {
        guard let form else { return }
        func openWeb(_ url: String) {
            present(PaymentWebInteractionController(context: context, url: url, intent: .addPaymentMethod { [weak self] token in
                guard let version = self?.tokenized?(token.title, token.data, false) else { return }
                call.send("offerSave", [.int(version), .bool(form.canSaveCredentials), .bool(form.passwordMissing)])
            }), call)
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
                if let index, saved.indices.contains(index) { selected?(saved[index]) }
            case "provider":
                if let index, rows.indices.contains(index), index >= saved.count { openWeb(form.additionalPaymentMethods[index - saved.count].url) }
            case "addNew":
                let state: [String: Value] = [
                    "hasHolder": .bool(fields.contains(.cardholderName)), "hasCountry": .bool(fields.contains(.country)),
                    "hasZip": .bool(fields.contains(.zipCode)), "passwordMissing": .bool(form.passwordMissing)
                ]
                guard let modal = LoomScreens.controller("payments.card", context: context, state: state, onResult: { [weak self] result in
                    guard case let .record(fields) = result, let title = fields["title"]?.asString, let data = fields["data"]?.asString else { return }
                    _ = self?.tokenized?(title, data, fields["saveOnServer"]?.isTruthy == true)
                }) as? LoomScreenModal else { return }
                _ = modal.screen.hostObject("cardProvider") { CheckoutCardProvider(key, form.invoice.isTest, provider) }
                present(modal, call)
            default: break
            }
        }), call)
    }

    private func prompt(_ title: String, _ description: String, _ call: LoomCall) {
        var accepted = false
        let check: (String) -> Signal<Never, String> = { [weak self] password in
            Signal { subscriber in
                guard let request = self?.password?(password, call) else { subscriber.putError(""); return EmptyDisposable }
                return request.start(error: { subscriber.putError($0 == .invalidPassword ? "wrong" : "") }, completed: {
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
        guard submission.isInFlight, let url = verification else { return }
        verification = nil
        var resolved = false
        let resolve: (Bool) -> Void = { [weak self] success in
            guard let self, !resolved else { return }
            resolved = true
            endPayment()
            call.send("payment", [.string(success ? "paid" : "retry")])
        }
        guard let modal = PaymentWebInteractionController(context: context, url: url, intent: .externalVerification(resolve)) else { return resolve(false) }
        let previous = modal.onDeinit
        modal.onDeinit = {
            previous?()
            resolve(false)
        }
        present(modal, call)
    }
}
