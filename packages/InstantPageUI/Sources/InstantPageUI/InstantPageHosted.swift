import Cocoa
import LoomCore
import LoomUI

struct InstantPageHostedEmbed {
    let embedIndex: Int
    let url: String?
    let html: String?
    let enableScrolling: Bool
}

final class InstantPageHostedControl: LoomNativeControl {
    private let embed: InstantPageWebEmbed

    var view: NSView { embed.webView }

    init(embed: InstantPageHostedEmbed, changed: @escaping (Value) -> Void) {
        self.embed = InstantPageWebEmbed(
            frame: .zero,
            url: embed.url,
            html: embed.html,
            enableScrolling: embed.enableScrolling,
            updateWebEmbedHeight: { [embedIndex = embed.embedIndex] height in
                changed(.record([
                    "kind": .string("embedHeight"),
                    "embedIndex": .int(embedIndex),
                    "height": .double(Double(height))
                ]))
            }
        )
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
