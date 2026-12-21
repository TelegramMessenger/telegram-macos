import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomUI

public final class AltTabSwitcher {
    fileprivate weak var controller: LoomScreenModal?
    private var flagsMonitor: PlatformObservation?

    public func isLoaded() -> Bool {
        controller?.isLoaded() ?? false
    }

    public func selectNext() {
        controller?.screen.handle("step", [.int(1)])
    }

    public func selectPrevious() {
        controller?.screen.handle("step", [.int(-1)])
    }

    deinit {
        stopInput()
    }

    fileprivate func startInput() {
        flagsMonitor = Platform.current.input.monitorLocal(matching: .flagsChanged) { [weak self] event in
            if !event.modifierFlags.contains(.control) {
                self?.controller?.screen.handle("confirm")
            }
            return event
        }
    }

    fileprivate func stopInput() {
        flagsMonitor?.cancel()
        flagsMonitor = nil
    }
}

public func AltTabSwitcherController(context: any AccountContextProtocol, data: AltTabSwitcherData) -> (controller: LoomScreenModal, switcher: AltTabSwitcher)? {
    guard !data.isEmpty, let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let switcher = AltTabSwitcher()
    guard let controller = makeAltTabSwitcherScreen(context: context, environment: environment, peers: data.peers, switcher: switcher) else { return nil }
    return (controller, switcher)
}

func makeAltTabSwitcherScreen(context: any AccountContextProtocol, environment: LoomUIEnvironment, peers: [Peer], switcher: AltTabSwitcher) -> LoomScreenModal? {
    let images = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(22) })
    images.update(peers)
    let controller = LoomScreens.make(
        .bundled(id: "chat.switcher", bundle: .module),
        environment: environment,
        account: context,
        state: ["ids": .list(peers.map { .string(String($0.id.toInt64())) }), "savedImage": .string(LoomPeerAvatars.savedLookName(context.peerId, accountPeerId: context.peerId))],
        images: images,
        meta: ["width": .int(min(4, peers.count) * 80), "height": .int(peers.count > 4 ? 170 : 90)],
        onClose: { switcher.stopInput() }
    ) as? LoomScreenModal
    switcher.controller = controller
    controller?.screen.onEvent = { name, args in
        guard name == "announce", Platform.accessibilityTreeEnabled, let title = args.first?.text, !title.isEmpty else { return }
        Platform.current.accessibility.announce(title)
    }
    if controller != nil { switcher.startInput() }
    return controller
}

public struct AltTabSwitcherData {
    public let peers: [Peer]
    public let isEmpty: Bool

    public init(peers: [Peer]) {
        self.peers = peers
        self.isEmpty = peers.isEmpty
    }
}

public func preloadAltTabSwitcherData(context: any AccountContextProtocol) -> Signal<AltTabSwitcherData, NoError> {
    return context.recentlyUserPeerIds
        |> mapToSignal { [weak context] peerIds -> Signal<AltTabSwitcherData, NoError> in
            let recentPeerIds = Array(peerIds.prefix(8))

            guard !recentPeerIds.isEmpty, let context = context else {
                return .single(AltTabSwitcherData(peers: []))
            }

            let data = context.engine.data
            return data.get(EngineDataList(recentPeerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
                |> mapToSignal { peers -> Signal<AltTabSwitcherData, NoError> in
                    let shownIds = peers.compactMap { peer -> PeerId? in
                        guard let peer else { return nil }
                        if case let .secretChat(chat) = peer {
                            return chat.regularPeerId
                        }
                        return peer.id
                    }
                    return data.get(EngineDataList(shownIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
                        |> map { AltTabSwitcherData(peers: $0.compactMap { $0?._asPeer() }) }
                }
        }
}
