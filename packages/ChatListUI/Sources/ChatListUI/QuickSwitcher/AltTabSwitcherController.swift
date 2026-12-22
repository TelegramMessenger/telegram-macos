import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomUI

public final class AltTabSwitcher: LoomBoundLibrary {
    fileprivate weak var controller: LoomScreenModal?
    private var flagsMonitor: PlatformObservation?
    private let savedImage: String

    public init?(_ arguments: LoomScreenArguments) {
        guard let id = arguments.context?.peerId else { return nil }
        savedImage = LoomPeerAvatars.savedLookName(id, accountPeerId: id)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.state["savedImage"] = .string(savedImage) }

    public func attach(_ screen: LoomScreenController) {
        controller = screen.hostModal
        screen.onEvent = { name, args in
            guard name == "announce", Platform.accessibilityTreeEnabled, let title = args.first?.text, !title.isEmpty else { return }
            Platform.current.accessibility.announce(title)
        }
        startInput()
    }

    public func close() { stopInput() }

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
