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
import PlatformServices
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
    private var uploadProgress: [String: Float] = [:]
    private let uploadDisposables = DisposableDict<String>()
    private var mapRequests: [String: LoomImageRequest] = [:]
    private let attachments = ValuePromise<Value>(.record([:]))
    private weak var screen: LoomScreenController?
    private var loomView: LoomView? { screen?.loomView }
    private var stickersController: LoomScreenHost?
    private var stickerCallback: ((TelegramMediaFile) -> Void)?
    private var agentPending: (token: Int, disposable: MetaDisposable, finish: (() -> Void)?)?
    private var agentToken = 0
    private var pickedFiles: [String: (path: String, isFile: Bool)] = [:]
    private var restoresMedia: (() -> Void)?
    private var quitting: PlatformObservation?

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
        restoreDraft(&screen)
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("page") { self }
        screen.onPublish = { [weak self] in self?.publish($0) }
        quitting = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)]) { [weak self] in self?.keepDraft() }
        restoresMedia?()
        restoresMedia = nil
    }

    private static let draftFields = ["question", "questionEntities", "description", "descriptionEntities", "explanation", "explanationEntities", "options", "nextOptionId", "rightAnswer",
                                      "mode", "isAnonymous", "allowAddingOptions", "allowRevoting", "shuffleOptions", "limitDuration", "deadlineTimeout", "deadlineDate", "hideResults",
                                      "restrictToSubscribers", "limitByCountry", "countries"]

    private var draftId: EngineMediaResource.Id? {
        let place = chatInteraction.chatLocation, kind: String
        switch source {
        case .new: kind = "new"
        case let .setup(isQuiz): kind = isQuiz.map { $0 ? "quiz" : "poll" } ?? "any"
        case .addOption: return nil
        }
        guard chatInteraction.storesDraft, place.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        return EngineMediaResource.Id("poll-draft_\(place.peerId.toInt64())_\(place.threadId ?? 0)_\(kind)" + (chatInteraction.mode == .scheduled ? "_scheduled" : ""))
    }

    private func keepDraft() {
        guard !AppQuit.isAgreed, let draftId, let screen, screen.hasUnsavedInput, let view = screen.loomView else { return }
        var draft: [String: Value] = [:]
        Self.draftFields.forEach { draft[$0] = view.value(of: $0) }
        draft["files"] = .record(LoomRecord(pickedFiles.mapValues { ["path": .string($0.path), "isFile": .bool($0.isFile)] }))
        let ready = mediaBySlot.filter { uploadProgress[$0.key] == nil }
        draft["media"] = .list(ready.keys.map(Value.string))
        guard let fields = LoomJSON.boundedObject(.record(LoomRecord(draft))), let json = try? JSONSerialization.data(withJSONObject: fields) else { return }
        let encoder = PostboxEncoder()
        encoder.encodeData(json, forKey: "draft")
        ready.forEach { encoder.encodeObject($1.media, forKey: $0) }
        context.engine.resources.storeResourceData(id: draftId, data: encoder.makeData(), synchronous: true)
    }

    private func restoreDraft(_ screen: inout LoomScreenConfiguration) {
        let resources = context.engine.resources
        guard let draftId, let path = resources.completedResourceStoragePath(id: draftId),
              let data = EngineMediaResource.ResourceData(path: path, availableSize: 0, isComplete: true).read() else { return }
        _ = resources.removeCachedResources(ids: [draftId], force: true).start()
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
        guard let json = decoder.decodeDataForKey("draft"), case let .record(draft)? = LoomJSON.decodeUTF8(json, maxBytes: 1 << 20, maxNodes: 1 << 16) else { return }
        Self.draftFields.forEach { if let value = draft[$0] { screen.state[$0] = value } }
        let media = (draft["media"]?.asList ?? []).compactMap { slot in (decoder.decodeObjectForKey(slot.text) as? Media).map { (slot.text, $0) } }
        restoresMedia = { [weak self] in
            for (slot, media) in media {
                if let map = media as? TelegramMediaMap { self?.showLocation(map, in: slot) } else { self?.setSlotMedia(slot, .init(media: media)) }
            }
            guard case let .record(files)? = draft["files"] else { return }
            for (slot, file) in files {
                guard case let .record(file) = file, let path = file["path"]?.asString, FileManager.default.isReadableFile(atPath: path) else { continue }
                self?.generateAndUpload(path: path, isFile: file["isFile"] == true, slotKey: slot)
            }
        }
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
        case let .rewritePoll(draft): rewrite(draft) { [weak screen] in _ = screen?.handle("rewriteFinished", [$0]) }
        case .cancelPollRewrite: cancelRewrite()
        case let .sendPoll(draft): send(draft)
        case let .addPollOption(option): addOption(option)
        case let .removePollMedia(slot): replaceMedia(slot, with: nil)
        case let .uploadPollMedia(slot): upload(slot)
        default: return false
        }
        return true
    }

    private func publish(_ value: Value) {
        guard case let .record(fields) = value else { return }
        if let ids = fields["visible"]?.asList {
            screen?.handle("quizAnchor", [.string(visibleOption(ids.map(\.text)))])
        } else if let slot = fields["slot"]?.asString, let kind = fields["kind"]?.asString {
            pickMedia(slot: slot, kind: kind, anchorId: fields["anchor"]?.asString ?? "")
        }
    }

    private func publishAttachments() {
        var fields: [String: Value] = [:]
        for (slot, pollMedia) in mediaBySlot {
            let media = pollMedia.media
            let file = media as? TelegramMediaFile
            let type: String
            var image = LoomMediaImages.name(imageKey(slot))
            if let file, isSticker(file) {
                type = "sticker"
                image = loomView.flatMap { LoomStickerFiles.owner(of: $0) }?.register(file) ?? ""
            } else {
                type = file.map { $0.isVideo ? "video" : "file" } ?? "other"
            }
            fields[slot] = .record([
                "type": .string(type),
                "hasFilePreview": .bool(file.map { !$0.previewRepresentations.isEmpty || $0.immediateThumbnailData != nil } ?? false),
                "isLocation": .bool(media is TelegramMediaMap),
                "hasThumbnail": .bool(pollMedia.hasThumbnail),
                "image": .string(image),
                "uploading": .bool(uploadProgress[slot] != nil),
                "progress": .double(Double(uploadProgress[slot] ?? 0)),
            ])
        }
        attachments.set(.record(fields))
    }

    private func imageKey(_ slot: String) -> String { "\(slot)_\(revisionBySlot[slot] ?? 0)" }

    private func isSticker(_ file: TelegramMediaFile) -> Bool { file.isSticker || file.isAnimatedSticker || file.isVideoSticker }

    private func setSlotMedia(_ slot: String, _ pollMedia: NewPollMedia?, visual: LoomMediaImages.Item? = nil) {
        revisionBySlot[slot, default: 0] += 1
        let key = imageKey(slot)
        mediaBySlot[slot] = pollMedia
        if let visual {
            images.update([key: visual])
        } else if let pollMedia {
            registerVisual(key: key, pollMedia: pollMedia)
        }
        publishAttachments()
    }

    private func replaceMedia(_ slot: String, with media: NewPollMedia?, keepsFile: Bool = false) {
        if !keepsFile { pickedFiles[slot] = nil }
        uploadDisposables.set(nil, forKey: slot)
        uploadProgress[slot] = nil
        setSlotMedia(slot, media)
    }

    private func registerVisual(key: String, pollMedia: NewPollMedia) {
        let thumbSize = CGSize(width: 24, height: 24)
        if let file = pollMedia.media as? TelegramMediaFile, isSticker(file) {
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
        guard let media = mediaBySlot[slot]?.media else { return replaceMedia(slot, with: nil) }
        progress(slot, 0)
        guard let upload = context.engine.uploadPollMedia(media, peerId: chatInteraction.peerId) else { return replaceMedia(slot, with: nil) }
        uploadDisposables.set((upload |> deliverOnMainQueue).start(next: { [weak self] event in
            switch event {
            case let .progress(value): self?.progress(slot, value)
            case let .result(.media(reference)): self?.replaceMedia(slot, with: .init(media: reference.media), keepsFile: true)
            }
        }, error: { [weak self] _ in self?.replaceMedia(slot, with: nil) }), forKey: slot)
    }

    private func progress(_ slot: String, _ value: Float) {
        uploadProgress[slot] = value
        publishAttachments()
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
        let signal = preparedPath |> mapToSignal { path -> Signal<Media, NoError> in
            let container = MediaSenderContainer(path: path, isFile: isFile)
            return Sender.generateMedia(for: container, account: account, isSecretRelated: false) |> map { $0.0 }
        } |> deliverOnMainQueue

        let preparation = MetaDisposable()
        pickedFiles[slotKey] = (path, isFile)
        uploadDisposables.set(preparation, forKey: slotKey)
        preparation.set(signal.start(next: { [weak self] media in
            guard let self else { return }
            self.setSlotMedia(slotKey, .init(media: media))
            self.screen?.handle("prepared", [.string(slotKey)])
        }))
    }

    private func pickMedia(slot: String, kind: String, anchorId: String) {
        switch kind {
        case "photoVideo", "file":
            let isFile = kind == "file"
            FeatureFilePanelsHooks.filePanel(with: isFile ? nil : FeatureFilePanelsHooks.mediaExts, allowMultiple: false, for: context.window) { [weak self] paths in
                guard let path = paths?.first else { return }
                self?.generateAndUpload(path: path, isFile: isFile, slotKey: slot)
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
                self?.replaceMedia(slot, with: .init(media: file))
            }
            if let stickersController {
                LoomPopovers.show(stickersController, in: view, element: anchorId, edge: .maxY, isStatic: true)
            }
        case "location":
            let select: (TelegramMediaMap) -> Void = { [weak self] in self?.showLocation($0, in: slot) }
            LoomScreens.present("location.picker", context: context, state: ["destination": "select"], native: ["interaction": chatInteraction, "select": select])
        default:
            break
        }
    }

    private func showLocation(_ map: TelegramMediaMap, in slot: String) {
        replaceMedia(slot, with: .init(media: map))
        let name = "map:\(map.latitude),\(map.longitude):\(imageKey(slot)):thumbnail"
        mapRequests[slot] = images.loadImage(name, size: CGSize(width: 48, height: 48), scale: 2) { [weak self] image, _ in
            guard let self, let image, self.mediaBySlot[slot]?.media as? TelegramMediaMap == map else { return }
            self.setSlotMedia(slot, .init(media: map, hasThumbnail: true), visual: LoomMediaImages.Item(media: map, dimensions: CGSize(width: 24, height: 24), placeholder: image, signal: { _ in .complete() }))
        }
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

    private func rewrite(_ draft: LoomRecord, reply: @escaping (Value) -> Void) {
        let state = NewPollState(draft: draft, media: mediaBySlot).forSending(isPremium: context.isPremium)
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

    private func send(_ draft: LoomRecord) {
        let prepared = NewPollState(draft: draft, media: mediaBySlot).forSending(isPremium: context.isPremium)
        chatInteraction.sendPoll(prepared.media(accountPeerId: context.peerId), caption: prepared.descriptionState.textInputState()) { [weak screen] in screen?.finish(.null) }
    }

    private func addOption(_ fields: LoomRecord) {
        guard case let .addOption(messageId, existingOptions) = source else { return }
        let id = fields["id"]?.asString ?? ""
        let text = fields["text"]?.asString ?? ""
        let inputState = ChatTextRecords.state(text, fields["entities"])
        let pollOption = NewPollOption(identifier: id, textState: inputState.textInputState(), selected: false, media: mediaBySlot[id])
        let state = NewPollState(options: [pollOption], mode: .normal(anonymous: true), textState: .init())
        guard let result = state.addedOption(existingOptionCount: existingOptions.count, accountPeerId: context.peerId, timestamp: context.timestamp, isPremium: context.isPremium) else {
            _ = screen?.handle("optionRefused")
            return
        }
        chatInteraction.appendPollOption(messageId, result) { [weak screen] added in
            if added { screen?.finish(.null) } else { _ = screen?.handle("optionRefused") }
        }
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
