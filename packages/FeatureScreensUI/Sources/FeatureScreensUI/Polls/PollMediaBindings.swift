import Foundation
import TelegramCore
import SwiftSignalKit
import InputView
import FeatureNavigation
import InputDataUI
import ChatCore
import ChatModeTypes
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import ChatHistoryModel
import FoundationUtils
import PlatformServices
import Strings
import LoomApp
import LoomTelegramAPI
import LoomUI
import TelegramEngineBackend

final class PollRewrite {
    private var pending: (request: MetaDisposable, removeGlow: (() -> Void)?)?

    func cancel() {
        guard let pending else { return }
        self.pending = nil
        pending.request.dispose()
        pending.removeGlow?()
    }

    func start(_ payload: PollAgentPayload?, interaction: any PollChatInteraction, screen: LoomScreenController?, checklist: Bool) {
        cancel()
        let request = MetaDisposable()
        pending = (request, nil)
        let finish: (Value?) -> Void = { [weak self, weak request, weak screen] result in
            guard let self, let request, self.pending?.request === request else { return }
            self.cancel()
            if let result { _ = screen?.handle("rewriteFinished", [result]) }
        }
        let reply: (Value?) -> Void = { result in
            if checklist { DispatchQueue.main.async { finish(result) } } else { finish(result) }
        }
        guard let payload, let encoded = payload.encoded,
              let signal = ChatAgentHooks.transformInAccount?(interaction.interactionContext.peerId.toInt64(), interaction.peerId, .poll, encoded) else { return reply(.null) }
        if let view = screen?.platformView, let rect = view.pageRect(id: checklist ? "titleCard" : "questionCard"),
           rect.width > 0, (checklist ? view.visibleRect : view.bounds).contains(rect) {
            pending?.removeGlow = PollScreen.agentGlow?(view, rect, 10)
        }
        request.set((signal |> take(1) |> deliverOnMainQueue).start(next: { text in
            guard text != encoded, let rewritten = payload.decode(text) else { return reply(.null) }
            reply(.record([
                (checklist ? "title" : "question"): .string(rewritten.question),
                (checklist ? "tasks" : "options"): .list(rewritten.options.map(Value.string))
            ]))
        }, completed: { reply(checklist ? .null : nil) }))
    }
}

public final class PollScreen: LoomBoundLibrary, LoomPageBackend {
    public static var agentGlow: ((any LoomPageView, CGRect, CGFloat) -> () -> Void)?
    private static let maxKeptPolls = 8
    private static var takenIds = Set<EngineMediaResource.Id>()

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
    private var stickersController: LoomScreenController?
    private let rewrite = PollRewrite()
    private var pickedFiles: [String: KeptPoll.PickedFile] = [:]
    private var keptId: EngineMediaResource.Id?
    private var restoredPoll: Data?
    private var quitting: PlatformObservation?

    public init?(_ arguments: LoomScreenArguments) {
        guard let interaction: any PollChatInteraction = arguments.native("interaction"), let source: ChatPollSource = arguments.native("source") else { return nil }
        (chatInteraction, context, self.source, isChannel) = (interaction, interaction.interactionContext, source, arguments.native("isChannel") ?? false)
        images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    deinit {
        close()
        guard let keptId else { return }
        forgetRestoredPoll { Self.release(keptId) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        var isQuiz: Value = .null
        switch source {
        case .new: break
        case let .setup(quiz): isQuiz = quiz.map(Value.bool) ?? .null
        case let .addOption(_, existing): screen.state["existingOptions"] = .list(existing.map(Value.string))
        }
        screen.state["preset"] = ["isChannel": .bool(isChannel), "isQuiz": isQuiz]
        keptId = takeKeptId()
        restoredPoll = keptId.flatMap { context.engine.resources.keptPoll($0) }
        restoredPoll.flatMap(KeptPoll.init)?.fields.forEach { screen.state[$0] = $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("page") { self }
        screen.onPublish = { [weak self] in self?.publish($0) }
        quitting = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)]) { [weak self] in
            self?.keepPoll()
        }
        restoreMedia()
    }

    private static func release(_ id: EngineMediaResource.Id) {
        Queue.mainQueue().async { takenIds.remove(id) }
    }

    private func takeKeptId() -> EngineMediaResource.Id? {
        let place = chatInteraction.chatLocation
        guard chatInteraction.storesDraft, place.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        let kind: String
        switch source {
        case .new: kind = "new"
        case let .setup(isQuiz): kind = isQuiz.map { $0 ? "quiz" : "poll" } ?? "any"
        case .addOption: return nil
        }
        let schedule = chatInteraction.mode == .scheduled ? "_scheduled" : ""
        let name = "poll-draft_\(context.peerId.toInt64())_\(place.peerId.toInt64())_\(place.threadId ?? 0)_\(kind)\(schedule)"
        let free = (0 ..< Self.maxKeptPolls).map { EngineMediaResource.Id("\(name)_\($0)") }.filter { !Self.takenIds.contains($0) }
        guard let id = free.first(where: { context.engine.resources.keptPoll($0) != nil }) ?? free.first else { return nil }
        Self.takenIds.insert(id)
        return id
    }

    private var unfinishedPoll: Data? {
        guard let screen else { return nil }
        let fields = LoomRecord(KeptPoll.fieldNames.reduce(into: [:]) { $0[$1] = screen.slotValue($1) })
        let ready = mediaBySlot.filter { uploadProgress[$0.key] == nil }.mapValues(\.media)
        return KeptPoll(fields: fields, media: ready, files: pickedFiles).encoded
    }

    private func keepPoll() {
        if !AppQuit.isAgreed, screen?.hasUnsavedInput == true {
            storePoll()
        } else {
            let forgotten = DispatchSemaphore(value: 0)
            forgetRestoredPoll { forgotten.signal() }
            _ = forgotten.wait(timeout: .now() + 1)
        }
    }

    @discardableResult
    private func storePoll() -> Data? {
        guard let keptId, let poll = unfinishedPoll else { return nil }
        restoredPoll = nil
        context.engine.resources.storeResourceData(id: keptId, data: poll, synchronous: true)
        return poll
    }

    private func forgetRestoredPoll(then done: @escaping () -> Void) {
        guard let keptId, let restoredPoll else { return done() }
        self.restoredPoll = nil
        context.engine.resources.forgetPoll(restoredPoll, keptId, then: done)
    }

    private func restoreMedia() {
        guard let kept = restoredPoll.flatMap(KeptPoll.init) else { return }
        let files = kept.files.filter { FileManager.default.isReadableFile(atPath: $1.path) }
        for (slot, media) in kept.media where files[slot] == nil {
            if let map = media as? TelegramMediaMap {
                showLocation(map, in: slot)
            } else {
                setSlotMedia(slot, .init(media: media))
            }
        }
        for (slot, file) in files {
            generateAndUpload(path: file.path, isFile: file.isFile, slotKey: slot)
        }
    }

    public func close() {
        uploadDisposables.dispose()
        mapRequests.removeAll()
        rewrite.cancel()
    }

    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case .pollAttachments = read.fields else { return nil }
        return attachments.get().start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .rewritePoll(draft):
            let state = NewPollState(draft: draft, media: mediaBySlot).forSending(isPremium: context.isPremium)
            rewrite.start(state.agentPayload, interaction: chatInteraction, screen: screen, checklist: false)
        case .cancelPollRewrite: rewrite.cancel()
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
            let sticker = file.flatMap { isSticker($0) ? $0 : nil }
            let image = sticker.map { screen?.stickerFiles.register($0) ?? "" } ?? LoomMediaImages.name(imageKey(slot))
            fields[slot] = .record([
                "isSticker": .bool(sticker != nil),
                "isVideo": .bool(file?.isVideo == true),
                "isFile": .bool(file != nil),
                "hasFilePreview": .bool(file.map(hasPreview) ?? false),
                "isLocation": .bool(media is TelegramMediaMap),
                "hasThumbnail": .bool(pollMedia.hasThumbnail),
                "image": .string(image),
                "uploading": .bool(uploadProgress[slot] != nil),
                "progress": .double(Double(uploadProgress[slot] ?? 0)),
            ])
        }
        attachments.set(.record(fields))
    }

    private func imageKey(_ slot: String) -> String {
        "\(slot)_\(revisionBySlot[slot] ?? 0)"
    }

    private func isSticker(_ file: TelegramMediaFile) -> Bool {
        file.isSticker || file.isAnimatedSticker || file.isVideoSticker
    }

    private func hasPreview(_ file: TelegramMediaFile) -> Bool {
        !file.previewRepresentations.isEmpty || file.immediateThumbnailData != nil
    }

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
        if !keepsFile {
            pickedFiles[slot] = nil
        }
        uploadDisposables.set(nil, forKey: slot)
        uploadProgress[slot] = nil
        setSlotMedia(slot, media)
    }

    private func registerVisual(key: String, pollMedia: NewPollMedia) {
        let account = context.account
        let media = pollMedia.media
        var size: CGSize?
        let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
        if let file = media as? TelegramMediaFile, !isSticker(file), file.isVideo || hasPreview(file) {
            size = file.dimensions?.size
            let reference = FileMediaReference.standalone(media: file)
            signal = { scale in
                file.isVideo
                    ? chatMessageVideo(account: account, fileReference: reference, scale: scale)
                    : chatMessageImageFile(account: account, fileReference: reference, scale: scale)
            }
        } else if let image = media as? TelegramMediaImage {
            size = largestImageRepresentation(image.representations)?.dimensions.size
            let reference = ImageMediaReference.standalone(media: image)
            signal = { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false, autoFetchFullSize: true)
            }
        } else {
            return
        }
        images.update([key: .init(media: media, dimensions: size ?? CGSize(width: 24, height: 24), signal: signal)])
    }

    private func upload(_ slot: String) {
        guard pickedFiles[slot] != nil, let media = mediaBySlot[slot]?.media else { return replaceMedia(slot, with: nil) }
        progress(slot, 0)
        let upload = context.engine.uploadPollMedia(media, peerId: chatInteraction.peerId)
        uploadDisposables.set(context.sayIfRefused(upload |> deliverOnMainQueue |> afterNext { [weak self] event in
            switch event {
            case let .progress(value): self?.progress(slot, value)
            case let .result(.media(reference)): self?.replaceMedia(slot, with: .init(media: reference.media), keepsFile: true)
            }
        }, answered: { [weak self] accepted in if !accepted { self?.replaceMedia(slot, with: nil) } }), forKey: slot)
    }

    private func progress(_ slot: String, _ value: Float) {
        uploadProgress[slot] = value
        publishAttachments()
    }

    private func generateAndUpload(path: String, isFile: Bool, slotKey: String) {
        let isPhoto = !isFile && FeatureFilePanelsHooks.photoExts.contains(path.nsstring.pathExtension.lowercased())
        let image: Signal<LoomPixelImage?, NoError> = isPhoto ? isolatedImageSignal(URL(fileURLWithPath: path)) : .single(nil)
        let account = context.account
        let signal = image |> mapToSignal { image -> Signal<String, NoError> in
            image.map { putToTemp(image: $0, compress: true) } ?? .single(path)
        } |> mapToSignal { path -> Signal<EngineRawMedia, NoError> in
            let container = MediaSenderContainer(path: path, isFile: isFile)
            return Sender.generateMedia(for: container, account: account, isSecretRelated: false) |> map { $0.0 }
        } |> deliverOnMainQueue

        let preparation = MetaDisposable()
        pickedFiles[slotKey] = .init(path: path, isFile: isFile)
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
            guard let view = screen?.platformView else { return }
            if stickersController == nil {
                stickersController = LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro", "peerId": .int(Int(chatInteraction.peerId.toInt64()))], native: ["chatInteraction": chatInteraction]) as? LoomScreenController
            }
            guard let picker = stickersController else { return }
            picker.onResult = { [weak self, weak picker] result in
                if case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") {
                    self?.replaceMedia(slot, with: .init(media: file))
                }
            }
            LoomPopovers.show(picker, in: view, element: anchorId, edge: .maxY, isStatic: true)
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
        guard let view = screen?.platformView else { return "" }
        for optionId in optionIds {
            let id = "inputRow.\(optionId)"
            guard let frame = view.pageRect(id: id), let visible = view.visiblePopoverAnchor(id) else { return "" }
            if visible.height == frame.height { return optionId }
        }
        return ""
    }

    private func send(_ draft: LoomRecord) {
        let prepared = NewPollState(draft: draft, media: mediaBySlot).forSending(isPremium: context.isPremium)
        let poll = prepared.media(accountPeerId: context.peerId)
        chatInteraction.sendPoll(poll, caption: prepared.descriptionState.textInputState()) { [weak self] in
            guard let self else { return }
            self.quitting = nil
            if let keptId = self.keptId, let draft = self.storePoll() {
                self.keptId = nil
                let resources = self.context.engine.resources
                _ = self.context.engine.mediaBecomesMessage(poll.pollId, in: self.chatInteraction.peerId).start(completed: {
                    resources.forgetPoll(draft, keptId) { Self.release(keptId) }
                })
            }
            self.screen?.finish(.null)
        }
    }

    private func addOption(_ fields: LoomRecord) {
        guard case let .addOption(messageId, existingOptions) = source else { return }
        let state = NewPollState(draft: ["options": [.record(fields)]], media: mediaBySlot)
        guard let result = state.addedOption(existingOptionCount: existingOptions.count, accountPeerId: context.peerId, timestamp: context.timestamp, isPremium: context.isPremium) else {
            _ = screen?.handle("optionRefused")
            return
        }
        chatInteraction.appendPollOption(messageId, result) { [weak screen] added in
            if added { screen?.finish(.null) } else { _ = screen?.handle("optionRefused") }
        }
    }
}

private extension TelegramEngine.Resources {
    func keptPoll(_ id: EngineMediaResource.Id) -> Data? {
        completedResourceStoragePath(id: id).flatMap { path in
            EngineMediaResource.ResourceData(path: path, availableSize: 0, isComplete: true).read()
        }
    }

    func forgetPoll(_ poll: Data, _ id: EngineMediaResource.Id, then done: @escaping () -> Void) {
        guard keptPoll(id) == poll else { return done() }
        _ = removeCachedResources(ids: [id], force: true).start(completed: done)
    }
}

private extension TelegramEngine {
    func uploadPollMedia(_ media: EngineRawMedia, peerId: EnginePeer.Id) -> Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError> {
        func thumbnail(_ representations: [TelegramMediaImageRepresentation]) -> Data? {
            guard let small = representations.first else { return nil }
            return EngineMediaBoxContent.read(path: resources.resourceStoragePath(resource: EngineMediaResource(small.resource)))
        }
        if let image = media as? TelegramMediaImage, let rep = largestImageRepresentation(image.representations),
           let resource = rep.resource as? LocalFileReferenceMediaResource, let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            return resources.standaloneUploadedImage(peerId: peerId, text: "", source: .data(data),
                                                     thumbnailData: thumbnail(image.representations), dimensions: rep.dimensions)
        }
        guard let file = media as? TelegramMediaFile else { return .fail(.generic) }
        return resources.standaloneUploadedFile(peerId: peerId, text: "", source: .resource(.standalone(resource: file.resource)),
                                                thumbnailData: thumbnail(file.previewRepresentations) ?? file.immediateThumbnailData,
                                                mimeType: file.mimeType, attributes: file.attributes, hintFileIsLarge: (file.size ?? 0) > 10 * 1024 * 1024)
    }
}
