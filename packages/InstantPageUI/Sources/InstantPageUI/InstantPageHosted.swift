import Foundation
import LoomCore
import LoomUI

struct InstantPageHostedEmbed {
    let url: String?
    let html: String?
    let enableScrolling: Bool
}

final class InstantPageHostedControl: LoomHostProvider {
    private let embed: InstantPageWebEmbed

    var nativeHost: LoomHost { embed.webView }

    init(embed: InstantPageHostedEmbed, changed: @escaping (Value) -> Void) {
        self.embed = InstantPageWebEmbed(
            frame: .zero,
            url: embed.url,
            html: embed.html,
            enableScrolling: embed.enableScrolling,
            updateWebEmbedHeight: { changed(.double(Double($0))) }
        )
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
