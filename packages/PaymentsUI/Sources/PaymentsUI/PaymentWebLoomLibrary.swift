import Cocoa
import WebKit
import LockdownMode
import TGUIKit
import TelegramCore
import InAppSettings
import LockdownDialogs
import AppAnalytics
import InputDataUI
import LoomAssetClient
import LoomCore
import LoomUI

enum PaymentWebLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let meta: [String: Value]
        let media: LoomNativeControlFactory
        let session: PaymentWebSession
    }

    static let pageSource = "paymentWeb:page"

    static func make(url: String, intent: PaymentWebInteractionIntent) -> Screen {
        let title: String
        let analytics: AnalyticsScreen
        switch intent {
        case .addPaymentMethod:
            title = "Checkout.NewCard.Title"
            analytics = .paymentsCard
        case .externalVerification:
            title = "Checkout.WebConfirmation.Title"
            analytics = .paymentsVerification
        }
        let session = PaymentWebSession()
        return Screen(
            state: ["title": .string(title), "blocked": .bool(LockdownMode.effectiveRule(for: .webPayments) == .never)],
            meta: ["analytics": .string(analytics.rawValue)],
            media: { element, changed in
                guard element.style.image == pageSource else { return nil }
                return PaymentWebControl(url: url, intent: intent, session: session, changed: changed)
            },
            session: session
        )
    }
}

final class PaymentWebSession {
    private(set) var isFinished = false
    weak var webView: WKWebView?

    func finish() {
        isFinished = true
    }
}

final class PaymentWebControl: NSObject, LoomNativeControl, WKNavigationDelegate {
    private let intent: PaymentWebInteractionIntent
    private static let eventQueue = DispatchQueue(label: "PaymentsUI.webEvents", qos: .userInitiated)
    private static let maximumEventBytes = 256 * 1024
    private var submitting = false
    private let session: PaymentWebSession
    private let changed: (Value) -> Void
    private let container = PaymentWebContainer()

    var view: NSView { container }

    private var window: Window? { container.window as? Window }

    private var analyticsContext: AnalyticsContext? { LoomScreenController.owner(of: container)?.analyticsContext }

    init?(url: String, intent: PaymentWebInteractionIntent, session: PaymentWebSession, changed: @escaping (Value) -> Void) {
        guard LockdownMode.effectiveRule(for: .webPayments) != .never else { return nil }
        self.intent = intent
        self.session = session
        self.changed = changed
        super.init()
        let webView: WKWebView
        switch intent {
            case .addPaymentMethod:
            let js = "var TelegramWebviewProxyProto = function() {}; " +
                "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
                "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
                "}; " +
            "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

            let configuration = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: configuration)

            if FastSettings.debugWebApp {
                configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
            }

            let userController = WKUserContentController()

            let userScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            userController.addUserScript(userScript)

            userController.add(WeakScriptMessageHandler { [weak self] message in
                if let strongSelf = self {
                    strongSelf.handleScriptMessage(message)
                }
            }, name: "performAction")

            configuration.userContentController = userController
            webView = WKWebView(frame: CGRect(), configuration: configuration)
            webView.allowsLinkPreview = false

        case .externalVerification:

            let configuration = WKWebViewConfiguration()
            LockdownMode.applyWebLockdown(to: configuration)
            if FastSettings.debugWebApp {
                configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
            }
            webView = WKWebView(frame: CGRect(), configuration: configuration)
            webView.allowsLinkPreview = false
        }
        webView.navigationDelegate = self
        container.webView = webView
        session.webView = webView
        container.onLeaveWindow = { [weak session] in session?.finish() }
        if let parsedUrl = URL(string: url) {
           webView.load(URLRequest(url: parsedUrl))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    private func close() {
        changed(.string("done"))
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard !session.isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else { return }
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
        guard !session.isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never,
              let event, let title = event["title"] as? String, let credentials = event["credentials"],
              JSONSerialization.isValidJSONObject(credentials),
              let credentialsData = try? JSONSerialization.data(withJSONObject: credentials, options: []),
              let credentialsString = String(data: credentialsData, encoding: .utf8) else {
            return
        }
        if case let .addPaymentMethod(completion) = intent {
            session.finish()
            completion(BotCheckoutPaymentWebToken(title: title, data: credentialsString, saveOnServer: false))
            close()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let presentation = (analyticsContext ?? Analytics.shared.unresolvedContext()).beginPresentation()
        defer { presentation.end() }
        guard !session.isFinished, LockdownMode.effectiveRule(for: .webPayments, scope: .extended) != .never else {
            decisionHandler(.cancel)
            return
        }
        let proceed: () -> Void = { [weak self] in
            guard let self, !self.session.isFinished else {
                decisionHandler(.cancel)
                return
            }
            if case let .externalVerification(completion) = self.intent, let host =  navigationAction.request.url?.host {
                if host == PaymentsHooks.shared.meUrlHost() || host == "telegram.me" {
                    self.session.finish()
                    decisionHandler(.cancel)
                    completion(true)
                    self.close()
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

final class PaymentWebContainer: NSView {
    var onLeaveWindow: (() -> Void)?

    var webView: WKWebView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let webView {
                webView.frame = bounds
                webView.autoresizingMask = [.width, .height]
                addSubview(webView)
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, window != nil {
            onLeaveWindow?()
        }
    }
}
