import Cocoa
import LoomCore

extension InstantPageHostedControl {
    func buildWebEmbed(embedIndex: Int, url: String?, html: String?, enableScrolling: Bool, size: CGSize) {
        let embed = InstantPageWebEmbed(
            frame: NSRect(origin: .zero, size: size),
            url: url,
            html: html,
            enableScrolling: enableScrolling,
            updateWebEmbedHeight: { [weak self] height in
                self?.changed(.record([
                    "kind": .string("embedHeight"),
                    "embedIndex": .int(embedIndex),
                    "height": .double(Double(height))
                ]))
            }
        )
        webEmbed = embed
        wrapper.addSubview(embed.webView)
        hostedView = embed.webView
    }
}
