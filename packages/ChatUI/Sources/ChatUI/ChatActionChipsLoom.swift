import Foundation
import PlatformServices
import TelegramTheme
import TelegramContext
import InlineStickerLayer
import ChatModeTypes
import InputView
import InputDataUI
import Localization
import LoomCore
import LoomUI

final class ChatActionChipsLoom {
    private static let planDocument = try? LoomScreenSource.bundled(id: "chat.input.actionchips.plan", bundle: .module).bundledDocument()
    private static let metrics: LoomRecord = {
        guard case let .record(metrics)? = planDocument?.state.first(where: { $0.name == "metrics" })?.initial else { return LoomRecord() }
        return metrics
    }()
    static let fadeDuration = metrics["fade"]?.asDouble ?? 0

    private final class Language: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }
    }

    let screen: ChatInputPartScreen
    var launch: ((ChatTextSendFlightSource) -> Void)?
    var groupedGlass = false {
        didSet {
            guard groupedGlass != oldValue else { return }
            push()
        }
    }
    private(set) var chips: [ChatCustomActionChip] = []

    private let context: any AccountContextProtocol
    private let planner: LoomRuntime
    private let vertical: Bool
    private var records: [LoomRecord] = []
    private(set) var contentSize: NSSize = .zero
    var flown: Set<String> = []
    private var emojiByMedia: [String: ChatCustomActionChip] = [:]
    private var size: NSSize = .zero
    private var transition: ContainedViewLayoutTransition = .immediate
    private var last: Value = .null

    init?(context: any AccountContextProtocol, vertical: Bool = false) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let document = Self.planDocument else { return nil }
        self.context = context
        self.vertical = vertical
        planner = LoomRuntime(document: document, environment: Language(), libraries: .standard, trust: .app)
        weak var owner: ChatActionChipsLoom?
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.actionchips", bundle: .module), environment: environment, frame: .zero, state: [:], layers: { element in
            guard let owner, let chip = owner.emojiByMedia[element.style.image], let id = chip.iconFileId else { return nil }
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: owner.context.account, inlinePacksContext: owner.context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: id, file: nil, emoji: chip.icon), size: NSMakeSize(owner.emojiSize, owner.emojiSize)), respectsLiteMode: false)
        }), screen.canAttach else { return nil }
        self.screen = screen
        screen.role = "actionchips"
        owner = self
        screen.onEvent = { [weak self] name, args in
            guard let self, let id = args.last?.asString, let chip = chips.first(where: { $0.id == id }), let anchor = region(for: id) else { return }
            if name == "partTap" {
                if let launch, allowsFlight(id: id), let source = snapshot(id: id) {
                    launch(source)
                    flown.insert(id)
                    push()
                }
                chip.tap(anchor)
            } else if name == "partMenu" {
                let items = chip.menu(anchor)
                guard !items.isEmpty, let event = self.screen.menuEvent ?? Platform.current.input.currentEvent else { return }
                LoomMenuHost.present(items, event: event, for: anchor.view)
            }
        }
    }

    static func popup(chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> PlatformWindow {
        let inset: CGFloat = 8
        let strip = ChatActionChipsLoom(context: context, vertical: true)
        strip?.update(chips, animated: false)
        let size = strip?.contentSize ?? .zero
        let popup = popupPanel(NSRect(x: 0, y: 0, width: size.width + inset * 2, height: size.height + inset * 2), holding: strip)
        if let strip {
            strip.screen.updateStandaloneFrame(NSRect(origin: NSPoint(x: inset, y: inset), size: size))
            strip.updateLayout(size: size)
            popup.contentHost?.attachSlot(strip.screen.view, below: nil)
        }
        return popup
    }

    private var emojiSize: CGFloat {
        guard case let .record(metrics)? = planner.value(of: "metrics") else { return 16 }
        return CGFloat(metrics["emoji"]?.asDouble ?? 16)
    }

    var isShown: Bool {
        screen.isAttached
    }

    func show(in inputView: ChatInputView, animated: Bool) {
        screen.attach(to: inputView.document, role: "actionchips", animated: animated)
    }

    func remove(animated: Bool) {
        screen.detach(fade: animated ? Self.fadeDuration : 0)
    }

    func update(_ chips: [ChatCustomActionChip], animated: Bool) {
        self.chips = chips
        let ids = Set(chips.map(\.id))
        flown = flown.intersection(ids)
        let facts: [Value] = chips.map { chip in
            let style: String
            switch chip.style {
            case .pinned: style = "pinned"
            case .suggested: style = "suggested"
            case .add: style = "add"
            }
            return .record(["id": .string(chip.id), "running": .bool(chip.isRunning),
                            "title": .string(chip.title), "icon": .string(chip.icon), "style": .string(style),
                            "media": .string(chip.iconFileId.map { String($0) } ?? "")])
        }
        guard planner.handle("plan", [.list(facts), .bool(vertical)]),
              case let .record(plan)? = planner.value(of: "output"), let rows = plan["rows"]?.asList, rows.count == chips.count,
              let width = plan["width"]?.asDouble, let height = plan["height"]?.asDouble else { return }
        records = rows.compactMap { if case let .record(record) = $0 { return record }; return nil }
        var emojiByMedia: [String: ChatCustomActionChip] = [:]
        for (chip, record) in zip(chips, records) {
            if let media = record["emoji"]?.asString, !media.isEmpty { emojiByMedia[media] = chip }
        }
        self.emojiByMedia = emojiByMedia
        contentSize = NSMakeSize(width, height)
        transition = animated ? Self.transition(plan["motion"]) : .immediate
        push()
    }

    private static func transition(_ motion: Value?) -> ContainedViewLayoutTransition {
        guard case let .record(motion)? = motion, let duration = motion["duration"]?.asFiniteDouble, duration > 0 else { return .immediate }
        return .animated(duration: duration, curve: motion["curve"]?.asString == "spring" ? .spring : .easeOut)
    }

    func updateLayout(size: NSSize) {
        self.size = size
        push()
    }

    func glassSlots() -> [(id: String, frame: NSRect, radius: CGFloat, tint: PlatformColor?)] {
        records.compactMap { chip in
            guard let id = chip["id"]?.asString, let x = chip["x"]?.asDouble, let y = chip["y"]?.asDouble,
                  let w = chip["w"]?.asDouble, let h = chip["h"]?.asDouble else { return nil }
            return ("glass.chip.\(id)", NSMakeRect(x, y, w, h), h / 2, nil)
        }
    }

    func push() {
        let rows: [Value] = records.map { record in
            var record = record
            record["flown"] = .bool(record["id"]?.asString.map(flown.contains) == true)
            return .record(record)
        }
        let value: Value = .record(LoomRecord([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "vertical": .bool(vertical),
            "m": ChatInputButtonsLoomMotion.value(transition),
            "glass": .bool(!groupedGlass),
            "tint": .null,
            "chips": .list(rows),
        ]))
        guard value != last else { return }
        last = value
        Platform.current.compositor.batch(animated: transition.isAnimated) { _ = screen.handle("update", [value]) }
        transition = .immediate
    }

    func region(for id: String) -> InteractionContentAnchor.Region? {
        guard let presenter = screen.presenter, let element = presenter.view.element(id: presenter.prefix + "chip.\(id)") else {
            return screen.partRegion
        }
        return InteractionContentAnchor.Region(view: presenter.view, rect: presenter.view.rect(of: element))
    }

    func allowsFlight(id: String) -> Bool {
        records.first { $0["id"]?.asString == id }?["flight"]?.isTruthy == true
    }

    func snapshot(id: String) -> ChatTextSendFlightSource? {
        guard let presenter = screen.presenter, presenter.view.window != nil,
              let (image, frame) = presenter.view.renderedImage(ofElement: presenter.prefix + "chip.\(id)", scale: presenter.view.window?.backingScaleFactor ?? 2) else { return nil }
        let rect = presenter.view.convert(frame, to: nil)
        let chip = records.first { $0["id"]?.asString == id }
        let textX = frame.minX + (chip?["tx"]?.asDouble ?? 0)
        let textBottom = frame.minY + (chip?["baseline"]?.asDouble ?? frame.height)
        let baseline = presenter.view.convert(NSMakePoint(textX, textBottom), to: nil)
        return ChatTextSendFlightSource(contents: image, fieldRect: rect, textRect: rect, baseline: baseline)
    }
}

extension ChatControllerView {
    func setActionChipsLoom(_ chips: [ChatCustomActionChip], context: any AccountContextProtocol) {
        let had = actionChipsLoom != nil
        if chips.isEmpty {
            if let current = actionChipsLoom {
                inputView.reserveActionChipsOverhang(duration: ChatActionChipsLoom.fadeDuration)
                current.remove(animated: true)
                actionChipsLoom = nil
            }
        } else {
            let current: ChatActionChipsLoom
            let isNew = actionChipsLoom == nil
            if let existing = actionChipsLoom {
                current = existing
            } else {
                guard let created = ChatActionChipsLoom(context: context) else { return }
                created.launch = { [weak self] source in
                    self?.launchChipFlight?(source)
                }
                inputView.actionChips = created
                actionChipsLoom = created
                current = created
            }
            if isNew {
                current.show(in: inputView, animated: true)
            }
            current.update(chips, animated: !isNew)
        }
        if had != (actionChipsLoom != nil) {
            inputChanged(height: inputView.height(for: frame.width), animated: true)
        }
    }
}
