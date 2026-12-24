import Foundation

final class WebViewPaymentPage: PlatformPaymentPage {
    private let view: PlatformWebView
    let host: PlatformHost

    init?(_ setup: PlatformPaymentPageSetup, _ webViews: PlatformWebViews) {
        let configuration = PlatformWebViewSetup(messageName: setup.messageName ?? "")
        setup.configure(configuration)
        configuration.isInspectable = setup.isInspectable
        configuration.scripts = setup.script.map { [PlatformWebScript($0)] } ?? []
        view = webViews.makeView(configuration) { event in
            switch event {
            case let .decide(request, reply): setup.decide(PlatformPaymentNavigation(url: request.url, isLinkActivation: request.isLink)) { reply($0) }
            case let .message(message) where setup.messageName != nil: setup.received(message.fields, message.isMainFrame)
            default: break
            }
        }
        guard let host = view.host else {
            view.close()
            return nil
        }
        self.host = host
    }

    deinit { view.close() }

    func load(_ url: URL) { view.load(PlatformWebRequest(url)) }
    func close() { view.close() }
}
