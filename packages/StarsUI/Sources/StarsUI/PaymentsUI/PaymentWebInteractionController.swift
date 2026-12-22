import WebKit
import LockdownMode
import LoomAppKit
import TelegramContext
import InAppSettings
import LockdownDialogs
import AppAnalytics
import InputDataUI
import LoomAssetClient
import LoomCore
import LoomUI

final class PaymentWebSession: LoomScreenLibrary {
    let url: String, analytics: AnalyticsContext, verification: Bool
    var token: BotCheckoutPaymentWebToken?
    var verified = false
    private var page: PaymentWebControl?

    init(_ url: String, analytics: AnalyticsContext, verification: Bool = false) { (self.url, self.analytics, self.verification) = (url, analytics, verification) }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["blocked"] = .bool(LockdownMode.effectiveRule(for: .webPayments) == .never)
        screen.media = { [weak self] element, changed in
            guard let self, element.style.image == "paymentWeb:page" else { return nil }
            page?.finish()
            page = PaymentWebControl(session: self, verification: verification, changed: changed)
            return page.map { LoomDocumentModalView.HostedControl(view: $0.webView) }
        }
    }

    func attach(_ screen: LoomScreenController) {
        screen.hostedTextInputResponder = { [weak self] in self?.page?.webView }
        if let modal = screen.hostModal { attachPaymentChild(modal, analyticsContext: analytics) }
    }

    func close() {
        page?.finish()
        page = nil
    }
}

final class PaymentWebControl: NSObject, WKNavigationDelegate {
    private let session: PaymentWebSession, verification: Bool
    private static let eventQueue = DispatchQueue(label: "PaymentsUI.webEvents", qos: .userInitiated)
    private static let maximumEventBytes = 256 * 1024
    private var submitting = false
    private var changed: ((Value) -> Void)?
    let webView: WKWebView
    private var window: Window? { webView.window as? Window }
    private var analyticsContext: AnalyticsContext? { LoomScreenController.owner(of: webView)?.analyticsContext }
    private(set) var isFinished = false

    func finish() {
        isFinished = true
        webView.navigationDelegate = nil
        webView.stopLoading()
        changed = nil
    }

    init?(session: PaymentWebSession, verification: Bool, changed: @escaping (Value) -> Void) {
        guard LockdownMode.effectiveRule(for: .webPayments) != .never else { return nil }
        (self.session, self.verification) = (session, verification)
        self.changed = changed
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        var userController: WKUserContentController?
        if !verification {
            let js = "var TelegramWebviewProxyProto = function() {}; " +
                "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
                "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
                "}; " +
            "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

            let controller = WKUserContentController()

            let userScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            controller.addUserScript(userScript)

            configuration.userContentController = controller
            userController = controller
        }
        webView = WKWebView(frame: CGRect(), configuration: configuration)
        super.init()
        userController?.add(WeakScriptMessageHandler { [weak self] message in
            self?.handleScriptMessage(message)
        }, name: "performAction")
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
        if let parsedUrl = URL(string: session.url) {
            webView.load(URLRequest(url: parsedUrl))
        }
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard !isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else { return }
        let presentation = (analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        defer { presentation.end() }
        guard let body = message.body as? [String: Any] else {
            return
        }
        guard message.frameInfo.isMainFrame else {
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
            Self.eventQueue.async { [weak self] in
                let event = (try? LoomAssetClient.shared.value(eventData, operation: .widgetCallback))?.foundationObject as? [String: Any]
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

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let presentation = (analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        defer { presentation.end() }
        guard !isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else {
            decisionHandler(.cancel)
            return
        }
        let proceed: () -> Void = { [weak self] in
            guard let self, !self.isFinished else {
                decisionHandler(.cancel)
                return
            }
            if self.verification, let host =  navigationAction.request.url?.host {
                if host == PaymentsHooks.shared.meUrlHost() || host == "telegram.me" {
                    let done = self.changed
                    self.finish()
                    decisionHandler(.cancel)
                    self.session.verified = true
                    done?("done")
                } else {
                    decisionHandler(.allow)
                }
            } else {
                decisionHandler(.allow)
            }
        }
        if LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            guard let window = self.window else {
                decisionHandler(.cancel)
                return
            }
            confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
                if confirmed, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never {
                    proceed()
                } else {
                    decisionHandler(.cancel)
                }
            }
        } else {
            proceed()
        }
    }
}
