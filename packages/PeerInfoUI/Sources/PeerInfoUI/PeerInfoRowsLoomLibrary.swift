import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PremiumStatusViews
import ShortPeerRow
import InlineStickers

enum PeerInfoRowsLoomLibrary {
    static let gradientSpace = "profileCard"

    static func media(item: @escaping () -> PeerInfoLoomRowsItem?) -> LoomNativeControlFactory {
        return { element, _ in
            guard element.kind == .media else { return nil }
            let source = element.style.image
            let addressPrefix = "peerRows:addressOnly:"
            if source.hasPrefix(addressPrefix), let index = Int(source.dropFirst(addressPrefix.count)),
               let current = item(), current.addressOnlyRow(at: index) != nil,
               let document = try? PeerInfoLoomRowsItem.source.bundledDocument() {
                return PeerInfoAddressOnlyControl(index: index, document: document, environment: current.environment, current: item)
            }
            guard source.hasPrefix(PeerInfoLoomRowsImages.personalChannelStatusPrefix) else { return nil }
            return PersonalChannelStatusMedia(source: source, item: item)
        }
    }

    private final class PersonalChannelStatusMedia: LoomNativeControl {
        private let container = View(frame: .zero)
        private let source: String
        private let item: () -> PeerInfoLoomRowsItem?
        private var control: PremiumStatusControl?

        var view: NSView { container }

        init(source: String, item: @escaping () -> PeerInfoLoomRowsItem?) {
            self.source = source
            self.item = item
            container.isEventLess = true
            refresh()
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            refresh(animated: animated)
        }

        private func refresh(animated: Bool = false) {
            guard let item = item(), let row = item.personalChannelRow, PeerInfoLoomRowsImages.personalChannelStatus(row.peer.id) == source else { return }
            let control = PremiumStatusControl.control(row.peer._asPeer(), account: item.context.account, inlinePacksContext: item.context.inlinePacksContext,
                                                       left: false, isSelected: false, isBig: true, color: theme.colors.accent,
                                                       cached: self.control, animated: animated)
            if control !== self.control {
                self.control?.removeFromSuperview()
                if let control {
                    control.setFrameOrigin(.zero)
                    container.addSubview(control)
                }
                self.control = control
            }
        }
    }

    static func make(state: Signal<Value, NoError>, item: @escaping () -> PeerInfoLoomRowsItem?,
                     images: PeerInfoLoomRowsImages, initialItem: PeerInfoLoomRowsItem) -> (libraries: LoomLibraries, avatars: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerRows])
        libraries.linkValue = { value in item()?.linkValue(value) }
        libraries.implementSource("peerRows.state") { _, _, push in
            let disposable = state.start(next: { push($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("peerRows.link") { args, call in
            guard let value = args.first?.text else { return }
            item()?.link(value, control: call.origin as? NSView)
        }
        libraries.implementAction("peerRows.button") { args, call in
            guard let index = args.first?.asInt, let kind = args.dropFirst().first?.text else { return }
            item()?.button(index, kind: kind, control: call.origin as? NSView)
        }
        return (libraries, images.withAvatars(for: initialItem))
    }
}
