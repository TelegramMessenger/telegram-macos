import Cocoa
import MapKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InputView
import ChatHistoryModel
import InputDataUI
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import FoundationUtils
import Strings
import FilePanels
import LoomCore
import LoomUI
import LoomTelegram

struct NewPollScreenConfig {
    let state: [String: Value]
    let libraries: LoomLibraries
    let images: LoomImageSource
    let meta: [String: Value]
}

private final class NewPollSession {
    let chatInteraction: any NewPollChatInteraction
    let context: any AccountContextProtocol
    let isQuiz: Bool?
    let source: NewPollSource
    let images: LoomMediaImages

    private var mediaBySlot: [String: NewPollMedia] = [:]
    private var revisionBySlot: [String: Int] = [:]
    private var uploadingSlots: Set<String> = []
    private var uploadProgress: [String: Float] = [:]
    private var customEmojiFiles: [Int64: TelegramMediaFile] = [:]
    private var selectedCountries: [Country] = []
    private let uploadDisposables = DisposableDict<String>()
    private var attachmentsUpdate: ((Value) -> Void)?
    private weak var loomView: LoomView?
    private var stickersController: ViewController?
    private var stickerCallback: ((TelegramMediaFile) -> Void)?
    private var agentPending: (token: Int, disposable: MetaDisposable, finish: (() -> Void)?)?
    private var agentToken = 0

    init(chatInteraction: any NewPollChatInteraction, isQuiz: Bool?, source: NewPollSource) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.pollContext
        self.isQuiz = isQuiz
        self.source = source
        self.images = LoomMediaImages(fallback: (chatInteraction.pollContext as? LoomUIContextProviding)?.loomImages)
    }

    deinit {
        uploadDisposables.dispose()
        cancelRewrite()
    }

    func subscribeAttachments(_ update: @escaping (Value) -> Void) -> () -> Void {
        attachmentsUpdate = update
        update(attachmentsValue())
        return { [weak self] in
            self?.attachmentsUpdate = nil
        }
    }

    private func publishAttachments() {
        attachmentsUpdate?(attachmentsValue())
    }

    private func attachmentsValue() -> Value {
        var fields: [String: Value] = [:]
        for (slot, pollMedia) in mediaBySlot {
            let rev = revisionBySlot[slot] ?? 0
            let key = "\(slot)_\(rev)"
            let isUploading = uploadingSlots.contains(slot)
            let progress = Double(uploadProgress[slot] ?? 0)
            let hasPreview: Bool
            if let file = pollMedia.media as? TelegramMediaFile {
                hasPreview = !file.previewRepresentations.isEmpty || file.immediateThumbnailData != nil || file.isSticker || file.isAnimatedSticker || file.isVideoSticker || file.isVideo
            } else {
                hasPreview = pollMedia.media != nil
            }

            let kind: String
            let imageName: String
            let a11y: String
            if let media = pollMedia.media, hasPreview {
                if let file = media as? TelegramMediaFile, file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                    kind = "sticker"
                    imageName = loomView.flatMap { LoomStickerFiles.owner(of: $0) }.map { $0.register(file) + ":inline" } ?? ""
                    a11y = "VoiceOver.Common.Sticker"
                } else {
                    kind = "media"
                    imageName = LoomMediaImages.name(key)
                    if let file = media as? TelegramMediaFile {
                        a11y = file.isVideo ? "VoiceOver.Common.Video" : "VoiceOver.Common.File"
                    } else {
                        a11y = "VoiceOver.Common.Photo"
                    }
                }
            } else if pollMedia.thumbnail != nil {
                kind = "thumb"
                imageName = LoomMediaImages.name(key)
                a11y = "VoiceOver.Common.Location"
            } else {
                kind = "icon"
                imageName = ""
                a11y = "VoiceOver.Common.Options"
            }
            fields[slot] = .record([
                "kind": .string(kind),
                "image": .string(imageName),
                "uploading": .bool(isUploading),
                "progress": .double(progress),
                "a11y": .string(a11y),
            ])
        }
        return .record(fields)
    }

    private func setSlotMedia(_ slot: String, _ pollMedia: NewPollMedia?) {
        let rev = (revisionBySlot[slot] ?? 0) + 1
        revisionBySlot[slot] = rev
        let key = "\(slot)_\(rev)"
        if let pollMedia {
            mediaBySlot[slot] = pollMedia
            registerVisual(key: key, pollMedia: pollMedia)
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
        } else if let thumb = pollMedia.thumbnail {
            let media = pollMedia.media ?? TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: 1 ... Int64.max)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let item = LoomMediaImages.Item(media: media, dimensions: thumbSize, placeholder: thumb, signal: { _ in .complete() })
            images.update([key: item])
        }
    }

    private func uploadPollMedia(_ preparedMedia: Media, slotKey: String, thumb: CGImage?) {
        uploadingSlots.insert(slotKey)
        uploadProgress[slotKey] = 0
        publishAttachments()

        let uploadSignal: Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError>
        if let image = preparedMedia as? TelegramMediaImage,
           let rep = largestImageRepresentation(image.representations),
           let resource = rep.resource as? LocalFileReferenceMediaResource,
           let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            var thumbnailData: Data?
            if let smallRep = firstImageRepresentation(image.representations) {
                thumbnailData = MediaBoxContent.read(path: context.account.postbox.mediaBox.resourceStoragePath(smallRep.resource))
            }
            uploadSignal = standaloneUploadedImage(
                postbox: context.account.postbox,
                network: context.account.network,
                peerId: chatInteraction.pollPeerId,
                text: "",
                source: .data(data),
                thumbnailData: thumbnailData,
                dimensions: rep.dimensions
            )
        } else if let file = preparedMedia as? TelegramMediaFile {
            var thumbnailData: Data?
            if let smallRep = firstImageRepresentation(file.previewRepresentations) {
                thumbnailData = MediaBoxContent.read(path: context.account.postbox.mediaBox.resourceStoragePath(smallRep.resource))
            }
            thumbnailData = thumbnailData ?? file.immediateThumbnailData
            uploadSignal = standaloneUploadedFile(
                postbox: context.account.postbox,
                network: context.account.network,
                peerId: chatInteraction.pollPeerId,
                text: "",
                source: .resource(.standalone(resource: file.resource)),
                thumbnailData: thumbnailData,
                mimeType: file.mimeType,
                attributes: file.attributes,
                hintFileIsLarge: (file.size ?? 0) > 10 * 1024 * 1024
            )
        } else {
            setSlotMedia(slotKey, nil)
            return
        }

        let disposable = (uploadSignal |> deliverOnMainQueue).start(next: { [weak self] event in
            guard let self else { return }
            switch event {
            case let .progress(value):
                self.uploadProgress[slotKey] = value
                self.publishAttachments()
            case let .result(result):
                switch result {
                case let .media(mediaRef):
                    self.uploadingSlots.remove(slotKey)
                    self.uploadProgress.removeValue(forKey: slotKey)
                    self.setSlotMedia(slotKey, .cloud(mediaRef.media, thumbnail: thumb))
                }
            }
        }, error: { [weak self] _ in
            self?.setSlotMedia(slotKey, nil)
        })
        uploadDisposables.set(disposable, forKey: slotKey)
    }

    private func generateAndUpload(path: String, isFile: Bool, slotKey: String) {
        let preparedPath: Signal<String, NoError>
        if !isFile, photoExts.contains(path.nsstring.pathExtension.lowercased()) {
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
            self.setSlotMedia(slotKey, .file(path: path, thumbnail: nil, media: media))
            self.uploadPollMedia(media, slotKey: slotKey, thumb: nil)
        }))
    }

    func pickMedia(slot: String, kind: String, anchorId: String, call: LoomCall) {
        switch kind {
        case "photoVideo":
            filePanel(with: mediaExts, allowMultiple: false, for: context.window) { [weak self] paths in
                guard let path = paths?.first else { return }
                self?.generateAndUpload(path: path, isFile: false, slotKey: slot)
            }
        case "file":
            filePanel(with: nil, allowMultiple: false, for: context.window) { [weak self] paths in
                guard let path = paths?.first else { return }
                self?.generateAndUpload(path: path, isFile: true, slotKey: slot)
            }
        case "sticker":
            guard let view = call.origin as? LoomView, let control = view.popoverAnchor(id: anchorId) else { return }
            if stickersController == nil {
                stickersController = AppActions.perform(.pollResultsMakeStickersPicker, context, (chatInteraction.pollPeerId, chatInteraction, { [weak self] file in
                    self?.stickerCallback?(file)
                })) ?? nil
            }
            stickerCallback = { [weak self] file in
                self?.uploadDisposables.set(nil, forKey: slot)
                self?.uploadDisposables.set(nil, forKey: slot + "_gen")
                self?.uploadingSlots.remove(slot)
                self?.uploadProgress.removeValue(forKey: slot)
                self?.setSlotMedia(slot, .sticker(file, thumbnail: nil))
            }
            if let stickersController {
                showPopover(for: control, with: stickersController, edge: .maxY, static: true)
            }
        case "location":
            let locationController = PollResultsHooks.shared.makeLocationPickerModal?(chatInteraction, { [weak self] map in
                guard let self else { return }
                self.uploadDisposables.set(nil, forKey: slot)
                self.uploadDisposables.set(nil, forKey: slot + "_gen")
                self.uploadingSlots.remove(slot)
                self.uploadProgress.removeValue(forKey: slot)
                self.setSlotMedia(slot, .location(map, thumbnail: nil))
                Self.generateLocationThumbnail(latitude: map.latitude, longitude: map.longitude) { [weak self] thumb in
                    guard let self, case let .location(currentMap, _) = self.mediaBySlot[slot], currentMap == map else { return }
                    self.setSlotMedia(slot, .location(map, thumbnail: thumb))
                }
            })
            if let locationController {
                showModal(with: locationController, for: context.window)
            }
        default:
            break
        }
    }

    func removeMedia(slot: String) {
        uploadDisposables.set(nil, forKey: slot)
        uploadDisposables.set(nil, forKey: slot + "_gen")
        setSlotMedia(slot, nil)
    }

    func pickEmoji(event: String, field: String, anchorId: String, call: LoomCall) {
        guard let view = call.origin as? LoomView, let control = view.popoverAnchor(id: anchorId) else { return }
        guard let emojis = ChatHistoryModelHooks.shared.makeEmojiPicker(context, { [weak self] sticker, _, _, _, _ in
            let file = sticker.file._parse()
            self?.customEmojiFiles[file.fileId.id] = file
            let text = file.customEmojiText ?? file.stickerText ?? clown
            call.send(event, [.string(field), .string(text), .string(String(file.fileId.id))])
        }, { string, _ in
            call.send(event, [.string(field), .string(string), .null])
        }) else { return }
        showPopover(for: control, with: emojis)
    }

    func pickCountries(event: String, selectedIds: [String], call: LoomCall) {
        let selectedSet = Set(selectedIds)
        let current: [Value] = selectedCountries.filter { selectedSet.contains($0.id) }.map { country in
            .record([
                "id": .string(country.id),
                "name": .string(country.name),
                "localizedName": country.localizedName.map(Value.string) ?? .null,
                "hidden": .bool(country.hidden),
                "countryCodes": .list(country.countryCodes.map { code in
                    .record([
                        "code": .string(code.code),
                        "patterns": .list(code.patterns.map(Value.string)),
                        "prefixes": .list(code.prefixes.map(Value.string)),
                    ])
                }),
            ])
        }
        LoomScreens.open("app.country_picker", context: context, state: [
            "selected": .list(current),
            "limit": .int(10),
        ], presentation: .modal, onResult: { [weak self] result in
            let picked: [Country] = (result.asList ?? []).compactMap { value in
                guard case let .record(fields) = value,
                      let id = fields["id"]?.asString,
                      let name = fields["name"]?.asString,
                      let codes = fields["countryCodes"]?.asList,
                      case let .bool(hidden) = fields["hidden"] else { return nil }
                let countryCodes = codes.compactMap { value -> Country.CountryCode? in
                    guard case let .record(fields) = value,
                          let code = fields["code"]?.asString,
                          let prefixes = fields["prefixes"]?.asList,
                          let patterns = fields["patterns"]?.asList else { return nil }
                    return Country.CountryCode(code: code, prefixes: prefixes.compactMap(\.asString), patterns: patterns.compactMap(\.asString))
                }
                return Country(id: id, name: name, localizedName: fields["localizedName"]?.asString, countryCodes: countryCodes, hidden: hidden)
            }
            self?.selectedCountries = picked
            let list: [Value] = picked.map { .record(["id": .string($0.id), "name": .string($0.name)]) }
            call.send(event, [.list(list)])
        })
    }

    func quizTooltip(optionIds: [String], text: String, call: LoomCall) {
        guard let view = call.origin as? LoomView else { return }
        for optionId in optionIds {
            guard let row = view.element(id: "inputRow.\(optionId)") else { return }
            let frame = view.rect(of: row)
            var visibleFrame = frame.intersection(view.visibleRect)
            var ancestor = row.layoutParent
            while let parent = ancestor {
                if parent.kind.isScroll {
                    visibleFrame = visibleFrame.intersection(view.rect(of: parent))
                }
                ancestor = parent.layoutParent
            }
            guard !visibleFrame.isEmpty else { return }
            guard visibleFrame.height == frame.height else { continue }
            delay(0.2, closure: { [weak view] in
                guard let view, let button = view.element(id: "quiz.\(optionId)") else { return }
                LoomPlainTooltip.present(for: view, text: text, rect: view.rect(of: button))
            })
            return
        }
    }

    func attachOrigin(_ origin: AnyObject?) {
        if let view = origin as? LoomView {
            loomView = view
        }
    }

    func focusedOption(ids: [String]) -> String {
        guard let view = loomView,
              let responder = view.window?.firstResponder as? NSView,
              responder.isDescendant(of: view) else {
            return ""
        }
        let responderRect = view.convert(responder.bounds, from: responder)
        for id in ids {
            guard let element = view.element(id: id) else { continue }
            if view.rect(of: element).insetBy(dx: -8, dy: -8).intersects(responderRect) {
                return id
            }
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

    private func sendPollNow(_ state: NewPollState, event: String, call: LoomCall) {
        let prepared = state.forSending(isPremium: context.isPremium)
        chatInteraction.sendPollMedias([prepared.media(accountPeerId: context.peerId)], prepared.descriptionState.textInputState(), false, nil, false, nil, false, nil, false)
        call.send(event, [])
    }

    func send(event: String, draft: Value, call: LoomCall) {
        let state = buildState(from: draft).forSending(isPremium: context.isPremium)
        guard state.isEnabled && !state.shouldShowTooltipForQuiz else { return }
        if agentPending != nil {
            cancelRewrite()
            sendPollNow(state, event: event, call: call)
            return
        }
        guard let payload = state.agentPayload,
              let encoded = payload.encoded,
              let signal = PollResultsHooks.shared.agentRewrite?(chatInteraction.pollPeerId, encoded) else {
            sendPollNow(state, event: event, call: call)
            return
        }
        agentToken += 1
        let token = agentToken
        let disposable = MetaDisposable()
        let view = call.origin as? LoomView
        var finish: (() -> Void)?
        if let view, let host = view.layer, let card = view.element(id: "questionCard") {
            let rect = view.rect(of: card)
            if rect.width > 0, view.bounds.contains(rect) {
                finish = PollResultsHooks.shared.agentGlow?(host, rect, 10)
            }
        }
        agentPending = (token, disposable, finish)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak view] text in
            guard let self, let pending = self.agentPending, pending.token == token else { return }
            self.agentPending = nil
            pending.finish?()
            let latestState: NewPollState
            if let view, let current = self.buildState(fromRuntime: view.runtime) {
                latestState = current.forSending(isPremium: self.context.isPremium)
            } else {
                latestState = state
            }
            guard latestState.agentPayload == payload, latestState.isEnabled, !latestState.shouldShowTooltipForQuiz, self.uploadingSlots.isEmpty else {
                return
            }
            if text != encoded, let rewritten = payload.decode(text) {
                self.sendPollNow(latestState.withAgentPayload(rewritten), event: event, call: call)
            } else {
                self.sendPollNow(latestState, event: event, call: call)
            }
        }))
    }

    func addOption(option value: Value) {
        guard case let .addOption(messageId, existingOptions) = source,
              case let .record(fields) = value else { return }
        let id = fields["id"]?.asString ?? ""
        let text = fields["text"]?.asString ?? ""
        let inputState = richTextInputState(text, fields["entities"])
        let pollOption = NewPollOption(identifier: id, textState: inputState.textInputState(), selected: false, media: mediaBySlot[id])
        var state = NewPollState(options: [pollOption], random: 0, mode: .normal(anonymous: true), isQuiz: nil, quizExplanation: NSAttributedString(), textState: .init())
        state.isAddOption = true
        guard let result = state.addedOption(existingOptionCount: existingOptions.count, accountPeerId: context.peerId, timestamp: context.timestamp, isPremium: context.isPremium) else {
            return
        }
        chatInteraction.appendPollOption(messageId, result)
    }

    private func buildState(fromRuntime runtime: LoomRuntime) -> NewPollState? {
        guard let question = runtime.value(of: "question"),
              let options = runtime.value(of: "options") else { return nil }
        var fields: [String: Value] = [:]
        fields["question"] = question
        fields["questionEntities"] = runtime.value(of: "questionEntities") ?? .list([])
        fields["description"] = runtime.value(of: "description") ?? .string("")
        fields["descriptionEntities"] = runtime.value(of: "descriptionEntities") ?? .list([])
        fields["options"] = options
        fields["mode"] = runtime.value(of: "mode") ?? .string("normal")
        fields["isAnonymous"] = runtime.value(of: "isAnonymous") ?? .bool(true)
        fields["explanation"] = runtime.value(of: "explanation") ?? .string("")
        fields["explanationEntities"] = runtime.value(of: "explanationEntities") ?? .list([])
        fields["allowAddingOptions"] = runtime.value(of: "allowAddingOptions") ?? .bool(false)
        fields["allowRevoting"] = runtime.value(of: "allowRevoting") ?? .bool(false)
        fields["shuffleOptions"] = runtime.value(of: "shuffleOptions") ?? .bool(false)
        fields["limitDuration"] = runtime.value(of: "limitDuration") ?? .bool(false)
        fields["deadlineTimeout"] = runtime.value(of: "deadlineTimeout") ?? .null
        fields["deadlineDate"] = runtime.value(of: "deadlineDate") ?? .null
        fields["hideResults"] = runtime.value(of: "hideResults") ?? .bool(false)
        fields["restrictToSubscribers"] = runtime.value(of: "restrictToSubscribers") ?? .bool(false)
        fields["limitByCountry"] = runtime.value(of: "limitByCountry") ?? .bool(false)
        fields["countries"] = runtime.value(of: "countries") ?? .list([])
        return buildState(from: .record(fields))
    }

    private func buildState(from draft: Value) -> NewPollState {
        guard case let .record(fields) = draft else {
            return NewPollState(options: [], random: 0, mode: .normal(anonymous: true), isQuiz: isQuiz, quizExplanation: NSAttributedString(), textState: .init())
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

        let deadlineTimeout = fields["deadlineTimeout"]?.asInt.map { Int32($0) }
        let deadlineDate = fields["deadlineDate"]?.asDouble.map { Date(timeIntervalSince1970: $0) }
        let countryIds = Set((fields["countries"]?.asList ?? []).compactMap { item -> String? in
            if case let .record(cf) = item { return cf["id"]?.asString }
            return item.asString
        })
        let countries: [Country] = countryIds.isEmpty ? [] : selectedCountries.filter { countryIds.contains($0.id) }
        let resolvedCountries: [Country]
        if countries.count == countryIds.count {
            resolvedCountries = countries
        } else {
            resolvedCountries = (fields["countries"]?.asList ?? []).compactMap { item in
                guard case let .record(cf) = item, let id = cf["id"]?.asString else { return nil }
                if let existing = selectedCountries.first(where: { $0.id == id }) { return existing }
                return Country(id: id, name: cf["name"]?.asString ?? id, localizedName: nil, countryCodes: [], hidden: false)
            }
        }

        return NewPollState(
            options: options,
            random: 0,
            mode: mode,
            isQuiz: isQuiz,
            quizExplanation: explanationInput.attributedString(),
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
            uploadingMedia: uploadingSlots,
            restrictToSubscribers: fields["restrictToSubscribers"]?.isTruthy ?? false,
            limitByCountry: fields["limitByCountry"]?.isTruthy ?? false,
            countries: resolvedCountries
        )
    }

    private func richTextInputState(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let length = text.utf16.count
        let items = entities?.asList ?? []
        let attributes: [ChatTextInputAttribute] = items.compactMap { value in
            guard case let .record(fields) = value,
                  let type = fields["type"]?.asString,
                  let offset = fields["offset"]?.asInt,
                  let len = fields["length"]?.asInt,
                  offset >= 0, len > 0, offset + len <= length else {
                return nil
            }
            let range = offset ..< (offset + len)
            switch type {
            case "bold": return .bold(range)
            case "italic": return .italic(range)
            case "strikethrough": return .strikethrough(range)
            case "underline": return .underline(range)
            case "spoiler": return .spoiler(range)
            case "code", "monospace": return .code(range)
            case "pre": return .pre(range, fields["language"]?.asString)
            case "mention": return fields["peer"]?.asString.flatMap(Int64.init).map { .uid(range, $0) }
            case "url": return fields["url"]?.asString.map { .url(range, $0) }
            case "customEmoji":
                guard let fileId = fields["fileId"]?.asString.flatMap(Int64.init) else { return nil }
                return .animated(range, fields["text"]?.asString ?? "", fileId, customEmojiFiles[fileId], nil)
            case "quote": return .quote(range, fields["collapsed"]?.isTruthy ?? false)
            case "date": return fields["date"]?.asInt.flatMap(Int32.init(exactly:)).map { .date(range, $0) }
            default: return nil
            }
        }
        return ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: attributes)
    }

    private static func generateLocationThumbnail(latitude: Double, longitude: Double, completion: @escaping (CGImage?) -> Void) {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2DMake(latitude, longitude), span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
        options.size = NSMakeSize(48, 48)
        options.showsPointsOfInterest = false
        let snapshotter = MKMapSnapshotter(options: options)
        snapshotter.start(with: .global()) { result, _ in
            DispatchQueue.main.async {
                guard let snapshot = result?.image else {
                    completion(nil)
                    return
                }
                let thumb = generateImage(NSMakeSize(24, 24), contextGenerator: { thumbSize, ctx in
                    ctx.clear(CGRect(origin: .zero, size: thumbSize))
                    ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: thumbSize), cornerWidth: 4, cornerHeight: 4, transform: nil))
                    ctx.clip()
                    if let cgImage = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        ctx.draw(cgImage, in: CGRect(origin: .zero, size: thumbSize))
                    }
                    let pin = TelegramThemeHooks.shared.image(.iconLocationPin).precomposed(theme.colors.underSelectedColor)
                    let pinBg: CGFloat = 10
                    let pinBgRect = CGRect(x: (thumbSize.width - pinBg) / 2, y: (thumbSize.height - pinBg) / 2, width: pinBg, height: pinBg)
                    ctx.setFillColor(theme.colors.accent.cgColor)
                    ctx.fillEllipse(in: pinBgRect)
                    let scale: CGFloat = 0.35
                    let pinSize = NSMakeSize(pin.backingSize.width * scale, pin.backingSize.height * scale)
                    let pinRect = CGRect(x: (thumbSize.width - pinSize.width) / 2, y: (thumbSize.height - pinSize.height) / 2, width: pinSize.width, height: pinSize.height)
                    ctx.draw(pin, in: pinRect)
                })
                completion(thumb)
            }
        }
    }
}

enum NewPollLoomLibrary {
    static func make(chatInteraction: any NewPollChatInteraction, isQuiz: Bool?, source: NewPollSource) -> NewPollScreenConfig {
        let context = chatInteraction.pollContext
        let session = NewPollSession(chatInteraction: chatInteraction, isQuiz: isQuiz, source: source)

        let isAddOption: Bool
        let existingOptions: [String]
        switch source {
        case .new:
            isAddOption = false
            existingOptions = []
        case let .addOption(_, existing):
            isAddOption = true
            existingOptions = existing
        }

        let canBePublic: Bool
        let isChannel: Bool
        if let peer = chatInteraction.pollMainPeer {
            canBePublic = !peer.isChannel
            isChannel = peer.isChannel
        } else {
            canBePublic = true
            isChannel = false
        }

        let optionsLimit = Int(context.appConfiguration.getGeneralValue("poll_answers_max", orElse: 10))
        let hideMultiple = isQuiz == true
        let hideQuiz = isQuiz != nil
        let initialMode = isQuiz == true ? "quiz" : "normal"
        let titleKey = isAddOption ? "NewPoll.AddOptionTitle" : (isQuiz == true ? "NewPoll.Title.Quiz" : "NewPoll.Title")
        let buttonTitleKey = isAddOption ? "NewPoll.Add" : "Modal.Send"

        let initialOptions: [Value]
        let nextOptionId: Int
        if isAddOption {
            initialOptions = [.record(["id": .string("opt_1"), "text": .string(""), "entities": .list([]), "selected": .bool(false)])]
            nextOptionId = 2
        } else {
            initialOptions = [
                .record(["id": .string("opt_1"), "text": .string(""), "entities": .list([]), "selected": .bool(false)]),
                .record(["id": .string("opt_2"), "text": .string(""), "entities": .list([]), "selected": .bool(false)]),
            ]
            nextOptionId = 3
        }

        let state: [String: Value] = [
            "isAddOption": .bool(isAddOption),
            "existingOptions": .list(existingOptions.map { .string($0) }),
            "canBePublic": .bool(canBePublic),
            "isChannel": .bool(isChannel),
            "hideMultiple": .bool(hideMultiple),
            "hideQuiz": .bool(hideQuiz),
            "optionsLimit": .int(optionsLimit),
            "isPremium": .bool(context.isPremium),
            "titleKey": .string(titleKey),
            "button": .record(["title": .string(buttonTitleKey), "enabled": .bool(false)]),
            "options": .list(initialOptions),
            "nextOptionId": .int(nextOptionId),
            "mode": .string(initialMode),
        ]

        let meta: [String: Value] = [
            "analytics": .string(isAddOption ? "chat.poll_add_option" : "chat.poll_create"),
        ]

        let libraries = LoomLibraries([LoomTelegramLibraries.newPoll])
        libraries.implementSource("newPoll.attachments") { _, call, update in
            session.attachOrigin(call.origin)
            return session.subscribeAttachments(update)
        }
        registerTextFilter(in: libraries)
        libraries.implement("newPoll.formatDeadline") { args in
            guard let seconds = args.first?.asDouble else { return .string("") }
            let formatter = DateFormatter()
            formatter.dateFormat = L.newPoll.dateFormat
            return .string(formatter.string(from: Date(timeIntervalSince1970: seconds)))
        }
        libraries.implementAction("newPoll.pickMedia") { args, call in
            guard args.count >= 3 else { return }
            session.pickMedia(slot: args[0].text, kind: args[1].text, anchorId: args[2].text, call: call)
        }
        libraries.implementAction("newPoll.removeMedia") { args, _ in
            guard let slot = args.first?.text else { return }
            session.removeMedia(slot: slot)
        }
        libraries.implementAction("newPoll.pickEmoji") { args, call in
            guard args.count >= 3 else { return }
            session.pickEmoji(event: args[0].text, field: args[1].text, anchorId: args[2].text, call: call)
        }
        libraries.implementAction("newPoll.pickCountries") { args, call in
            guard args.count >= 2 else { return }
            let ids = (args[1].asList ?? []).map { $0.text }
            session.pickCountries(event: args[0].text, selectedIds: ids, call: call)
        }
        libraries.implementAction("newPoll.quizTooltip") { args, call in
            guard args.count >= 2 else { return }
            let optionIds = (args[0].asList ?? []).map(\.text)
            session.quizTooltip(optionIds: optionIds, text: args[1].text, call: call)
        }
        libraries.implement("newPoll.focusedOption") { args in
            let ids = (args.first?.asList ?? []).map { $0.text }
            return .string(session.focusedOption(ids: ids))
        }
        libraries.implementAction("newPoll.send") { args, call in
            guard args.count >= 2 else { return }
            session.send(event: args[0].text, draft: args[1], call: call)
        }
        libraries.implementAction("newPoll.addOption") { args, _ in
            guard let option = args.first else { return }
            session.addOption(option: option)
        }
        libraries.implementAction("newPoll.cancelRewrite") { _, _ in
            session.cancelRewrite()
        }

        return NewPollScreenConfig(state: state, libraries: libraries, images: session.images, meta: meta)
    }

    static func registerTextFilter(in libraries: LoomLibraries) {
        libraries.implement("newPoll.filterText") { args in
            guard args.count >= 2 else { return .record(["text": .string(""), "entities": .list([])]) }
            let kind = args[0].text
            let raw = args[1].text
            let entities = args.count > 2 ? args[2] : .list([])
            return filterText(kind: kind, text: raw, entities: entities)
        }
    }

    static func filterText(kind: String, text: String, entities: Value) -> Value {
        let units = Array(text.utf16)
        var keep = [Bool](repeating: true, count: units.count)
        var changed = false

        if kind == "singleLine" {
            for i in units.indices {
                let u = units[i]
                if u == 0x000A || u == 0x000D || u == 0x2028 || u == 0x2029 || u == 0x0085 || u == 0x000B || u == 0x000C {
                    keep[i] = false
                    changed = true
                }
            }
        } else if kind == "task" {
            let content = CharacterSet.newlines.inverted
            if let first = text.rangeOfCharacter(from: content),
               let last = text.rangeOfCharacter(from: content, options: .backwards) {
                let range = NSRange(first.lowerBound ..< last.upperBound, in: text)
                for i in units.indices where !NSLocationInRange(i, range) {
                    keep[i] = false
                    changed = true
                }
            } else {
                keep = [Bool](repeating: false, count: units.count)
                changed = !units.isEmpty
            }
        } else if kind == "question" {
            var seenNonNewline = false
            var consecutiveNewlines = 0
            for i in units.indices {
                if units[i] == 0x000A {
                    if !seenNonNewline {
                        keep[i] = false
                        changed = true
                    } else {
                        consecutiveNewlines += 1
                        if consecutiveNewlines > 2 {
                            keep[i] = false
                            changed = true
                        }
                    }
                } else {
                    seenNonNewline = true
                    consecutiveNewlines = 0
                }
            }
        }

        guard changed else {
            return .record(["text": .string(text), "entities": entities])
        }

        var prefix = [Int](repeating: 0, count: units.count + 1)
        var filteredUnits: [UInt16] = []
        filteredUnits.reserveCapacity(units.count)
        for i in units.indices {
            if keep[i] {
                filteredUnits.append(units[i])
            }
            prefix[i + 1] = filteredUnits.count
        }

        let filteredString = String(utf16CodeUnits: filteredUnits, count: filteredUnits.count)
        let remappedEntities: [Value] = (entities.asList ?? []).compactMap { item in
            guard case var .record(fields) = item,
                  let offset = fields["offset"]?.asInt,
                  let length = fields["length"]?.asInt,
                  offset >= 0, length > 0 else { return nil }
            let start = min(offset, units.count)
            let end = min(offset + length, units.count)
            let newStart = prefix[start]
            let newEnd = prefix[end]
            guard newEnd > newStart else { return nil }
            fields["offset"] = .int(newStart)
            fields["length"] = .int(newEnd - newStart)
            return .record(fields)
        }
        return .record(["text": .string(filteredString), "entities": .list(remappedEntities)])
    }
}
