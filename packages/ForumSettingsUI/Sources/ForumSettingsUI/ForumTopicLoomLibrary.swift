import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import LottiePlayer
import TelegramMediaResources
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import FeatureNavigation
import InputDataUI
import BasicAlerts
import InlineStickers
import InlineStickerLayer
import LoomCore
import LoomUI
import LoomTelegram

public struct ForumTopicEmojiPicker {
    public let controller: ViewController
    public let selectLetter: (String, Int32) -> Void
    public let selectEmoji: (Int64) -> Void

    public init(controller: ViewController, selectLetter: @escaping (String, Int32) -> Void, selectEmoji: @escaping (Int64) -> Void) {
        self.controller = controller
        self.selectLetter = selectLetter
        self.selectEmoji = selectEmoji
    }
}

public extension AppAction where Input == Void, Output == Int32 {
    static var forumRandomTopicColor: Self { .init("forum.randomTopicColor") }
}

public extension AppAction where Input == (String, Int32, Bool), Output == TelegramMediaFile {
    static var forumMakeIconFile: Self { .init("forum.makeIconFile") }
}

public extension AppAction where Input == (Int64, PeerId), Output == Signal<Bool, NoError> {
    static var forumOpenTopic: Self { .init("forum.openTopic") }
}

public extension AppAction where Input == (PeerId, (StickerPackItem, NSRect?) -> Void), Output == ForumTopicEmojiPicker? {
    static var forumMakeTopicEmojiPicker: Self { .init("forum.makeTopicEmojiPicker") }
}

public extension AppAction where Input == (Int64, () -> Void), Output == NSView? {
    static var forumMakeTopicEffectView: Self { .init("forum.makeTopicEffectView") }
}

public struct ForumTopicLoomEditor {
    public let titleKey: String
    public let doneKey: String
    public let state: [String: Value]
    public let libraries: LoomLibraries
    public let media: LoomNativeControlFactory

    public init<Context: AccountContextProtocol>(context: Context, purpose: ForumTopicInfoPurpose, peerId: PeerId) {
        let peer = Value.string(String(peerId.toInt64()))
        switch purpose {
        case .create:
            titleKey = "ForumTopic.Title.Create"
            doneKey = "ForumTopic.Done.New"
            state = ["purpose": .string("create"), "peer": peer, "icon": ForumTopicLoomEditor.letter(0, "A")]
        case let .edit(data, threadId):
            titleKey = "ForumTopic.Title.Edit"
            doneKey = "ForumTopic.Done.Edit"
            let general = threadId == 1
            let icon: Value
            if general {
                icon = .record(["kind": .string("general"), "fileId": .string(""), "color": .int(0), "title": .string("")])
            } else if let fileId = data.info.icon {
                icon = .record(["kind": .string("emoji"), "fileId": .string(String(fileId)), "color": .int(0), "title": .string("")])
            } else {
                icon = ForumTopicLoomEditor.letter(data.info.iconColor, data.info.title)
            }
            state = [
                "purpose": .string("edit"), "peer": peer, "threadId": .string(String(threadId)), "general": .bool(general),
                "name": .string(data.info.title), "originalName": .string(data.info.title),
                "originalIcon": .string(data.info.icon.map { String($0) } ?? ""),
                "hidden": .bool(data.isHidden), "originalHidden": .bool(data.isHidden), "icon": icon,
            ]
        }
        let store = ForumTopicLoomStore(context: context, makePicker: { peerId, onPick in
            return AppActions.perform(.forumMakeTopicEmojiPicker, context, (peerId, onPick)) ?? nil
        })
        libraries = ForumTopicLoomEditor.libraries(store)
        media = { element, changed in
            let source = element.style.image
            if source.hasPrefix(ForumTopicIconControl.prefix) {
                return ForumTopicIconControl(store: store)
            }
            if source.hasPrefix(ForumTopicPickerControl.prefix), let picker = store.picker {
                store.onPick = changed
                return ForumTopicPickerControl(picker.controller.view, store: store)
            }
            return nil
        }
    }

    private static func letter(_ color: Int32, _ title: String) -> Value {
        .record(["kind": .string("letter"), "fileId": .string(""), "color": .int(Int(color)), "title": .string(title)])
    }

    private static func peerId(_ value: Value) -> PeerId? {
        Int64(value.text).map { PeerId($0) }
    }

    private static func libraries(_ store: ForumTopicLoomStore) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let context = store.context
        libraries.implementSource("forum.editor") { args, _, update in
            guard args.count == 2, let peerId = peerId(args[0]) else { return {} }
            return store.editor(peerId: peerId, general: args[1].isTruthy, update: update)
        }
        libraries.implementAction("forum.create") { args, call in
            guard args.count == 4, let peerId = peerId(args[1]) else { return }
            let fileId = Int64(args[3].text)
            let iconColor = AppActions.perform(.forumRandomTopicColor, context) ?? 0
            let signal = context.engine.peers.createForumChannelTopic(id: peerId, title: args[2].text, iconColor: iconColor, iconFileId: fileId)
            _ = showModalProgress(signal: signal, for: context.window).start(next: { threadId in
                call.send(args[0].text, [.string(String(threadId)), .string("")])
            }, error: { error in
                call.send(args[0].text, [.string(""), .string("\(error)")])
            })
        }
        libraries.implementAction("forum.save") { args, call in
            guard args.count == 6, let peerId = peerId(args[1]), let threadId = Int64(args[2].text) else { return }
            let iconFileId = Int64(args[4].text)
            let edit: Signal<Never, EditForumChannelTopicError> = args[3] == .null ? .complete() : context.engine.peers.editForumChannelTopic(id: peerId, threadId: threadId, title: args[3].text, iconFileId: iconFileId)
            let hide: Signal<Never, EditForumChannelTopicError> = args[5] == .null ? .complete() : context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: args[5].isTruthy)
            _ = showModalProgress(signal: edit |> then(hide), for: context.window).start(error: { error in
                call.send(args[0].text, [.string("\(error)")])
            }, completed: {
                call.send(args[0].text, [.string("")])
            })
        }
        libraries.implementAction("forum.open") { args, _ in
            guard args.count == 2, let peerId = peerId(args[0]), let threadId = Int64(args[1].text) else { return }
            if let openSignal = AppActions.perform(.forumOpenTopic, context, (threadId, peerId)) {
                _ = (openSignal |> take(1)).start()
            }
        }
        libraries.implementAction("forum.premiumAlert") { _, _ in
            showModalText(for: context.window, text: L.customEmoji.premiumAlert, callback: { _ in
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumEmoji, false, nil, nil))
            })
        }
        return libraries
    }
}

final class ForumTopicLoomStore {
    let context: any AccountContextProtocol
    private let makePicker: (PeerId, @escaping (StickerPackItem, NSRect?) -> Void) -> ForumTopicEmojiPicker?
    private(set) var picker: ForumTopicEmojiPicker?
    private let pickDisposable = MetaDisposable()
    var onPick: ((Value) -> Void)?
    private var pending: (fileId: Int64, file: TelegramMediaFile, from: NSRect?)?

    init(context: any AccountContextProtocol, makePicker: @escaping (PeerId, @escaping (StickerPackItem, NSRect?) -> Void) -> ForumTopicEmojiPicker?) {
        self.context = context
        self.makePicker = makePicker
    }

    deinit {
        pickDisposable.dispose()
    }

    func editor(peerId: PeerId, general: Bool, update: @escaping (Value) -> Void) -> () -> Void {
        let ready: Signal<Bool, NoError>
        if general {
            ready = .single(true)
        } else {
            if let picker = loadPicker(peerId) {
                ready = picker.controller.ready.get() |> filter { $0 }
            } else {
                ready = .single(true)
            }
        }
        let canManage: Signal<Bool, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { peer in
            if case let .channel(channel) = peer {
                return channel.hasPermission(.manageTopics)
            } else {
                return false
            }
        }
        let disposable = (combineLatest(ready, canManage) |> deliverOnMainQueue).start(next: { _, canManage in
            update(.record(["ready": .bool(true), "canManage": .bool(canManage)]))
        })
        return { disposable.dispose() }
    }

    private func loadPicker(_ peerId: PeerId) -> ForumTopicEmojiPicker? {
        if let picker = picker { return picker }
        let context = self.context
        let picker = makePicker(peerId) { [weak self] sticker, fromRect in
            let freeItems: Signal<[StickerPackItem], NoError> = context.engine.stickers.loadedStickerPack(reference: .iconTopicEmoji, forceActualized: false) |> map { result in
                switch result {
                case let .result(_, items, _):
                    return items
                default:
                    return []
                }
            } |> take(1) |> deliverOnMainQueue
            self?.pickDisposable.set(freeItems.start(next: { [weak self] freeItems in
                guard let self = self else { return }
                let accept = freeItems.contains(where: { $0.file.fileId == sticker.file.fileId })
                let premium = !context.isPremium && sticker.file.isPremiumEmoji && !accept
                let file = sticker.file._parse()
                if let resource = file.resource as? ForumTopicIconResource {
                    self.pending = (file.fileId.id, file, fromRect)
                    self.onPick?(.record(["kind": .string("letter"), "fileId": .string(""), "color": .int(Int(resource.iconColor)), "title": .string(resource.title), "premium": .bool(false)]))
                } else {
                    if !premium { self.pending = (file.fileId.id, file, fromRect) }
                    self.onPick?(.record(["kind": .string("emoji"), "fileId": .string(String(file.fileId.id)), "color": .int(0), "title": .string(""), "premium": .bool(premium)]))
                }
            }))
        }
        self.picker = picker
        return picker
    }

    func takePending(_ fileId: Int64) -> (file: TelegramMediaFile, from: NSRect?)? {
        guard let pending = pending, pending.fileId == fileId else { return nil }
        self.pending = nil
        return (pending.file, pending.from)
    }

    func select(_ spec: ForumTopicIconSpec) {
        switch spec {
        case let .letter(color, title):
            picker?.selectLetter(title, color)
        case let .emoji(fileId):
            picker?.selectEmoji(fileId)
        case .general:
            break
        }
    }
}

enum ForumTopicIconSpec: Equatable {
    case emoji(Int64)
    case letter(Int32, String)
    case general

    init?(_ text: Substring) {
        if text == "general" {
            self = .general
        } else if text.hasPrefix("emoji:"), let fileId = Int64(text.dropFirst("emoji:".count)) {
            self = .emoji(fileId)
        } else if text.hasPrefix("letter:") {
            let parts = text.dropFirst("letter:".count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let color = parts.first.flatMap({ Int32($0) }) else { return nil }
            self = .letter(color, parts.count > 1 ? String(parts[1]) : "")
        } else {
            return nil
        }
    }

    func file(context: any AccountContextProtocol) -> TelegramMediaFile? {
        switch self {
        case let .letter(color, title):
            return AppActions.perform(.forumMakeIconFile, context, (title, color, false))
        case .general:
            return AppActions.perform(.forumMakeIconFile, context, ("", 0, true))
        case .emoji:
            return nil
        }
    }
}

final class ForumTopicIconControl: LoomNativeControl {
    static let prefix = "forumTopic:icon:"

    private let icon: ForumTopicIconView

    var view: NSView { icon }

    init(store: ForumTopicLoomStore) {
        icon = ForumTopicIconView(store: store)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let spec = ForumTopicIconSpec(element.style.image.dropFirst(ForumTopicIconControl.prefix.count)) else { return }
        icon.update(spec, animated: animated)
    }
}

private final class ForumTopicIconView: View {
    private weak var store: ForumTopicLoomStore?
    private var inlineLayer: InlineStickerItemLayer?
    private var fileId: Int64?
    private var spec: ForumTopicIconSpec?
    private var tint: NSColor?

    init(store: ForumTopicLoomStore) {
        self.store = store
        super.init(frame: NSMakeRect(0, 0, 30, 30))
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ spec: ForumTopicIconSpec, animated: Bool) {
        guard let context = store?.context else { return }
        let tint = spec == .general ? theme.chatList.badgeMutedBackgroundColor : nil
        if spec == self.spec, tint == self.tint, inlineLayer != nil {
            return
        }
        let retint = spec == self.spec && tint != self.tint
        self.spec = spec
        self.tint = tint
        let file = spec.file(context: context)
        let fileId: Int64
        if case let .emoji(id) = spec {
            fileId = id
        } else if let file = file {
            fileId = file.fileId.id
        } else {
            return
        }
        if let layer = inlineLayer, self.fileId == fileId, !retint {
            layer.isPlayable = true
            return
        }
        let animated = animated && !retint
        let pending = store?.takePending(fileId)
        if let layer = inlineLayer {
            performSublayerRemoval(layer, animated: animated)
            inlineLayer = nil
        }
        self.fileId = fileId
        let getColors: (TelegramMediaFile) -> [LottieColor] = { file in
            var colors: [LottieColor] = []
            if isDefaultStatusesPackId(file.emojiReference) || file.isCustomTemplateEmoji {
                colors.append(.init(keyPath: "", color: theme.colors.accent))
            }
            return colors
        }
        let current = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file ?? pending?.file, emoji: ""), size: NSMakeSize(30, 30), getColors: getColors)
        inlineLayer = current
        layer?.addSublayer(current)
        if animated {
            current.animateAlpha(from: 0, to: 1, duration: 0.2)
            current.animateScaleSpring(from: 0.1, to: 1, duration: 0.2, center: false)
        }
        if let pending = pending, let fromRect = pending.from, let window = window as? Window {
            current.isHidden = true
            let flying = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file ?? pending.file, emoji: ""), size: NSMakeSize(26, 26), getColors: getColors)
            let toRect = convert(bounds, to: nil)
            let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
            let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)
            parabollicReactionAnimation(flying, fromPoint: from, toPoint: to, window: window, completion: { [weak self, weak current] _ in
                current?.isHidden = false
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.play(fileId)
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                }
            })
        }
        current.isPlayable = true
    }

    private func play(_ fileId: Int64) {
        guard let context = store?.context, let superview = superview, let window = superview.window else { return }
        let panel = Window(contentRect: NSMakeRect(0, 0, 160, 120), styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        guard let player = AppActions.perform(.forumMakeTopicEffectView, context, (fileId, { [weak panel] in
            if let panel = panel {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        })) ?? nil else { return }
        let controlRect = superview.convert(frame, to: nil)
        var rect = CGRect(origin: CGPoint(x: controlRect.midX - player.frame.width / 2, y: controlRect.midY - player.frame.height / 2), size: player.frame.size)
        rect = window.convertToScreen(rect)
        panel.setFrame(rect, display: true)
        panel.contentView?.addSubview(player)
        window.addChildWindow(panel, ordered: .above)
    }
}

public final class ForumTopicPickerControl: LoomNativeControl {
    static let prefix = "forumTopic:picker:"

    private let container: ForumTopicPickerContainer
    private weak var store: ForumTopicLoomStore?
    private var spec: ForumTopicIconSpec?

    public var view: NSView { container }

    public convenience init(_ content: NSView) {
        self.init(content, store: nil)
    }

    init(_ content: NSView, store: ForumTopicLoomStore?) {
        container = ForumTopicPickerContainer(content)
        self.store = store
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.radius = element.parent?.style.cornerRadius ?? 0
        container.backgroundColor = NSColor(cgColor: theme.color(nil, default: "card")) ?? .clear
        guard let spec = ForumTopicIconSpec(element.style.image.dropFirst(ForumTopicPickerControl.prefix.count)), spec != self.spec else { return }
        self.spec = spec
        store?.select(spec)
    }
}

final class ForumTopicPickerContainer: View {
    let content: NSView
    private let shape = CAShapeLayer()
    var radius: CGFloat = 0 {
        didSet { if radius != oldValue { needsLayout = true } }
    }

    init(_ content: NSView) {
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
        shape.disableActions()
        layer?.mask = shape
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        shape.frame = bounds
        shape.path = CGPath(roundedRect: bounds, cornerWidth: min(radius, bounds.width / 2, bounds.height / 2), cornerHeight: min(radius, bounds.width / 2, bounds.height / 2), transform: nil)
    }
}
