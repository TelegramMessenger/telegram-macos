import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import Localization
import ShortPeerRow
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public final class AltTabSwitcher {
    weak var controller: ViewController?
    private var input: ((Value) -> Void)?
    private var flagsMonitor: Any?
    private var seq = 0

    public func isLoaded() -> Bool {
        controller?.isLoaded() ?? false
    }

    public func selectNext() {
        send(delta: 1, released: false)
    }

    public func selectPrevious() {
        send(delta: -1, released: false)
    }

    deinit {
        stopInput()
    }

    fileprivate func startInput(_ update: @escaping (Value) -> Void) {
        stopInput()
        input = update
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if !event.modifierFlags.contains(.control) {
                self?.send(delta: 0, released: true)
            }
            return event
        }
    }

    fileprivate func stopInput() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
        flagsMonitor = nil
        input = nil
    }

    private func send(delta: Int, released: Bool) {
        seq += 1
        input?(.record(["seq": .int(seq), "delta": .int(delta), "released": .bool(released)]))
    }
}

enum AltTabSwitcherLoomLibrary {
    static func make(context: any AccountContextProtocol, peers: [Peer], switcher: AltTabSwitcher) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.altTab])
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(22) })
        let accountPeerId = context.peerId
        libraries.implementSource("altTab.peers") { _, _, update in
            images.update(peers)
            update(record(peers, accountPeerId: accountPeerId))
            return {}
        }
        libraries.implementSource("altTab.input") { _, _, update in
            switcher.startInput(update)
            return { switcher.stopInput() }
        }
        libraries.implementAction("altTab.open") { args, _ in
            guard let raw = args.first.flatMap({ Int64($0.text) }) else { return }
            AppActions.perform(.quickSwitcherNavigateToChat, context, (context.bindings.rootNavigation(), .peer(PeerId(raw))))
        }
        libraries.implementAction("altTab.announce") { args, _ in
            guard TGUIKitAccessibility.isEnabled, NSWorkspace.shared.isVoiceOverEnabled, let title = args.first?.text, !title.isEmpty else { return }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        return (libraries, images)
    }

    static func record(_ peers: [Peer], accountPeerId: PeerId) -> Value {
        .record([
            "ready": .bool(true),
            "items": .list(peers.enumerated().map { index, peer in
                let saved = peer.id == accountPeerId
                return .record([
                    "index": .int(index),
                    "id": .string(String(peer.id.toInt64())),
                    "title": .string(saved ? L.peer.savedMessages : peer.compactDisplayTitle),
                    "avatar": .string(saved ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: accountPeerId) : LoomPeerAvatars.name(peer.id)),
                ])
            }),
        ])
    }

    static func size(_ count: Int) -> NSSize {
        NSMakeSize(CGFloat(min(4, count)) * 80, CGFloat(count > 4 ? 2 : 1) * 80 + 10)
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

            return context.account.postbox.multiplePeersView(recentPeerIds)
                |> take(1)
                |> map { view -> AltTabSwitcherData in
                    var orderedPeers: [Peer] = []
                    for peerId in recentPeerIds {
                        if let peer = view.peers[peerId] {
                            if let secretChat = peer as? TelegramSecretChat {
                                if let associatedPeerId = secretChat.associatedPeerId, let associatedPeer = view.peers[associatedPeerId] {
                                    orderedPeers.append(associatedPeer)
                                }
                            } else {
                                orderedPeers.append(peer)
                            }
                        }
                    }
                    return AltTabSwitcherData(peers: orderedPeers)
                }
        }
}
