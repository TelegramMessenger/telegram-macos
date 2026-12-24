import Foundation

final class WebViewEmbedPage: PlatformWebEmbedPage {
    private static let messageName = "performAction"
    private static let script = """
        var TelegramWebviewProxy = { postEvent: function(eventName, eventData) {
            window.webkit.messageHandlers.\(messageName).postMessage({ eventName: eventName, eventData: eventData });
        } };
        """

    private let view: PlatformWebView
    let host: PlatformHost

    init?(_ embed: PlatformWebEmbed, _ webViews: PlatformWebViews) {
        let setup = PlatformWebViewSetup(messageName: Self.messageName)
        embed.restrict(setup)
        setup.scripts = [PlatformWebScript(Self.script)]
        setup.scrollsVertically = embed.scrolls
        weak var shown: PlatformHost?
        view = webViews.makeView(setup) { event in
            switch event {
            case let .decide(request, reply):
                embed.decide(PlatformWebNavigation(url: request.url, isLink: request.isLink, window: shown?.hostWindow)) { reply($0) }
            case let .message(message):
                guard message.isMainFrame, let name = message.fields["eventName"], let data = message.fields["eventData"] else { return }
                embed.receive(name, data)
            default: break
            }
        }
        guard let host = view.host else {
            view.close()
            return nil
        }
        (self.host, shown) = (host, host)
        Self.request(embed).map { _ = view.load($0) }
    }

    deinit { view.close() }

    private static func request(_ embed: PlatformWebEmbed) -> PlatformWebRequest? {
        if let html = embed.html {
            return URL(string: "data:text/html;charset=utf-8;base64," + Data(html.utf8).base64EncodedString()).map { PlatformWebRequest($0) }
        }
        guard let url = embed.url.flatMap(URL.init(string:)) else { return nil }
        guard let scheme = url.scheme, let host = url.host else { return PlatformWebRequest(url) }
        return PlatformWebRequest(url, referrer: "\(scheme)://\(host)")
    }
}
