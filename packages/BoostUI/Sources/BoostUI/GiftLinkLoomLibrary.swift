import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ShortPeerRow
import SceneEffectHooks
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

struct GiftLinkInfo: Equatable {
    var slug: String
    var fromPeerId: PeerId?
    var messageId: MessageId?
    var toPeerId: PeerId?
    var date: Int32
    var months: Int32
    var usedDate: Int32?
    var isGiveaway: Bool

    init(slug: String, fromPeerId: PeerId?, messageId: MessageId?, toPeerId: PeerId?, date: Int32, months: Int32, usedDate: Int32?, isGiveaway: Bool) {
        self.slug = slug
        self.fromPeerId = fromPeerId
        self.messageId = messageId
        self.toPeerId = toPeerId
        self.date = date
        self.months = months
        self.usedDate = usedDate
        self.isGiveaway = isGiveaway
    }

    init(_ info: PremiumGiftCodeInfo) {
        self.init(slug: info.slug, fromPeerId: info.fromPeerId, messageId: info.messageId, toPeerId: info.toPeerId, date: info.date, months: info.months, usedDate: info.usedDate, isGiveaway: info.isGiveaway)
    }
}

enum GiftLinkLoomLibrary {
    static func make(context: any AccountContextProtocol, info: GiftLinkInfo, paletteIdentity: @escaping () -> Int) -> (libraries: LoomLibraries, images: LoomPeerAvatars, media: LoomNativeControlFactory, hostText: LoomHostText) {
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(6) })
        let libraries = LoomLibraries([LoomTelegramLibraries.giftLink])
        let hostText = LoomHostText(limit: 10)
        let tableText = GiftLinkTableText(registry: hostText, paletteIdentity: paletteIdentity)
        libraries.implement("giftLink.tableRow", tableText.row)
        let linkBase = context.meUrlDisplayPrefix + "giftcode/"
        let link = linkBase + info.slug
        func window(_ call: LoomCall) -> Window {
            (call.origin as? NSView)?.window as? Window ?? context.window
        }
        libraries.implementSource("giftLink.state") { _, _, update in
            let fromPeer: Signal<EnginePeer?, NoError> = info.fromPeerId.map { context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
            let toPeer: Signal<EnginePeer?, NoError> = info.toPeerId.map { context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
            var appearanceRevision = 0
            let appearances = appearanceSignal |> distinctUntilChanged
            let disposable = combineLatest(queue: .mainQueue(), fromPeer, toPeer, appearances).start(next: { fromPeer, toPeer, _ in
                appearanceRevision += 1
                avatars.update([fromPeer, toPeer].compactMap { $0?._asPeer() })
                update(record(info, linkBase: linkBase, accountPeerId: context.peerId, fromPeer: fromPeer, toPeer: toPeer, appearanceRevision: appearanceRevision))
            })
            return { disposable.dispose() }
        }
        libraries.implement("giftLink.columnWidth") { args in
            let titles = args.first?.asList ?? []
            let measurementWidth = args.dropFirst().first?.asDouble.map { viewportWidth in
                max(CGFloat.leastNonzeroMagnitude, CGFloat(viewportWidth) / 1.5 - 40)
            } ?? .greatestFiniteMagnitude
            let widths = titles.map { title -> CGFloat in
                let text = NSAttributedString.initialize(string: title.text, color: theme.colors.text, font: .normal(.text))
                return TextSystem.shapeAttributedText(text, maxWidth: measurementWidth, alignment: .natural)?.size.width ?? 0
            }
            return .double(Double(10 + (widths.max() ?? 0) + 10))
        }
        libraries.implementAction("giftLink.copy") { _, _ in
            copyToClipboard(link)
        }
        libraries.implementAction("giftLink.share") { _, call in
            AppActions.perform(.boostShareLink, context, (link, window(call)))
        }
        libraries.implementAction("giftLink.openPeer") { args, call in
            guard args.count == 2, let id = Int64(args[1].text) else { return }
            AppActions.perform(.boostOpenPeerInfo, context, (context.bindings.rootNavigation(), PeerId(id)))
            call.send(args[0].text, [])
        }
        libraries.implementAction("giftLink.openMessage") { args, call in
            guard let event = args.first?.text, let messageId = info.messageId else { return }
            AppActions.perform(.boostConfirmLockdownChatNavigation, context, (messageId.peerId, {
                call.send(event, [])
                if let controller = AppActions.perform(.boostMakeChatAdditionControllerWithFocus, context, (.peer(messageId.peerId), .init(messageId: messageId))) {
                    context.bindings.rootNavigation().push(controller)
                }
            }))
        }
        libraries.implementAction("giftLink.apply") { _, call in
            _ = context.engine.payments.applyPremiumGiftCode(slug: info.slug).start()
            FeatureSceneEffectsHooks.playConfetti(for: window(call))
        }
        return (libraries, avatars, sceneMedia, hostText)
    }

    static func record(_ info: GiftLinkInfo, linkBase: String, accountPeerId: PeerId, fromPeer: EnginePeer?, toPeer: EnginePeer?, appearanceRevision: Int) -> Value {
        func peer(_ peer: EnginePeer?) -> Value {
            guard let peer else { return .null }
            return .record([
                "id": .string(String(peer.id.toInt64())),
                "title": .string(String(decoding: peer._asPeer().displayTitle.utf16.prefix(400_000), as: UTF16.self)),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
            ])
        }
        let linkLimit = 16_384
        let boundedBase = linkBase.utf16.prefix(linkLimit)
        let boundedSlug = info.slug.utf16.prefix(linkLimit - boundedBase.count)
        return .record([
            "ready": .bool(true),
            "appearanceRevision": .int(appearanceRevision),
            "linkBase": .string(String(decoding: boundedBase, as: UTF16.self)),
            "slug": .string(String(decoding: boundedSlug, as: UTF16.self)),
            "fromPeerId": info.fromPeerId.map { .string(String($0.toInt64())) } ?? .null,
            "toPeerId": info.toPeerId.map { .string(String($0.toInt64())) } ?? .null,
            "accountPeerId": .string(String(accountPeerId.toInt64())),
            "isGiveaway": .bool(info.isGiveaway),
            "messageId": info.messageId.map { .int(Int($0.id)) } ?? .null,
            "months": .int(Int(info.months)),
            "date": .string(stringForFullDate(timestamp: info.date)),
            "usedDate": info.usedDate.map { .string(stringForFullDate(timestamp: $0)) } ?? .null,
            "from": peer(fromPeer),
            "to": peer(toPeer),
        ])
    }

    static let sceneMedia: LoomNativeControlFactory = { element, _ in
        guard element.kind == .media, element.style.image == "giftLink:scene" else { return nil }
        return SceneControl()
    }

    private final class SceneView: View {
        let scene = FeatureSceneEffectsHooks.makePremiumStarSceneView(frame: NSMakeRect(0, 0, 340, 180))

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(scene)
            layer?.masksToBounds = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func layout() {
            super.layout()
            scene.center()
        }
    }

    private final class SceneControl: LoomNativeControl {
        private let container = SceneView(frame: NSMakeRect(0, 0, 340, 100))
        var view: NSView { container }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }
}
