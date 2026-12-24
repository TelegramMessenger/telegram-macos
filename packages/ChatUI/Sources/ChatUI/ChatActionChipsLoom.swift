import Foundation
import PlatformServices
import TelegramContext
import InlineStickerLayer
import ChatModeTypes
import InputView
import InputDataUI
import LoomCore
import LoomUI

final class ChatActionChipsLoom {
    let screen: ChatInputPartScreen
    var launch: ((ChatTextSendFlightSource, String) -> Void)?
    private var chips: [ChatCustomActionChip] = []

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        weak var owner: ChatActionChipsLoom?
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.actionchips", bundle: .module), environment: environment, frame: .zero, layers: { element in
            guard let chip = owner?.chips.first(where: { "chatActionChipEmoji:\($0.id):\($0.iconFileId ?? 0)" == element.style.image }), let id = chip.iconFileId else { return nil }
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: id, file: nil, emoji: chip.icon), size: element.frame.size), respectsLiteMode: false)
        }), screen.canAttach else { return nil }
        self.screen = screen
        owner = self
        screen.onEvent = { [weak self] in self?.perform($0, $1) }
    }

    static func popup(chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> PlatformWindow {
        let inset: CGFloat = 8
        let strip = ChatActionChipsLoom(context: context), view = strip?.screen.view
        if let strip { strip.screen.handle("update", [strip.show(chips), .bool(false)]) }
        let sides = strip?.screen.value(of: "size")?.asList?.compactMap(\.asDouble) ?? []
        let size = sides.count == 2 ? NSSize(width: sides[0], height: sides[1]) : .zero
        let popup = Hosts.current.popupPanel(NSRect(x: 0, y: 0, width: size.width + inset * 2, height: size.height + inset * 2), holding: strip)
        if let strip, let view {
            strip.screen.updateStandaloneFrame(NSRect(origin: NSPoint(x: inset, y: inset), size: size))
            popup.contentHost?.attachSlot(view, below: nil)
        }
        return popup
    }

    func show(_ chips: [ChatCustomActionChip]) -> Value {
        self.chips = chips
        return .list(chips.map { chip in
            let style: String
            switch chip.style {
            case .pinned: style = "pinned"
            case .suggested: style = "suggested"
            case .add: style = "add"
            }
            return ["id": .string(chip.id), "running": .bool(chip.isRunning), "title": .string(chip.title), "icon": .string(chip.icon),
                    "style": .string(style), "media": .string(chip.iconFileId.map { String($0) } ?? "")]
        })
    }

    private func perform(_ name: String, _ args: [Value]) {
        guard let id = args.last?.asString, let chip = chips.first(where: { $0.id == id }), let anchor = region(for: id) else { return }
        if name == "partTap" {
            if let launch, args.count == 5, args[1].isTruthy, let source = snapshot(id: id, textX: args[2].asDouble, baseline: args[3].asDouble) { launch(source, id) }
            chip.tap(anchor)
        } else if name == "partMenu" {
            let items = chip.menu(anchor)
            guard !items.isEmpty, let event = screen.menuEvent ?? Platform.current.input.currentEvent else { return }
            LoomMenuHost.present(items, event: event, for: anchor.view)
        }
    }

    private func region(for id: String) -> InteractionContentAnchor.Region? {
        guard let presenter = screen.presenter, let element = presenter.view.element(id: presenter.prefix + "chip.\(id)") else { return screen.partRegion }
        return InteractionContentAnchor.Region(view: presenter.view, rect: presenter.view.rect(of: element))
    }

    private func snapshot(id: String, textX: Double?, baseline: Double?) -> ChatTextSendFlightSource? {
        guard let presenter = screen.presenter, let window = presenter.view.window,
              let (image, frame) = presenter.view.renderedImage(ofElement: presenter.prefix + "chip.\(id)", scale: window.backingScaleFactor) else { return nil }
        let rect = presenter.view.convert(frame, to: nil)
        let start = presenter.view.convert(NSPoint(x: frame.minX + (textX ?? 0), y: frame.minY + (baseline ?? frame.height)), to: nil)
        return ChatTextSendFlightSource(contents: image, fieldRect: rect, textRect: rect, baseline: start)
    }
}

extension ChatControllerView {
    func setActionChips(_ chips: [ChatCustomActionChip]) {
        let had = actionChipsLoom != nil, document = inputView.document
        guard had || !chips.isEmpty, let current = actionChipsLoom ?? ChatActionChipsLoom(context: chatInteraction.interactionContext) else { return }
        current.launch = { [weak self] source, id in
            self?.launchChipFlight?(source)
            self?.inputView.document.drive("chipFlown", [.string(id)])
        }
        actionChipsLoom = chips.isEmpty ? nil : current
        let plan = document.drive("actionChips", [current.show(chips), .bool(had)])
        if !had { current.screen.attach(to: document, role: "actionchips", animated: true) }
        if chips.isEmpty { current.screen.detach(fade: plan["fade"]?.asDouble ?? 0) }
        if had == chips.isEmpty { inputChanged(height: inputView.height(for: frame.width), animated: true) }
    }
}
