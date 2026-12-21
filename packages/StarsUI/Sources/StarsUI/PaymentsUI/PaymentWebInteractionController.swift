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

enum PaymentWebInteractionIntent {
    case addPaymentMethod((BotCheckoutPaymentWebToken) -> Void)
    case externalVerification((Bool) -> Void)
}

func PaymentWebInteractionController(context: any AccountContextProtocol, url: String, intent: PaymentWebInteractionIntent) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return makePaymentWebModal(url: url, intent: intent, environment: environment, account: context)
}

func makePaymentWebModal(url: String, intent: PaymentWebInteractionIntent, environment: LoomUIEnvironment, account: AnyObject?) -> LoomScreenModal? {
    var page: PaymentWebControl?
    let verification: Bool
    switch intent {
    case .externalVerification: verification = true
    case .addPaymentMethod: verification = false
    }
    let blocked = LockdownMode.effectiveRule(for: .webPayments) == .never
    let modal = LoomScreens.make(
        .bundled(id: "payments.web", bundle: .module), environment: environment, account: account,
        state: ["intent": verification ? "externalVerification" : "addPaymentMethod", "blocked": .bool(blocked)],
        media: { element, changed in
            guard element.style.image == "paymentWeb:page" else { return nil }
            let control = PaymentWebControl(url: url, intent: intent, changed: changed)
            page?.finish()
            page = control
            return control.map { LoomDocumentModalView.HostedControl(view: $0.webView) }
        },
        meta: ["analytics": .string((verification ? AnalyticsScreen.paymentsVerification : .paymentsCard).rawValue)],
        onResult: { _ in page?.finish() }, onClose: { page?.finish() }
    ) as? LoomScreenModal
    modal?.screen.hostedTextInputResponder = { page?.webView }
    return modal
}

final class PaymentWebControl: NSObject, WKNavigationDelegate {
    private let intent: PaymentWebInteractionIntent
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

    init?(url: String, intent: PaymentWebInteractionIntent, changed: @escaping (Value) -> Void) {
        guard LockdownMode.effectiveRule(for: .webPayments) != .never else { return nil }
        self.intent = intent
        self.changed = changed
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        LockdownMode.applyWebLockdown(to: configuration)
        if FastSettings.debugWebApp {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }

        var userController: WKUserContentController?
        if case .addPaymentMethod = intent {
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
        if let parsedUrl = URL(string: url) {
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
            guard case .addPaymentMethod = intent, !submitting, let eventString = body["eventData"] as? String else {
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
        if case let .addPaymentMethod(completion) = intent {
            let done = changed
            finish()
            completion(BotCheckoutPaymentWebToken(title: title, data: credentialsString, saveOnServer: false))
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
            if case let .externalVerification(completion) = self.intent, let host =  navigationAction.request.url?.host {
                if host == PaymentsHooks.shared.meUrlHost() || host == "telegram.me" {
                    let done = self.changed
                    self.finish()
                    decisionHandler(.cancel)
                    completion(true)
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
