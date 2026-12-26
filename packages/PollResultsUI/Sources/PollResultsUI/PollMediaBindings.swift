import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import InputView
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import Strings
import LoomCore
import LoomTelegramAPI
import LoomUI
import TelegramEngineBackend

public final class PollScreen: LoomBoundLibrary, LoomPageBackend {
    private let chatInteraction: any PollChatInteraction
    private let context: any AccountContextProtocol
    private let source: ChatPollSource
    private let images: LoomMediaImages
    private let isChannel: Bool

    private var mediaBySlot: [String: NewPollMedia] = [:]
    private var revisionBySlot: [String: Int] = [:]
    private var uploadingSlots: Set<String> = []
    private var uploadProgress: [String: Float] = [:]
    private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
    private let uploadDisposables = DisposableDict<String>()
    private var mapRequests: [String: LoomImageRequest] = [:]
    private let attachments = ValuePromise<Value>(.record([:]))
    private weak var screen: LoomScreenController?
    private var loomView: LoomView? { screen?.loomView }
    private var stickersController: LoomScreenHost?
    private var stickerCallback: ((TelegramMediaFile) -> Void)?
    private var agentPending: (token: Int, disposable: MetaDisposable, finish: (() -> Void)?)?
    private var agentToken = 0

    public init?(_ arguments: LoomScreenArguments) {
        guard let interaction: any PollChatInteraction = arguments.native("interaction"), let source: ChatPollSource = arguments.native("source") else { return nil }
        (chatInteraction, context, self.source, isChannel) = (interaction, interaction.interactionContext, source, arguments.native("isChannel") ?? false)
        images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    deinit { close() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        var isQuiz: Value = .null
        switch source {
        case .new: break
        case let .setup(quiz): isQuiz = quiz.map(Value.bool) ?? .null
        case let .addOption(_, existing): screen.state["existingOptions"] = .list(existing.map(Value.string))
        }
        screen.state["preset"] = ["isChannel": .bool(isChannel), "isQuiz": isQuiz]
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("page") { self }
        screen.onPublish = { [weak self] in self?.publish($0) }
    }

    public func close() {
        uploadDisposables.dispose()
        mapRequests.removeAll()
        cancelRewrite()
    }

    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .pollAttachments = read.fields else { return nil }
        return attachments.get().start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .rewritePoll(draft): rewrite(.record(draft)) { [weak screen] in _ = screen?.handle("rewriteFinished", [$0]) }
        case .cancelPollRewrite: cancelRewrite()
        case let .sendPoll(draft): send(.record(draft))
        case let .addPollOption(option): addOption(.record(option))
        case let .removePollMedia(slot): removeMedia(slot)
        case let .uploadPollMedia(slot): upload(slot)
        default: return false
        }
        return true
    }

    public func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

    private func publish(_ value: Value) {
        guard case let .record(fields) = value else { return }
        if let ids = fields["visible"]?.asList {
            screen?.handle("quizAnchor", [.string(visibleOption(ids.map(\.text)))])
        } else if let field = fields["emoji"]?.asString, let anchor = fields["anchor"]?.asString {
            pickEmoji(field: field, anchorId: anchor)
        } else if let slot = fields["slot"]?.asString, let kind = fields["kind"]?.asString {
            pickMedia(slot: slot, kind: kind, anchorId: fields["anchor"]?.asString ?? "")
        }
    }

    private func publishAttachments() {
        attachments.set(attachmentsValue())
    }

    private func attachmentsValue() -> Value {
        var fields: [String: Value] = [:]
        for (slot, pollMedia) in mediaBySlot {
            let rev = revisionBySlot[slot] ?? 0
            let key = "\(slot)_\(rev)"
            let media = pollMedia.media
            let file = media as? TelegramMediaFile
            let type: Value
            let image: String
            if let file, file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                type = .string("sticker")
                image = loomView.flatMap { LoomStickerFiles.owner(of: $0) }?.register(file) ?? ""
            } else {
                if let file {
                    type = file.isVideo ? .string("video") : .string("file")
                } else {
                    type = .string("other")
                }
                image = LoomMediaImages.name(key)
            }
            fields[slot] = .record([
                "type": type,
                "hasFilePreview": .bool(file.map { !$0.previewRepresentations.isEmpty || $0.immediateThumbnailData != nil } ?? false),
                "isLocation": .bool(media is TelegramMediaMap),
                "hasThumbnail": .bool(pollMedia.hasThumbnail),
                "image": .string(image),
                "uploading": .bool(uploadingSlots.contains(slot)),
                "progress": .double(Double(uploadProgress[slot] ?? 0)),
            ])
        }
        return .record(fields)
    }

    private func setSlotMedia(_ slot: String, _ pollMedia: NewPollMedia?, visual: LoomMediaImages.Item? = nil) {
        let rev = (revisionBySlot[slot] ?? 0) + 1
        revisionBySlot[slot] = rev
        let key = "\(slot)_\(rev)"
        if let pollMedia {
            mediaBySlot[slot] = pollMedia
            if let visual {
                images.update([key: visual])
            } else {
                registerVisual(key: key, pollMedia: pollMedia)
            }
        } else {
            mediaBySlot.removeValue(forKey: slot)
            uploadingSlots.remove(slot)
            uploadProgress.removeValue(forKey: slot)
        }
        publishAttachments()
    }

    private func registerVisual(key: String, pollMedia: NewPollMedia) {
        let thumbSize = CGSize(width: 24, height: 24)
        if let file = pollMedia.media as? TelegramMediaFile, file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            return
        }
        let account = context.account
        if let file = pollMedia.media as? TelegramMediaFile, !file.previewRepresentations.isEmpty || file.immediateThumbnailData != nil || file.isVideo {
            let reference = FileMediaReference.standalone(media: file)
            let dims = file.dimensions?.size ?? thumbSize
            let item = LoomMediaImages.Item(media: file, dimensions: dims, signal: { scale in
                file.isVideo
                    ? chatMessageVideo(account: account, fileReference: reference, scale: scale)
                    : chatMessageImageFile(account: account, fileReference: reference, scale: scale)
            })
            images.update([key: item])
        } else if let image = pollMedia.media as? TelegramMediaImage {
            let reference = ImageMediaReference.standalone(media: image)
            let dims = largestImageRepresentation(image.representations)?.dimensions.size ?? thumbSize
            let item = LoomMediaImages.Item(media: image, dimensions: dims, signal: { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false, autoFetchFullSize: true)
            })
            images.update([key: item])
        }
    }

    private func upload(_ slot: String) {
        guard case let .file(_, media) = mediaBySlot[slot] else { return setSlotMedia(slot, nil) }
        uploadingSlots.insert(slot)
        progress(slot, 0)
        guard let upload = context.engine.uploadPollMedia(media, peerId: chatInteraction.peerId) else { return uploaded(slot, nil) }
        uploadDisposables.set((upload |> deliverOnMainQueue).start(next: { [weak self] event in
            switch event {
            case let .progress(value): self?.progress(slot, value)
            case let .result(.media(reference)): self?.uploaded(slot, reference.media)
            }
        }, error: { [weak self] _ in self?.uploaded(slot, nil) }), forKey: slot)
    }

    private func progress(_ slot: String, _ value: Float) {
        uploadProgress[slot] = value
        publishAttachments()
    }

    private func uploaded(_ slot: String, _ media: Media?) {
        uploadingSlots.remove(slot)
        uploadProgress.removeValue(forKey: slot)
        setSlotMedia(slot, media.map { .cloud($0) })
    }

    private func generateAndUpload(path: String, isFile: Bool, slotKey: String) {
        let preparedPath: Signal<String, NoError>
        if !isFile, FeatureFilePanelsHooks.photoExts.contains(path.nsstring.pathExtension.lowercased()) {
            preparedPath = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { image -> Signal<String, NoError> in
                guard let image else { return .single(path) }
                return putToTemp(image: image, compress: true)
            }
        } else {
            preparedPath = .single(path)
        }
        let account = context.account
        let signal = preparedPath |> mapToSignal { path -> Signal<(Media, String), NoError> in
            let container = MediaSenderContainer(path: path, isFile: isFile)
            return Sender.generateMedia(for: container, account: account, isSecretRelated: false) |> map { media, _ in
                return (media, path)
            }
        } |> deliverOnMainQueue

        let preparation = MetaDisposable()
        uploadDisposables.set(nil, forKey: slotKey)
        uploadDisposables.set(preparation, forKey: slotKey + "_gen")
        preparation.set(signal.start(next: { [weak self] media, path in
            guard let self else { return }
            self.setSlotMedia(slotKey, .file(path: path, media: media))
            self.screen?.handle("prepared", [.string(slotKey)])
        }))
    }

    private func pickMedia(slot: String, kind: String, anchorId: String) {
        switch kind {
        case "photoVideo":
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.mediaExts, allowMultiple: false, for: context.window) { [weak self] paths in
                guard let path = paths?.first else { return }
                self?.generateAndUpload(path: path, isFile: false, slotKey: slot)
            }
        case "file":
            FeatureFilePanelsHooks.filePanel(with: nil, allowMultiple: false, for: context.window) { [weak self] paths in
                guard let path = paths?.first else { return }
                self?.generateAndUpload(path: path, isFile: true, slotKey: slot)
            }
        case "sticker":
            guard let view = loomView else { return }
            if stickersController == nil {
                let picker = LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro", "peerId": .int(Int(chatInteraction.peerId.toInt64()))], native: ["chatInteraction": chatInteraction]) as? LoomScreenController
                picker?.onResult = { [weak self, weak picker] result in
                    if case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") { self?.stickerCallback?(file) }
                }
                stickersController = picker
            }
            stickerCallback = { [weak self] file in
                self?.uploadDisposables.set(nil, forKey: slot)
                self?.uploadDisposables.set(nil, forKey: slot + "_gen")
                self?.uploadingSlots.remove(slot)
                self?.uploadProgress.removeValue(forKey: slot)
                self?.setSlotMedia(slot, .sticker(file))
            }
            if let stickersController {
                LoomPopovers.show(stickersController, in: view, element: anchorId, edge: .maxY, isStatic: true)
            }
        case "location":
            let select: (TelegramMediaMap) -> Void = { [weak self] map in
                guard let self else { return }
                self.uploadDisposables.set(nil, forKey: slot)
                self.uploadDisposables.set(nil, forKey: slot + "_gen")
                self.uploadingSlots.remove(slot)
                self.uploadProgress.removeValue(forKey: slot)
                self.setSlotMedia(slot, .location(map, hasThumbnail: false))
                let name = "map:\(map.latitude),\(map.longitude):\(slot)_\(self.revisionBySlot[slot] ?? 0):thumbnail"
                self.mapRequests[slot] = self.images.loadImage(name, size: CGSize(width: 48, height: 48), scale: 2) { [weak self] image, _ in
                    guard let self, let image, case let .location(currentMap, _) = self.mediaBySlot[slot], currentMap == map else { return }
                    self.setSlotMedia(slot, .location(map, hasThumbnail: true), visual: LoomMediaImages.Item(media: map, dimensions: CGSize(width: 24, height: 24), placeholder: image, signal: { _ in .complete() }))
                }
            }
            LoomScreens.present("location.picker", context: context, state: ["destination": "select"], native: ["interaction": chatInteraction, "select": select])
        default:
            break
        }
    }

    private func removeMedia(_ slot: String) {
        uploadDisposables.set(nil, forKey: slot)
        uploadDisposables.set(nil, forKey: slot + "_gen")
        setSlotMedia(slot, nil)
    }

    private func pickEmoji(field: String, anchorId: String) {
        guard let view = loomView else { return }
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, state: ["input": true, "ignorePremium": true]) as? LoomScreenController else { return }
        emojis.onResult = { [weak self, weak emojis] result in
            if case let .record(record) = result, let file = emojis?.stickerFiles.file(record["file"]?.text ?? "") {
                self?.customEmojiFiles[file.fileId.id] = file
                self?.screen?.handle("emojiPicked", [.string(field), .string(file.customEmojiText ?? file.stickerText ?? clown), .string(String(file.fileId.id))])
            } else if let string = result.asString { self?.screen?.handle("emojiPicked", [.string(field), .string(string), .null]) }
        }
        LoomPopovers.show(emojis, in: view, element: anchorId)
    }

    private func visibleOption(_ optionIds: [String]) -> String {
        guard let view = loomView else { return "" }
        for optionId in optionIds {
            guard let row = view.element(id: "inputRow.\(optionId)") else { return "" }
            let frame = view.rect(of: row)
            var visibleFrame = frame.intersection(view.visibleRect)
            var ancestor = row.layoutParent
            while let parent = ancestor {
                if parent.kind.isScroll {
                    visibleFrame = visibleFrame.intersection(view.rect(of: parent))
                }
                ancestor = parent.layoutParent
            }
            guard !visibleFrame.isEmpty else { return "" }
            guard visibleFrame.height == frame.height else { continue }
            return optionId
        }
        return ""
    }

    private func cancelRewrite() {
        if let pending = agentPending {
            agentPending = nil
            pending.disposable.dispose()
            pending.finish?()
        }
    }

    private func rewrite(_ draft: Value, reply: @escaping (Value) -> Void) {
        let state = buildState(from: draft).forSending(isPremium: context.isPremium)
        guard let payload = state.agentPayload,
              let encoded = payload.encoded,
              let signal = PollResultsHooks.agentRewrite?(chatInteraction.interactionContext.peerId.toInt64(), chatInteraction.peerId, encoded) else {
            reply(.null)
            return
        }
        cancelRewrite()
        agentToken += 1
        let token = agentToken
        let disposable = MetaDisposable()
        var finish: (() -> Void)?
        if let view = loomView, let card = view.element(id: "questionCard") {
            let rect = view.rect(of: card)
            if rect.width > 0, view.bounds.contains(rect) {
                finish = PollResultsHooks.agentGlow?(view, rect, 10)
            }
        }
        agentPending = (token, disposable, finish)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, let pending = self.agentPending, pending.token == token else { return }
            self.agentPending = nil
            pending.finish?()
            if text != encoded, let rewritten = payload.decode(text) {
                reply(.record(["question": .string(rewritten.question), "options": .list(rewritten.options.map(Value.string))]))
            } else {
                reply(.null)
            }
        }))
    }

    private func send(_ draft: Value) {
        let prepared = buildState(from: draft).forSending(isPremium: context.isPremium)
        chatInteraction.sendPoll(prepared.media(accountPeerId: context.peerId), caption: prepared.descriptionState.textInputState())
    }

    private func addOption(_ value: Value) {
        guard case let .addOption(messageId, existingOptions) = source,
              case let .record(fields) = value else { return }
        let id = fields["id"]?.asString ?? ""
        let text = fields["text"]?.asString ?? ""
        let inputState = richTextInputState(text, fields["entities"])
        let pollOption = NewPollOption(identifier: id, textState: inputState.textInputState(), selected: false, media: mediaBySlot[id])
        let state = NewPollState(options: [pollOption], mode: .normal(anonymous: true), textState: .init())
        guard let result = state.addedOption(existingOptionCount: existingOptions.count, accountPeerId: context.peerId, timestamp: context.timestamp, isPremium: context.isPremium) else {
            return
        }
        chatInteraction.appendPollOption(messageId, result)
    }

    private func buildState(from draft: Value) -> NewPollState {
        NewPollState(draft: draft, media: mediaBySlot, input: richTextInputState)
    }

    private func richTextInputState(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let state = ChatTextRecords.state(text, entities)
        guard !customEmojiFiles.isEmpty else { return state }
        let attributes = state.attributes.map { attribute -> ChatTextInputAttribute in
            if case let .animated(range, text, fileId, nil, info) = attribute, let file = customEmojiFiles[fileId] {
                return .animated(range, text, fileId, file, info)
            }
            return attribute
        }
        return ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
    }
}

private extension TelegramEngine {
    func uploadPollMedia(_ media: Media, peerId: PeerId) -> Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError>? {
        func thumbnail(_ representations: [TelegramMediaImageRepresentation]) -> Data? {
            guard let small = representations.first else { return nil }
            return MediaBoxContent.read(path: resources.resourceStoragePath(resource: EngineMediaResource(small.resource)))
        }
        if let image = media as? TelegramMediaImage, let rep = largestImageRepresentation(image.representations),
           let resource = rep.resource as? LocalFileReferenceMediaResource, let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            return standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: peerId, text: "",
                                           source: .data(data), thumbnailData: thumbnail(image.representations), dimensions: rep.dimensions)
        }
        guard let file = media as? TelegramMediaFile else { return nil }
        return standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: peerId, text: "", source: .resource(.standalone(resource: file.resource)),
                                      thumbnailData: thumbnail(file.previewRepresentations) ?? file.immediateThumbnailData,
                                      mimeType: file.mimeType, attributes: file.attributes, hintFileIsLarge: (file.size ?? 0) > 10 * 1024 * 1024)
    }
}
