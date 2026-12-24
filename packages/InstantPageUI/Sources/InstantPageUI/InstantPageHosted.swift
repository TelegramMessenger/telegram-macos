import Foundation
import LockdownDialogs
import LockdownMode
import PlatformServices
import LoomCore
import LoomUI

private final class InstantPageEmbedControl: LoomHostedControl {
    private let page: PlatformWebEmbedPage

    init?(_ page: PlatformWebEmbedPage) {
        guard let host = page.host as? LoomHost else { return nil }
        self.page = page
        super.init(host)
    }
}

struct InstantPageHostedEmbed {
    let url: String?
    let html: String?
    let enableScrolling: Bool

    func control(_ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        Platform.current.webEmbed(request(changed)).flatMap { InstantPageEmbedControl($0) }
    }

    func request(_ changed: @escaping (Value) -> Void) -> PlatformWebEmbed {
        PlatformWebEmbed(url: url, html: html, scrolls: enableScrolling, restrict: { LockdownMode.applyWebLockdown(to: $0) }, decide: Self.decide) { event, data in
            guard event == "resize_frame", let fields = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any],
                  let height = fields["height"] as? Int else { return }
            changed(.double(Double(height)))
        }
    }

    private static func decide(_ navigation: PlatformWebNavigation, _ answer: @escaping (Bool) -> Void) {
        guard LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) != .never else { return answer(false) }
        guard LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigation.isLink, let url = navigation.url else { return answer(true) }
        guard let window = navigation.window as? PlatformWindow else { return answer(false) }
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
            answer(confirmed && LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) != .never)
        }
    }
}
