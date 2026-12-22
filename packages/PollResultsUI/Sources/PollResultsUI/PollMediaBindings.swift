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
import ChatModeTypes
import FoundationUtils
import Strings
import LoomCore
import LoomUI

final class PollMediaBindings: LoomScreenLibrary {
    let chatInteraction: any NewPollChatInteraction
    let context: any AccountContextProtocol
    let source: NewPollSource
    let images: LoomMediaImages

    private var mediaBySlot: [String: NewPollMedia] = [:]
    private var revisionBySlot: [String: Int] = [:]
    private var uploadingSlots: Set<String> = []
    private var uploadProgress: [String: Float] = [:]
    private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
    private let uploadDisposables = DisposableDict<String>()
    private var mapRequests: [String: LoomImageRequest] = [:]
    let attachments = ValuePromise<Value>(.record([:]))
    weak var screen: LoomScreenController?
    private var loomView: LoomView? { screen?.loomView }
    private var stickersController: LoomScreenHost?
    private var stickerCallback: ((TelegramMediaFile) -> Void)?
    private var agentPending: (token: Int, disposable: MetaDisposable, finish: (() -> Void)?)?
    private var agentToken = 0

    init(chatInteraction: any NewPollChatInteraction, source: NewPollSource) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.pollContext
        self.source = source
        self.images = LoomMediaImages(fallback: (chatInteraction.pollContext as? LoomUIContextProviding)?.loomImages)
    }

    deinit { stop() }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = publish
    }

    func close() { stop() }

    func stop() {
        uploadDisposables.dispose()
        mapRequests.removeAll()
        cancelRewrite()
    }

    func publish(_ value: Value) {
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

    func prepared(_ slot: String) -> Media? {
        guard case let .file(_, media) = mediaBySlot[slot] else { return nil }
        uploadingSlots.insert(slot)
        progress(slot, 0)
        return media
    }

    func start(_ slot: String, _ disposable: Disposable) {
        uploadDisposables.set(disposable, forKey: slot)
    }

    func progress(_ slot: String, _ value: Float) {
        uploadProgress[slot] = value
        publishAttachments()
    }

    func uploaded(_ slot: String, _ media: Media?) {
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
            return PollResultsHooks.shared.generateMedia(container, account, false) |> map { media, _ in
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
                let picker = LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro", "peerId": .int(Int(chatInteraction.pollPeerId.toInt64()))], native: ["chatInteraction": chatInteraction]) as? LoomScreenController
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

    func removeMedia(slot: String) {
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

    func visibleOption(_ optionIds: [String]) -> String {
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

    func cancelRewrite() {
        if let pending = agentPending {
            agentPending = nil
            pending.disposable.dispose()
            pending.finish?()
        }
    }

    func rewrite(_ draft: Value, reply: @escaping (Value) -> Void) {
        let state = buildState(from: draft).forSending(isPremium: context.isPremium)
        guard let payload = state.agentPayload,
              let encoded = payload.encoded,
              let signal = PollResultsHooks.shared.agentRewrite?(chatInteraction.pollContext.peerId.toInt64(), chatInteraction.pollPeerId, encoded) else {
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
                finish = PollResultsHooks.shared.agentGlow?(view, rect, 10)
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

    func send(_ draft: Value) {
        let prepared = buildState(from: draft).forSending(isPremium: context.isPremium)
        chatInteraction.sendPollMedias([prepared.media(accountPeerId: context.peerId)], prepared.descriptionState.textInputState(), false, nil, false, nil, false, nil, false)
    }

    func addOption(option value: Value) {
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
        guard case let .record(fields) = draft else {
            return NewPollState(options: [], mode: .normal(anonymous: true), textState: .init())
        }
        let questionText = fields["question"]?.asString ?? ""
        let questionInput = richTextInputState(questionText, fields["questionEntities"])
        let descriptionText = fields["description"]?.asString ?? ""
        let descriptionInput = richTextInputState(descriptionText, fields["descriptionEntities"])
        let explanationText = fields["explanation"]?.asString ?? ""
        let explanationInput = richTextInputState(explanationText, fields["explanationEntities"])

        let anonymous = fields["isAnonymous"]?.isTruthy ?? true
        let modeName = fields["mode"]?.asString ?? "normal"
        let mode: NewPollMode
        switch modeName {
        case "quiz":
            mode = .quiz(anonymous: anonymous)
        case "multiple":
            mode = .multiple(anonymous: anonymous)
        default:
            mode = .normal(anonymous: anonymous)
        }

        let options: [NewPollOption] = (fields["options"]?.asList ?? []).compactMap { item in
            guard case let .record(of) = item else { return nil }
            let id = of["id"]?.asString ?? ""
            let text = of["text"]?.asString ?? ""
            let selected = of["selected"]?.isTruthy ?? false
            let input = richTextInputState(text, of["entities"])
            return NewPollOption(identifier: id, textState: input.textInputState(), selected: selected, media: mediaBySlot[id])
        }

        let deadlineTimeout = fields["deadlineTimeout"]?.asInt.flatMap(Int32.init(exactly:))
        let deadlineDate = fields["deadlineDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) }

        return NewPollState(
            options: options,
            mode: mode,
            quizExplanation: explanationInput.textInputState(),
            textState: questionInput.textInputState(),
            descriptionState: descriptionInput.textInputState(),
            descriptionMedia: mediaBySlot["description"],
            solutionMedia: mediaBySlot["solution"],
            allowAddingOptions: fields["allowAddingOptions"]?.isTruthy ?? false,
            allowRevoting: fields["allowRevoting"]?.isTruthy ?? false,
            shuffleOptions: fields["shuffleOptions"]?.isTruthy ?? false,
            limitDuration: fields["limitDuration"]?.isTruthy ?? false,
            deadlineTimeout: deadlineTimeout,
            deadlineDate: deadlineDate,
            hideResults: fields["hideResults"]?.isTruthy ?? false,
            restrictToSubscribers: fields["restrictToSubscribers"]?.isTruthy ?? false,
            limitByCountry: fields["limitByCountry"]?.isTruthy ?? false,
            countries: fields["countries"]?.asList?.compactMap(\.asString) ?? []
        )
    }

    private func richTextInputState(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let state = LoomInputRichText.state(text, entities)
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
