import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChatHooks
import InputDataUI
import LoomPeerImages
import LoomCore
import LoomTelegram
import LoomUI

public enum AffiliateLoomLibrary {
    private final class Programs {
        var connected: [AffiliateProgram] = []
        var suggested: [String: [AffiliateProgram]] = [:]

        func link(id: String) -> AffiliateProgram? {
            connected.first { Self.linkId($0.connected?.url) == id }
        }

        func contains(peerId: PeerId) -> Bool {
            connected.contains { $0.peer.id == peerId } || suggested.values.contains { rows in rows.contains { $0.peer.id == peerId } }
        }

        func update(_ update: (Value) -> Void, avatars: LoomPeerAvatars?, visibility: FeatureHiddenChatsVisibility? = nil) {
            let visible = connected.filter { visibility?.allowsActivity(from: $0.peer.id) ?? true }
            avatars?.update((visible + suggested.values.flatMap { $0 }).map { $0.peer._asPeer() })
            let connectedURLs = Dictionary(connected.map { ($0.peer.id, $0.connected?.url) }, uniquingKeysWith: { first, _ in first })
            update(.record([
                "connected": .list(visible.map { record($0, linkURL: $0.connected?.url) }),
                "suggested": .record(suggested.mapValues { list in
                    .list(list.map { record($0, linkURL: connectedURLs[$0.peer.id] ?? nil) })
                }),
            ]))
        }

        static func linkId(_ url: String?) -> String {
            url.map { "connected:\($0)" } ?? ""
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, onlyDemo: Bool) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let programs = Programs()
        let avatars = avatarSource(context: context)
        let date = context.engine.peers.suggestedStarRefBots(id: peerId, sortMode: .date)
        let profitability = context.engine.peers.suggestedStarRefBots(id: peerId, sortMode: .profitability)
        let revenue = context.engine.peers.suggestedStarRefBots(id: peerId, sortMode: .revenue)
        let suggested = ["date": date, "profitability": profitability, "revenue": revenue]
        let connected = onlyDemo ? nil : context.engine.peers.connectedStarRefBots(id: peerId)
        let connectedItems = connected.map { $0.state |> map { $0.items } } ?? .single([])
        let libraries = LoomLibraries([LoomTelegramLibraries.affiliate])
        libraries.implementSource("affiliate.programs") { _, _, update in
            let disposable = (combineLatest(connectedItems, date.state, profitability.state, revenue.state, FeatureHiddenChatsHooks.context(for: context.account).visibility)
                |> deliverOnMainQueue).start(next: { connectedItems, date, profitability, revenue, visibility in
                    programs.connected = connectedItems.map { item in
                        AffiliateProgram(peer: item.peer, commission: item.commissionPermille, commission2: 0, duration: item.durationMonths ?? .max, date: context.timestamp, revenue: .zero, connected: .init(url: item.url, revenue: item.revenue, participants: item.participants))
                    }
                    programs.suggested = ["date": date.items.map(AffiliateProgram.init), "profitability": profitability.items.map(AffiliateProgram.init), "revenue": revenue.items.map(AffiliateProgram.init)]
                    programs.update(update, avatars: avatars, visibility: visibility)
                })
            return { disposable.dispose() }
        }
        libraries.implementAction("affiliate.loadMore") { args, _ in
            suggested[args[0].text]?.loadMore()
        }
        libraries.implementAction("affiliate.openApp") { args, _ in
            guard let rawId = Int64(args[0].text) else { return }
            let id = PeerId(rawId)
            guard programs.contains(peerId: id) else { return }
            AppActions.perform(.affiliateOpenPeerInfo, context, id)
        }
        libraries.implementAction("affiliate.openProgram") { args, call in
            let rowId = args[1].text
            guard let program = programs.suggested[args[0].text]?.first(where: { String($0.peer.id.toInt64()) == rowId }) else { return }
            guard let modal = Affiliate_ProgramPreview(context: context, peerId: peerId, program: program, joined: { _ in }) else { return }
            present(modal, context: context, call: call, rowId: rowId)
        }
        libraries.implementAction("affiliate.openLink") { args, call in
            guard let program = programs.link(id: args[0].text),
                  let modal = LoomScreens.modal("affiliate.link", context: context, state: AffiliateLinkLoomLibrary.state(program: program), native: ["peerId": peerId, "botId": program.peer.id]) else { return }
            present(modal, context: context, call: call, rowId: args[1].text)
        }
        libraries.implementAction("affiliate.copyLink") { args, call in
            guard let url = programs.link(id: args[0].text)?.connected?.url else { return }
            copyToClipboard(url)
            call.send(args[1].text, [])
        }
        libraries.implementAction("affiliate.leave") { args, _ in
            guard let url = programs.link(id: args[0].text)?.connected?.url else { return }
            connected?.remove(url: url)
        }
        return (libraries, avatars)
    }

    private static func record(_ program: AffiliateProgram, linkURL: String?) -> Value {
        let peerId = String(program.peer.id.toInt64())
        return .record([
            "id": .string(program.connected == nil ? peerId : Programs.linkId(linkURL)),
            "peerId": .string(peerId),
            "title": .string(program.peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(program.peer.id)),
            "commission": .int(Int(program.commission)),
            "bonus": .int(Int(program.commission2)),
            "months": .int(Int(program.duration)),
            "linkURL": linkURL.map(Value.string) ?? .null,
        ])
    }

    private static func avatarSource(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    private static func present(_ modal: ModalViewController, context: any AccountContextProtocol, call: LoomCall, rowId: String) {
        let view = call.origin as? LoomView
        showModal(with: modal, for: (view?.window as? Window) ?? context.window, morphSource: { [weak view] in
            view?.interactionView(id: rowId)
        })
    }

    public static func linkBadge(background: NSColor, accent: NSColor, foreground: NSColor) -> CGImage? {
        let icon = TelegramThemeHooks.shared.image(.iconAffiliateLinkSmallBadge).precomposed(foreground)
        return generateImage(NSMakeSize(20, 20), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.round(size, size.width / 2)
            context.setFillColor(background.cgColor)
            context.fill(size.bounds)
            context.setFillColor(accent.cgColor)
            context.fillEllipse(in: size.bounds.insetBy(dx: 2, dy: 2))
            context.draw(icon, in: size.bounds.focus(icon.systemSize))
        })
    }

    public static let media: LoomNativeControlFactory = { element, _ in
        element.style.image == "affiliate:coin" ? AffiliateCoinMedia() : nil
    }

    #if DEBUG
    public static func parity(context: any AccountContextProtocol, suggested: [AffiliateProgram], connected: [AffiliateProgram]) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let programs = Programs()
        let avatars = avatarSource(context: context)
        programs.connected = connected
        programs.suggested = suggested.isEmpty ? [:] : ["date": suggested, "profitability": suggested, "revenue": suggested]
        let libraries = LoomLibraries([LoomTelegramLibraries.affiliate])
        libraries.implementSource("affiliate.programs") { _, _, update in
            programs.update(update, avatars: avatars)
            return {}
        }
        return (libraries, avatars)
    }
    #endif
}

public struct AffiliateCoinSceneHost {
    public let view: NSView
    public let playAgain: () -> Void

    public init(view: NSView, playAgain: @escaping () -> Void) {
        self.view = view
        self.playAgain = playAgain
    }
}

public enum AffiliateUIHooks {
    public static var makeCoinScene: (CGSize) -> AffiliateCoinSceneHost? = { _ in nil }
}

private final class AffiliateCoinMedia: LoomNativeControl {
    let view = NSView(frame: .zero)
    private var scene: AffiliateCoinSceneHost?
    private var replay: SwiftSignalKit.Timer?

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func frame(for rect: CGRect) -> CGRect {
        let frame = CGRect(x: rect.minX, y: rect.minY - 30, width: rect.width, height: 150)
        if let scene {
            scene.view.setFrameOrigin(NSPoint(x: round((frame.width - scene.view.frame.width) / 2), y: 0))
        } else if frame.width > 0, let scene = AffiliateUIHooks.makeCoinScene(frame.size) {
            view.addSubview(scene.view)
            self.scene = scene
            let playAgain = scene.playAgain
            let replay = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: {
                playAgain()
            }, queue: .mainQueue())
            self.replay = replay
            replay.start()
        }
        return frame
    }

    deinit {
        replay?.invalidate()
    }
}
