import Foundation
import PlatformServices
import LockdownMode
import TelegramContext
import TelegramLinks
import InAppSettings
import LockdownDialogs
import AppAnalytics
import InputDataUI
import LoomAssetClient
import LoomCore
import LoomUI

final class PaymentWebSession: LoomScreenLibrary {
    let url: String, analytics: AnalyticsContext, verification: Bool, meUrlHost: String?
    var token: BotCheckoutPaymentWebToken?
    var verified = false
    private var page: PaymentWebPage?

    init(_ url: String, analytics: AnalyticsContext, verification: Bool = false, meUrlHost: String? = nil) { (self.url, self.analytics, self.verification, self.meUrlHost) = (url, analytics, verification, meUrlHost) }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["blocked"] = .bool(LockdownMode.effectiveRule(for: .webPayments) == .never)
        screen.media = { [weak self] element, changed in
            guard let self, element.style.image == "paymentWeb:page" else { return nil }
            page?.finish()
            page = PaymentWebPage(session: self, verification: verification, changed: changed)
            return page.flatMap { $0.web?.host as? LoomHost }.map { LoomHostedControl($0) }
        }
    }

    func attach(_ screen: LoomScreenController) {
        screen.hostedTextInputResponder = { [weak self] in self?.page?.web?.host as? LoomFocusTarget }
        if let modal = screen.hostModal { attachPaymentChild(modal, analyticsContext: analytics) }
    }

    func close() {
        page?.finish()
        page = nil
    }
}

final class PaymentWebPage {
    private let session: PaymentWebSession, verification: Bool
    private static let eventQueue = DispatchQueue(label: "PaymentsUI.webEvents", qos: .userInitiated)
    private static let maximumEventBytes = 256 * 1024
    private var submitting = false
    var readEvent: (Data) -> Any? = { (try? LoomAssetClient.shared.value($0, operation: .widgetCallback))?.foundationObject }
    private var changed: ((Value) -> Void)?
    private(set) var web: PlatformPaymentPage?
    private var window: PlatformWindow? { web?.host.hostWindow }
    private var analyticsContext: AnalyticsContext? { web.flatMap { LoomScreenController.owner(of: $0.host) }?.analyticsContext }
    private(set) var isFinished = false

    func finish() {
        isFinished = true
        web?.close()
        changed = nil
    }

    init?(session: PaymentWebSession, verification: Bool, makePage: (PlatformPaymentPageSetup) -> PlatformPaymentPage? = { Platform.current.paymentPage($0) }, changed: @escaping (Value) -> Void) {
        guard LockdownMode.effectiveRule(for: .webPayments) != .never else { return nil }
        (self.session, self.verification) = (session, verification)
        self.changed = changed
        var setup = PlatformPaymentPageSetup()
        setup.isInspectable = FastSettings.debugWebApp
        setup.configure = { LockdownMode.applyWebLockdown(to: $0) }
        setup.decide = { [weak self] navigation, decision in
            guard let self else { return decision(false) }
            self.decide(navigation, decision)
        }
        if !verification {
            setup.script = "var TelegramWebviewProxyProto = function() {}; " +
                "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
                "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
                "}; " +
                "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"
            setup.messageName = "performAction"
            setup.received = { [weak self] body, isMainFrame in self?.handleScriptMessage(body, isMainFrame: isMainFrame) }
        }
        guard let web = makePage(setup) else { return nil }
        self.web = web
        if let url = URL(string: session.url) {
            web.load(url)
        }
    }

    private func handleScriptMessage(_ body: Any, isMainFrame: Bool) {
        guard !isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else { return }
        let presentation = (analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        defer { presentation.end() }
        guard let body = body as? [String: Any] else {
            return
        }
        guard isMainFrame else {
            return
        }

        guard let eventName = body["eventName"] as? String else {
            return
        }

        if eventName == "payment_form_submit" {
            guard !verification, !submitting, let eventString = body["eventData"] as? String else {
                return
            }
            let eventData = Data(eventString.utf8)
            guard !eventData.isEmpty, eventData.count <= Self.maximumEventBytes else {
                return
            }
            submitting = true
            Self.eventQueue.async { [weak self, readEvent] in
                let event = readEvent(eventData) as? [String: Any]
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.submitting = false
                    self.submit(event)
                }
            }
        }
    }

    private func submit(_ event: [String: Any]?) {
        guard !isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never,
              let event, let title = event["title"] as? String, let credentials = event["credentials"],
              JSONSerialization.isValidJSONObject(credentials),
              let credentialsData = try? JSONSerialization.data(withJSONObject: credentials, options: []),
              let credentialsString = String(data: credentialsData, encoding: .utf8) else {
            return
        }
        if !verification {
            let done = changed
            finish()
            session.token = BotCheckoutPaymentWebToken(title: title, data: credentialsString, saveOnServer: false)
            done?("done")
        }
    }

    private func decide(_ navigation: PlatformPaymentNavigation, _ decision: @escaping (Bool) -> Void) {
        let presentation = (analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        defer { presentation.end() }
        guard !isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else {
            decision(false)
            return
        }
        let proceed: () -> Void = { [weak self] in
            guard let self, !self.isFinished else {
                decision(false)
                return
            }
            if self.verification, let host = navigation.url?.host {
                if host == self.session.meUrlHost || isTelegramWebHost(host) {
                    let done = self.changed
                    self.finish()
                    decision(false)
                    self.session.verified = true
                    done?("done")
                } else {
                    decision(true)
                }
            } else {
                decision(true)
            }
        }
        if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigation.isLinkActivation, let url = navigation.url {
            guard let window = self.window else {
                decision(false)
                return
            }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                if confirmed, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never {
                    proceed()
                } else {
                    decision(false)
                }
            }
        } else {
            proceed()
        }
    }
}
