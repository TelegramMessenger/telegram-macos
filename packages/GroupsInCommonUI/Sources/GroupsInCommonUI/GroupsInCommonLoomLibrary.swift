import AppAnalytics
import Cocoa
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

public struct GroupsInCommonColors {
    let text: NSColor
    let background: NSColor
    let border: NSColor

    public init(text: NSColor, background: NSColor, border: NSColor) {
        self.text = text
        self.background = background
        self.border = border
    }
}

enum GroupsInCommonLoomLibrary {
    struct State {
        let peers: [RenderedPeer]
        let theme: GroupsInCommonColors?
        let visibility: HiddenChatsVisibility
        let canLoadMore: Bool
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, standalone: Bool, profileColors: Signal<GroupsInCommonColors?, NoError>, analyticsContext: AnalyticsContext?) -> (libraries: LoomLibraries, images: LoomPeerAvatars, origin: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        let groups = Promise<GroupsInCommonContext>()
        let peer = origin.preservingPresentation(getPeerView(peerId: peerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue)
        let account = context.account
        let engine = context.engine
        groups.set(peer |> map { peer in
            let resolvedPeerId = peer?.id ?? peerId
            let resolvedOrigin = Analytics.shared.captureContext(engine: engine, peerId: resolvedPeerId, inherited: origin)
            if resolvedOrigin.isExcluded { origin.scope?.exclude() }
            let presentation = resolvedOrigin.beginPresentation()
            defer { presentation.end() }
            return GroupsInCommonContext(account: account, peerId: resolvedPeerId)
        })
        let groupState = origin.preservingPresentation(groups.get()) |> mapToSignal { origin.preservingPresentation($0.state) }
        let rowTheme: Signal<GroupsInCommonColors?, NoError> = standalone ? .single(nil) : profileColors
        let state = combineLatest(groupState, rowTheme, HiddenChatsContext.context(for: account).visibility) |> map { groups, theme, visibility in
            State(peers: groups.peers, theme: theme, visibility: visibility, canLoadMore: groups.dataState == .ready(canLoadMore: true))
        }
        let (libraries, images) = make(context: context, state: origin.preservingPresentation(state), loadMore: {
            _ = origin.preservingPresentation(groups.get() |> take(1)).start(next: { $0.loadMore() })
        }, open: { [weak context] id in
            guard let context else { return }
            let chatOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: id, inherited: origin)
            let presentation = chatOrigin.beginPresentation()
            defer { presentation.end() }
            AppActions.perform(.groupsInCommonOpenChat, context, (id, chatOrigin))
        })
        return (libraries, images, origin)
    }

    static func make(context: any AccountContextProtocol, state: Signal<State, NoError>, loadMore: @escaping () -> Void, open: @escaping (PeerId) -> Void) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupsInCommon])
        let images = LoomPeerAvatars(account: context.account)
        libraries.implementSource("groupsInCommon.state") { _, _, update in
            let disposable = (state |> deliverOnMainQueue).start(next: { state in
                let peers = state.peers.filter { state.visibility.isVisible($0.peerId) }.compactMap(\.chatMainPeer)
                images.update(peers)
                update(.record([
                    "ready": .bool(true),
                    "peers": .list(peers.map { peer in
                        .record([
                            "id": .string(String(peer.id.toInt64())),
                            "title": .string(peer.displayTitle),
                            "avatar": .string(LoomPeerAvatars.name(peer.id)),
                        ])
                    }),
                    "canLoadMore": .bool(state.canLoadMore),
                    "theme": state.theme.map(themeRecord) ?? .null,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("groupsInCommon.loadMore") { _, _ in loadMore() }
        libraries.implementAction("groupsInCommon.open") { args, _ in
            guard let value = args.first?.asString, let id = Int64(value) else { return }
            open(PeerId(id))
        }
        return (libraries, images)
    }

    static func configure(_ controller: ViewController?, standalone: Bool, origin: AnalyticsContext? = nil) -> ViewController? {
        guard let screen = controller as? LoomScreenController else { return controller }
        screen.analyticsContext = origin
        screen.scrollElasticity = .none
        if standalone {
            screen.bar = .init(height: 50)
        } else {
            screen.isEmbeddedPage = true
            screen.analyticsScreen = .peerInfoMediaGroupsInCommon
        }
        return screen
    }

    private static func themeRecord(_ theme: GroupsInCommonColors) -> Value {
        .record([
            "text": .string(hex(theme.text)),
            "background": .string(hex(theme.background)),
            "border": .string(hex(theme.border)),
        ])
    }

    private static func hex(_ color: NSColor) -> String {
        guard let color = color.usingColorSpace(.sRGB) else { return "#00000000" }
        func byte(_ component: CGFloat) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent), byte(color.alphaComponent))
    }
}
