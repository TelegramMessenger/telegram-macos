import Foundation
import LoomGeometry
import FeatureNavigation
import InlineStickerLayer
import InputDataUI
import LoomCore
import PlatformServices; import FoundationUtils
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaResources
import TelegramUtils

final class ForumTopicSession: LoomBoundLibrary, LoomPageBackend {
    let context: any AccountContextProtocol
    private var picker: (any EmojiPicker)?
    private let readyDisposable = MetaDisposable()
    private var lastSpec: ForumTopicIconSpec?
    private var onPick: ((Value) -> Void)?
    private weak var screen: LoomScreenController?
    private(set) var pickedFile: TelegramMediaFile?

    private struct Pick: LoomEncodableRecord {
        let kind, fileId, effectId, title: String
        let color: Int32
        let isPremiumEmoji: Bool
        let from: [CGFloat]?
    }

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer("peer") else { return nil }
        self.context = context
        if arguments.state["threadId"] != "1" {
            picker = AppActions.perform(.featureEmojiPicker, context, ("forumTopic", peerId, [], { [weak self] sticker, fromRect in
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
            picker?.controller._frameRect = CGRect(x: 0, y: 0, width: context.bindings.rootNavigation().frame.width - 40, height: 250)
            picker?.controller.loadViewIfNeeded()
        }
    }

    deinit {
        readyDisposable.dispose()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            if command == "landed", args.count == 3, let fileId = Int64(args[0].text),
               let width = args[1].asDouble, let height = args[2].asDouble {
                self?.play(fileId, size: CGSize(width: width, height: height))
            } else if command == "syncPicker", let spec = args.first?.asString {
                self?.syncPicker(spec)
            }
            call.reply(.null)
        }
    }

    func attach(_ screen: LoomScreenController) {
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

    func observe(_: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { nil }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let peers = backend.engine.peers
        switch write.fields {
        case let .createForumTopic(key, title, icon, color):
            guard let id = backend.peerId(key) else { return false }
            let color = color.flatMap(Int32.init(exactly:)) ?? [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F].randomElement()!
            let create = peers.createForumChannelTopic(id: id, title: title, iconColor: color, iconFileId: icon.flatMap(Int64.init))
            backend.whenVisible(id, otherwise: { call.fail("hidden") }) { backend.complete(call, create, value: { .string(String($0)) }, error: { "\($0)" }) }
        case let .editForumTopic(key, thread, title, icon, hidden):
            guard let id = backend.peerId(key), let threadId = Int64(thread) else { return false }
            let now = title == nil && icon == nil ? .complete() : backend.engine.data.get(TelegramEngine.EngineData.Item.Peer.ThreadData(id: id, threadId: threadId)) |> castError(EditForumChannelTopicError.self)
            let edit = now |> mapToSignal { $0.map { peers.editForumChannelTopic(id: id, threadId: threadId, title: title ?? $0.info.title, iconFileId: icon.map { Int64($0) } ?? $0.info.icon) } ?? .fail(.generic) }
            let hide = hidden.map { peers.setForumChannelTopicHidden(id: id, threadId: threadId, isHidden: $0) } ?? .complete()
            backend.whenVisible(id, otherwise: { call.fail("hidden") }) { backend.complete(call, edit |> then(hide), error: { "\($0)" }) }
        default: return false
        }
        return true
    }

    private func syncPicker(_ raw: String) {
        guard let picker, let spec = ForumTopicIconSpec(Substring(raw)), spec != lastSpec else { return }
        lastSpec = spec
        switch spec {
        case let .letter(color, title): picker.showTopic(title, color: color)
        case let .emoji(fileId): picker.select([fileId])
        case .general: break
        }
    }

    private func play(_ fileId: Int64, size: CGSize) {
        guard let view = screen?.loomView, let icon = view.element(id: "topicIcon"), let window = view.window as? PlatformWindow,
              size.width > 0, size.height > 0, size.width <= window.frame.width, size.height <= window.frame.height else { return }
        Platform.current.haptics.perform(.levelChange, performanceTime: .default)
        FeatureSceneEffectsHooks.playReaction(fileId, size: size, over: view.convert(view.rect(of: icon), to: nil), in: window, context: context)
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

    func file(tint: LoomColor?) -> TelegramMediaFile? {
        switch self {
        case let .letter(color, title): return TopicIcon.file(title: title, iconColor: color)
        case .general: return tint.map { TopicIcon.generalFile(color: PlatformColor($0)) }
        case .emoji: return nil
        }
    }
}

private final class ForumTopicSticker: LoomLayerProvider {
    let nativeContent = LoomLayerHostSlot(plane: .content, name: "forumTopic").nativeContent
    private let session: ForumTopicSession
    private let spec: ForumTopicIconSpec
    private var sticker: InlineStickerItemLayer?
    private var tint: LoomColor?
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

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let tint = element.style.foreground.flatMap { theme.colorOrNil($0) }
        guard size.width > 0, size.height > 0, tint != self.tint || sticker?.frame.size != size else { return }
        let context = session.context
        let emoji: (id: Int64, file: TelegramMediaFile?)
        if case let .emoji(id) = spec {
            emoji = (id, session.pickedFile.flatMap { $0.fileId.id == id ? $0 : nil })
        } else {
            guard let icon = spec.file(tint: tint) else { return }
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
