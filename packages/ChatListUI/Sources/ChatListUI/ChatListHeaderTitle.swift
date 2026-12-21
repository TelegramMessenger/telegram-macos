import QuartzCore
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import FeatureNavigation
import LoomCore
import LoomUI

final class ChatListHeaderTitle {
    private struct Key: Equatable {
        var text: String
        var maxWidth: CGFloat
        var theme: ObjectIdentifier
        var contacts: Bool
        var palette: Int
    }

    let registry = LoomHostText(limit: 1)
    var statusPlacement: (() -> (window: Window, frame: NSRect)?)?
    private(set) var badge: PremiumStatusLayer?
    private var hasStatus = false
    private var badgeGeneration = 0
    private weak var effectPanel: Window?
    private var key: Key?
    private var record: Value = .record([:])

    deinit {
        closeEffectPanel()
    }

    func caption(_ text: String, maxWidth: CGFloat, contacts: Bool, palette: LoomTheme) -> Value {
        let key = Key(text: text, maxWidth: maxWidth, theme: ObjectIdentifier(theme), contacts: contacts, palette: palette.identity)
        if key == self.key { return withStatus(record) }
        self.key = key
        let layout = TextSystem.shapeSpans(text, font: .init(size: 14, weight: "medium"), color: .token("text"), theme: palette, maxWidth: max(1, maxWidth), alignment: .natural, lineLimit: 1)
        let spans: Value
        if let layout {
            let styled = contacts ? layout.withPaletteIdentity(palette.identity) : layout.withFixedColors()
            spans = LoomHostText.spans(id: "title", generation: registry.register("title", styled), text: text)
        } else {
            registry.unregister("title")
            spans = .list([])
        }
        let size = layout?.size ?? .zero
        record = .record(["text": .string(text), "spans": spans, "width": .double(Double(size.width)), "height": .double(Double(size.height))])
        return withStatus(record)
    }

    private func withStatus(_ record: Value) -> Value {
        guard case var .record(fields) = record else { return record }
        fields["status"] = .bool(hasStatus)
        fields["statusKey"] = .string(statusKey)
        fields["statusWidth"] = .double(Double(badge?.size.width ?? 0))
        fields["statusHeight"] = .double(Double(badge?.size.height ?? 0))
        return .record(fields)
    }

    private var statusKey: String { "chatlist.header.status:\(badgeGeneration)" }

    func hostedLayer(for element: Element) -> LoomHostedLayer? {
        element.style.image == statusKey ? badge : nil
    }

    func updateStatus(_ peer: Peer?, context: any AccountContextProtocol, animated: Bool) {
        guard let peer else {
            hasStatus = false
            badge = nil
            closeEffectPanel()
            return
        }
        var interactiveStatus: (fileId: Int64?, rect: NSRect?)? = nil
        if hasStatus, statusPlacement?() != nil, let interactive = AppActions.perform(.chatListTakeInteractiveStatus, context, ()) ?? nil, !context.isLite(.emoji_effects) {
            interactiveStatus = interactive
        }
        hasStatus = true
        if badge != nil, interactiveStatus?.fileId != nil {
            badge = nil
            badgeGeneration += 1
        }
        if let current = PremiumStatusLayer.layer(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, isBig: true, playTwice: true, cached: badge, animated: animated) {
            if current !== badge {
                badge = current
                badgeGeneration += 1
            }
        } else {
            badge = nil
        }
        if let interactive = interactiveStatus {
            playAnimation(interactive, context: context)
        }
    }

    private func closeEffectPanel() {
        if let panel = effectPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        effectPanel = nil
    }

    private func playAnimation(_ status: (fileId: Int64?, rect: NSRect?), context: any AccountContextProtocol) {
        guard let badge, let fileId = status.fileId else { return }

        badge.playbackSuspended = true
        badge.layer.isHidden = true

        let play: () -> Void = { [weak self, weak badge] in
            guard let self, let badge else { return }
            badge.layer.isHidden = false
            badge.playbackSuspended = false
            guard let placement = self.statusPlacement?() else { return }

            let panel = Window(contentRect: NSMakeRect(0, 0, 160, 120), styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
            panel._canBecomeMain = false
            panel._canBecomeKey = false
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false

            guard let player = FeatureSceneEffectsHooks.makeCustomReactionEffectView(frame: NSMakeSize(160, 120).bounds, context: context, fileId: fileId, onFinish: { [weak panel] in
                if let panel = panel {
                    panel.parent?.removeChildWindow(panel)
                    panel.orderOut(nil)
                }
            }) else {
                return
            }
            self.effectPanel = panel

            let center = placement.frame
            let rect = CGRect(x: center.midX - player.frame.width / 2, y: center.midY - player.frame.height / 2, width: player.frame.width, height: player.frame.height)
            panel.setFrame(placement.window.convertToScreen(rect), display: true)
            panel.contentView?.addSubview(player)
            placement.window.addChildWindow(panel, ordered: .above)
        }
        if let fromRect = status.rect, let toRect = statusPlacement?()?.frame {
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: badge.layer.frame.size)

            let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
            let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)

            let completed: (Bool) -> Void = { [weak self] _ in
                DispatchQueue.main.async {
                    guard self != nil else { return }
                    play()
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                }
            }
            LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: context.window, completion: completed)
        } else {
            play()
        }
    }
}
