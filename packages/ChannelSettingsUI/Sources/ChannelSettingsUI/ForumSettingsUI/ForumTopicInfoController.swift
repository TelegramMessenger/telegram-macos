import Foundation
import LoomGeometry
import FeatureNavigation
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomAppKit; import ColorEquality; import FoundationUtils
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramUtils

public enum ForumTopicInfoPurpose: Equatable {
    case create
    case edit(MessageHistoryThreadData, Int64)
}

public struct ForumTopicEmojiPicker {
    public let controller: LoomScreenHost
    public let selectLetter: (String, Int32) -> Void
    public let selectEmoji: (Int64) -> Void

    public init(controller: LoomScreenHost, selectLetter: @escaping (String, Int32) -> Void, selectEmoji: @escaping (Int64) -> Void) {
        self.controller = controller
        self.selectLetter = selectLetter
        self.selectEmoji = selectEmoji
    }
}

public extension AppAction where Input == CGColor, Output == TelegramMediaFile {
    static var forumMakeGeneralIconFile: Self { .init("forum.makeGeneralIconFile") }
}

public extension AppAction where Input == (PeerId, (StickerPackItem, CGRect?) -> Void), Output == ForumTopicEmojiPicker? {
    static var forumMakeTopicEmojiPicker: Self { .init("forum.makeTopicEmojiPicker") }
}

public func ForumTopicInfoController<Context: AccountContextProtocol>(context: Context, purpose: ForumTopicInfoPurpose, peerId: PeerId) -> LoomScreenHost {
    let peer = Value.string(String(peerId.toInt64()))
    let isGeneral: Bool
    let state: [String: Value]
    switch purpose {
    case .create:
        isGeneral = false
        state = ["purpose": .string("create"), "peer": peer, "pickerReady": .bool(false)]
    case let .edit(data, threadId):
        isGeneral = threadId == 1
        state = [
            "purpose": .string("edit"), "peer": peer, "threadId": .string(String(threadId)), "general": .bool(isGeneral),
            "pickerReady": .bool(isGeneral), "name": .string(data.info.title), "originalName": .string(data.info.title),
            "originalIcon": .string(data.info.icon.map(String.init) ?? ""), "originalColor": .int(Int(data.info.iconColor)),
            "hidden": .bool(data.isHidden), "originalHidden": .bool(data.isHidden),
        ]
    }
    let session = ForumTopicSession(context: context, peerId: peerId, general: isGeneral)
    let libraries = LoomTelegramLibraries.requests { command, args, call in
        if command == "landed", args.count == 3, let fileId = Int64(args[0].text),
           let width = args[1].asDouble, let height = args[2].asDouble {
            session.play(fileId, size: CGSize(width: width, height: height))
        } else if command == "syncPicker", let spec = args.first?.asString {
            session.syncPicker(spec)
        }
        call.reply(.null)
    }
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomScreens.make(.bundled(id: "forum.topic", bundle: .module), environment: environment, account: context,
                                        state: state, libraries: libraries) as? LoomScreenController else {
        return LoomScreenHost()
    }
    session.attach(to: screen)
    return screen
}

private final class ForumTopicSession {
    let context: any AccountContextProtocol
    private var picker: ForumTopicEmojiPicker?
    private let readyDisposable = MetaDisposable()
    private var lastSpec: ForumTopicIconSpec?
    var onPick: ((Value) -> Void)?
    weak var screen: LoomScreenController?
    private(set) var pickedFile: TelegramMediaFile?

    private struct Pick: LoomEncodableRecord {
        let kind, fileId, effectId, title: String
        let color: Int32
        let isPremiumEmoji: Bool
        let from: [CGFloat]?
    }

    init(context: any AccountContextProtocol, peerId: PeerId, general: Bool) {
        self.context = context
        if !general {
            picker = AppActions.perform(.forumMakeTopicEmojiPicker, context, (peerId, { [weak self] sticker, fromRect in
                guard let self else { return }
                let file = sticker.file._parse()
                let resource = file.resource as? ForumTopicIconResource
                let fileId = String(file.fileId.id)
                let origin = fromRect.flatMap { self.screen?.loomView?.convert($0, from: nil) }
                self.pickedFile = file
                self.onPick?(Pick(kind: resource == nil ? "emoji" : "letter", fileId: resource == nil ? fileId : "", effectId: fileId,
                                  title: resource?.title ?? "", color: resource?.iconColor ?? 0, isPremiumEmoji: resource == nil && sticker.file.isPremiumEmoji,
                                  from: origin.map { [$0.midX, $0.midY] }).loomValue)
            })) ?? nil
        }
    }

    deinit {
        readyDisposable.dispose()
    }

    func attach(to screen: LoomScreenController) {
        self.screen = screen
        if let picker {
            readyDisposable.set((picker.controller.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] _ in
                screen?.set("pickerReady", .bool(true))
            }))
        } else {
            screen.set("pickerReady", .bool(true))
        }
        screen.media = { [weak self] element, changed in
            guard element.style.image == "forumTopic:picker", let self, let picker = self.picker else { return nil }
            self.onPick = changed
            return LoomViewSlot(picker.controller.view, owner: picker.controller)
        }
        screen.layers = { [self] in ForumTopicSticker(source: $0.style.image, session: self) }
    }

    func syncPicker(_ raw: String) {
        guard let picker, let spec = ForumTopicIconSpec(Substring(raw)), spec != lastSpec else { return }
        lastSpec = spec
        switch spec {
        case let .letter(color, title): picker.selectLetter(title, color)
        case let .emoji(fileId): picker.selectEmoji(fileId)
        case .general: break
        }
    }

    func play(_ fileId: Int64, size: CGSize) {
        guard let view = screen?.loomView, let icon = view.element(id: "topicIcon"), let window = view.window,
              size.width > 0, size.height > 0, size.width <= window.frame.width, size.height <= window.frame.height else { return }
        Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        let target = view.convert(view.rect(of: icon), to: nil)
        let frame = CGRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        let panel = Window(contentRect: window.convertToScreen(frame), styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        guard let player = FeatureSceneEffectsHooks.makeCustomReactionEffectView(frame: size.bounds, context: context, fileId: fileId, onFinish: { [weak panel] in
            if let panel {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        }) else { return }
        panel.contentView?.addSubview(player)
        window.addChildWindow(panel, ordered: .above)
    }
}

private enum ForumTopicIconSpec: Equatable {
    case emoji(Int64)
    case letter(Int32, String)
    case general

    init?(_ text: Substring) {
        if text == "general" {
            self = .general
        } else if text.hasPrefix("emoji:"), let fileId = Int64(text.dropFirst(6)) {
            self = .emoji(fileId)
        } else if text.hasPrefix("letter:") {
            let parts = text.dropFirst(7).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let color = parts.first.flatMap({ Int32($0) }) else { return nil }
            self = .letter(color, parts.count > 1 ? String(parts[1]) : "")
        } else {
            return nil
        }
    }

    func file(context: any AccountContextProtocol, tint: CGColor?) -> TelegramMediaFile? {
        switch self {
        case let .letter(color, title): return TelegramUtilsHooks.shared.topicFile?(title, color, false)
        case .general: return tint.flatMap { AppActions.perform(.forumMakeGeneralIconFile, context, $0) }
        case .emoji: return nil
        }
    }
}

private final class ForumTopicSticker: LoomHostedLayer {
    let layer = LoomLayerHostSlot(plane: .content, name: "forumTopic").layer
    private let session: ForumTopicSession
    private let spec: ForumTopicIconSpec
    private var sticker: InlineStickerItemLayer?
    private var tint: CGColor?
    private var playable = false
    var playsMedia: Bool { true }

    init?(source: String, session: ForumTopicSession) {
        let parts = source.split(separator: ":", maxSplits: 2)
        guard parts.count == 3, parts[0] == "forumTopic", parts[1] != "picker", let spec = ForumTopicIconSpec(parts[2]) else { return nil }
        self.spec = spec
        self.session = session
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let tint = element.style.foreground.flatMap { theme.colorOrNil($0) }
        guard size.width > 0, size.height > 0, tint != self.tint || sticker?.frame.size != size else { return }
        let context = session.context
        let emoji: (id: Int64, file: TelegramMediaFile?)
        if case let .emoji(id) = spec {
            emoji = (id, session.pickedFile.flatMap { $0.fileId.id == id ? $0 : nil })
        } else {
            guard let icon = spec.file(context: context, tint: tint) else { return }
            emoji = (icon.fileId.id, icon)
        }
        let current = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             emoji: .init(fileId: emoji.id, file: emoji.file, emoji: ""), size: size, getColors: { file in
            guard let tint, isDefaultStatusesPackId(file.emojiReference) || file.isCustomTemplateEmoji else { return [] }
            return [.init(keyPath: "", cgColor: tint)]
        })
        self.tint = tint
        sticker?.removeFromSuperlayer()
        sticker = current
        layer.addSublayer(current)
        current.isPlayable = playable
    }
}
