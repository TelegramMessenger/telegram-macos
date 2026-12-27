import Foundation
import InstantPageDocument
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

extension InstantPageHostedEmbed {
    func control(_ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        Platform.current.webEmbed(request(changed)).flatMap { InstantPageEmbedControl($0) }
    }

    func request(_ changed: @escaping (Value) -> Void) -> PlatformWebEmbed {
        PlatformWebEmbed(url: url, html: html, site: site, scrolls: enableScrolling, restrict: { LockdownMode.applyWebLockdown(to: $0) }, decide: { confirmPageNavigation(of: .webEmbeds, to: $0, completion: $1) }) { event, data in
            guard event == "resize_frame", let fields = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any],
                  let height = fields["height"] as? Int else { return }
            changed(.double(Double(height)))
        }
    }
}
