import AppKit
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InputDataUI
import ShortPeerRow
import PremiumStatusViews
import LoomCore
import LoomUI

final class LabPeerStatusMedia: View, LoomNativeControl {
    private let peerId: PeerId
    private let left: Bool
    private let selected: Bool
    private let context: LabAccountContext
    private var control: PremiumStatusControl?
    private var resolved = false
    private let disposable = MetaDisposable()

    var view: NSView { self }

    static func make(_ source: String, context: LabAccountContext) -> LabPeerStatusMedia? {
        guard source.hasPrefix("peerStatus:") else { return nil }
        let parts = source.dropFirst("peerStatus:".count).split(separator: ":")
        guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
        return LabPeerStatusMedia(PeerId(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context)
    }

    private init(_ peerId: PeerId, left: Bool, selected: Bool, context: LabAccountContext) {
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.context = context
        super.init(frame: .zero)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if alphaValue != element.style.opacity {
            alphaValue = element.style.opacity
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard !resolved, superview != nil else { return }
        resolved = true
        if let peer = screenPeer() {
            set(peer)
        } else {
            disposable.set((context.account.postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                self?.set(peer)
            }))
        }
    }

    private func screenPeer() -> Peer? {
        var view = superview
        while let current = view {
            if current is LoomView {
                return (LoomScreenController.owner(of: current)?.images as? LoomPeerAvatars)?.peer(peerId)
            }
            view = current.superview
        }
        return nil
    }

    private func set(_ peer: Peer) {
        let control = PremiumStatusControl.control(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: left, isSelected: selected, cached: self.control, animated: false)
        if control !== self.control {
            self.control?.removeFromSuperview()
            if let control { addSubview(control) }
            self.control = control
        }
    }

    deinit {
        disposable.dispose()
    }
}
