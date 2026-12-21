import Cocoa
import LoomAppKit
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

private final class ChatActionChipsEmojiLayer: LoomHostedLayer {
    var layer: CALayer { sticker }
    var playsMedia: Bool { true }
    private let sticker: InlineStickerItemLayer

    init(context: any AccountContextProtocol, fileId: Int64, emoji: String, size: CGFloat) {
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: emoji), size: NSMakeSize(size, size))
    }

    func hosted(in view: NSView?) { sticker.superview = view }
    func setPlayable(_ playable: Bool) { sticker.isPlayable = playable }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

private final class ChatActionChipsPopup: Window {
    var strip: ChatActionChipsLoom?
}

final class ChatActionChipsLoom: NSObject {
    private static let planDocument = try? LoomScreenSource.bundled(id: "chat.input.actionchips.plan", bundle: .module).bundledDocument()
    private static let metrics: LoomRecord = {
        guard case let .record(metrics)? = planDocument?.state.first(where: { $0.name == "metrics" })?.initial else { return LoomRecord() }
        return metrics
    }()
    static let height = CGFloat(metrics["height"]?.asDouble ?? 0)
    static let fadeDuration = metrics["fade"]?.asDouble ?? 0
    weak var layout: ChatScreenLoomLayout?
    var overhang: CGFloat = 0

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
    private var fadesIn = false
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
            return ChatActionChipsEmojiLayer(context: owner.context, fileId: id, emoji: chip.icon, size: owner.emojiSize)
        }), screen.canAttach else { return nil }
        self.screen = screen
        super.init()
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
                guard !items.isEmpty, let event = self.screen.menuEvent ?? Platform.current.input.nativeEvent else { return }
                LoomMenuHost.present(items, event: event, for: anchor.view)
            }
        }
    }

    static func popup(chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> Window {
        let inset: CGFloat = 8
        let strip = ChatActionChipsLoom(context: context, vertical: true)
        strip?.update(chips, animated: false)
        let size = strip?.contentSize ?? .zero
        let rect = NSRect(x: 0, y: 0, width: size.width + inset * 2, height: size.height + inset * 2)
        let popup = ChatActionChipsPopup(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        popup.strip = strip
        if let strip {
            strip.screen.updateStandaloneFrame(NSRect(origin: NSPoint(x: inset, y: inset), size: size))
            strip.updateLayout(size: size, transition: .immediate)
            popup.contentView?.addSubview(strip.screen.view)
        }
        return popup
    }

    private var emojiSize: CGFloat {
        guard case let .record(metrics)? = planner.value(of: "metrics") else { return 16 }
        return CGFloat(metrics["emoji"]?.asDouble ?? 16)
    }

    func frame(field: NSRect) -> NSRect {
        layout?.accessory(field: field, height: Self.height, chips: true) ?? .zero
    }

    var fitsWithoutScrolling: Bool {
        contentSize.width <= size.width
    }

    func top(in view: NSView) -> CGFloat? {
        let rect: NSRect
        if let standalone = screen.standaloneView, let superview = standalone.superview, standalone.frame.size != .zero {
            rect = view.convert(standalone.frame, from: superview)
        } else if let presenter = screen.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + "chips.root") {
            rect = view.convert(presenter.view.rect(of: element), from: presenter.view)
        } else {
            return nil
        }
        return view.isFlipped ? rect.minY : rect.maxY
    }

    var isShown: Bool {
        screen.isAttached || screen.standaloneView?.superview != nil
    }

    func show(in inputView: ChatInputView, animated: Bool) {
        if let document = inputView.document {
            screen.attach(to: document, role: "actionchips", animated: animated)
        } else {
            fadesIn = animated
            push()
            inputView.view.addSubview(screen.view)
        }
    }

    func remove(animated: Bool) {
        if screen.isAttached {
            screen.detach(fade: animated ? Self.fadeDuration : 0)
        } else if let view = screen.standaloneView {
            performSubviewRemoval(view, animated: animated)
        }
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

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        self.transition = transition
        push()
    }

    func updateLayout(field: NSRect, transition: ContainedViewLayoutTransition) {
        let frame = self.frame(field: field)
        screen.updateStandaloneFrame(frame, transition: transition)
        updateLayout(size: frame.size, transition: transition)
    }

    func glassSlots() -> [(id: String, frame: NSRect, radius: CGFloat, tint: NSColor?)] {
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
            "h": .double(Double(vertical ? size.height : Self.height)),
            "vertical": .bool(vertical),
            "m": ChatInputButtonsLoomMotion.value(transition),
            "glass": .bool(!groupedGlass),
            "fade": .bool(fadesIn),
            "tint": .null,
            "chips": .list(rows),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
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
                if current.screen.isAttached {
                    inputView.reserveActionChipsOverhang(duration: ChatActionChipsLoom.fadeDuration)
                }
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
                created.layout = screenLayout
                created.overhang = chipsOverhang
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
            layoutActionChipsLoom(transition: .immediate)
        }
        if had != (actionChipsLoom != nil) {
            inputChanged(height: inputView.height(for: frame.width), animated: true)
        }
    }

    func layoutActionChipsLoom(transition: ContainedViewLayoutTransition) {
        guard let chips = actionChipsLoom else { return }
        chips.updateLayout(field: inputView.transcriptionFrame(in: chips.screen.standaloneView?.superview ?? inputView.view), transition: transition)
    }
}
