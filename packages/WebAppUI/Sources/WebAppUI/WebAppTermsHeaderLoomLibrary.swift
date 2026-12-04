import AlertsUI
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import PremiumStatusUI
import ShortPeerRow
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum WebAppTermsHeaderLoomLibrary {
    public static func header(context: any AccountContextProtocol, peer: EnginePeer, onInfo: @escaping () -> Void) -> ModalAlertData.Header {
        let rawPeer = peer._asPeer()
        let sideInset: CGFloat = 20
        let statusSpacing: CGFloat = 4
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(18) })
        avatars.update([rawPeer])
        let layers: LoomHostedLayerFactory = { element in
            LoomEmojiStatusLayer.make(element, avatars: avatars, context: context)
        }

        let title = TelegramUtilsHooks.shared.peerTitle(rawPeer)
        let titleText = NSAttributedString.initialize(string: title, font: .medium(.header))
        let infoText = measuredInfo()
        let statusSize = PremiumStatusControl.controlSize(rawPeer, false, left: false)

        var state: [String: Value] = [
            "title": .string(title),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
        ]
        if let statusSize {
            state["mark"] = .string("peerStatus:\(peer.id.toInt64())")
            state["markWidth"] = .int(Int(statusSize.width))
            state["markHeight"] = .int(Int(statusSize.height))
        }

        let region = ModalAlertData.LoomRegion(
            source: .bundled(id: "webapp.terms_header", bundle: .module),
            state: state,
            height: { width in
                let statusWidth = statusSize.map { statusSpacing + $0.width } ?? 0
                let titleHeight = TextSystem.shapeAttributedText(titleText, maxWidth: width - sideInset * 2 - statusWidth, alignment: .center)?.size.height ?? 0
                let infoHeight = infoText.flatMap { TextSystem.shapeAttributedText($0, maxWidth: width - sideInset * 2, alignment: .center)?.size.height } ?? 0
                return 20 + 50 + 10 + titleHeight + (infoText == nil ? 0 : 5 + infoHeight)
            },
            account: context,
            images: avatars,
            layers: layers,
            onEvent: { name, _ in
                if name == "info" {
                    onInfo()
                }
            }
        )
        return ModalAlertData.Header(id: "header", loom: region)
    }

    private static func measuredInfo() -> NSAttributedString? {
        let attributes = MarkdownAttributes(
            body: MarkdownAttributeSet(font: .normal(.text), textColor: .black),
            bold: MarkdownAttributeSet(font: .bold(.text), textColor: .black),
            link: MarkdownAttributeSet(font: .medium(.text), textColor: .black),
            linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents) }
        )
        let text = parseMarkdownIntoAttributedString(L.bot.moreAbout, attributes: attributes)
        return text.length > 0 ? text : nil
    }
}
