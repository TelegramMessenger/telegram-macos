import InAppSettings
import LoomUI
import AppAnalytics
import Foundation; import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMedia
import FeatureNavigation
import InputDataUI
import ChatModeTypes
import LoomCore
import LoomTelegram

private let stickerPackDefaultEmoji = "🫥"

private enum StickerCreationPresentation {
    private static let document = try? LoomScreenSource.bundled(id: "stickers.create.destination", bundle: .module).bundledDocument()

    private final class Language: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ arguments: [Value]) -> String? {
            translate(key: key, arguments.map(\.text))
        }
    }

    static func resolve(_ handler: String, _ arguments: [Value]) -> Value? {
        guard let document else { return nil }
        let runtime = LoomRuntime(document: document, environment: Language(), trust: .app)
        guard runtime.handle(handler, arguments) else { return nil }
        return runtime.value(of: "output")
    }

    static func feedback(_ result: String, title: String = "", context: any AccountContextProtocol, analyticsContext: AnalyticsContext, close: (() -> Void)? = nil) {
        let limit = Int(context.premiumLimits.stickers_faved_limit_premium)
        guard case let .record(notice)? = resolve("feedback", [.string(result), .string(title), .int(limit)]),
              let text = notice["text"]?.asString else { return }
        if notice["close"]?.isTruthy == true { close?() }
        let openPremium: ((String) -> Void)? = notice["premium"]?.isTruthy == true ? { _ in
            FeatureNavigationAppActions.showPremiumLimitObserved(context, .faveStickers, analyticsContext: analyticsContext)
        } : nil
        LoomAppUI.toast(text, title: notice["title"]?.asString, for: context.window, callback: openPremium)
    }
}

private func tempStickerResource(_ image: EntertainmentStickerImage) -> LocalFileReferenceMediaResource {
    LocalFileReferenceMediaResource(localFilePath: image.url.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true)
}

func importSticker(_ image: EntertainmentStickerImage, emojis: [String] = []) -> ImportSticker {
    ImportSticker(resource: .standalone(resource: tempStickerResource(image)), emojis: emojis.isEmpty ? [stickerPackDefaultEmoji] : emojis, dimensions: image.dimensions, duration: nil, mimeType: "image/webp", keywords: "")
}

func importSticker(existing file: TelegramMediaFile) -> ImportSticker {
    let reference: FileMediaReference
    if let stickerReference = file.stickerReference {
        reference = .stickerPack(stickerPack: stickerReference, media: file)
    } else {
        reference = .standalone(media: file)
    }
    let emoji = file.stickerText.flatMap { $0.isEmpty ? nil : $0 } ?? stickerPackDefaultEmoji
    return ImportSticker(resource: reference.resourceReference(file.resource), emojis: [emoji], dimensions: file.dimensions ?? PixelDimensions(width: 512, height: 512), duration: file.isVideoSticker ? file.videoDuration : nil, mimeType: file.mimeType, keywords: "")
}

private func stickerFile(_ resource: TelegramMediaResource, image: EntertainmentStickerImage) -> TelegramMediaFile {
    let fileId: MediaId
    if let resource = resource as? CloudDocumentMediaResource {
        fileId = MediaId(namespace: Namespaces.Media.CloudFile, id: resource.fileId)
    } else {
        fileId = MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max))
    }
    return TelegramMediaFile(fileId: fileId, partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.FileName(fileName: "sticker.webp"), .Sticker(displayText: stickerPackDefaultEmoji, packReference: nil, maskData: nil), .ImageSize(size: image.dimensions)], alternativeRepresentations: [])
}

private func uploadedStickerFile(context: any AccountContextProtocol, image: EntertainmentStickerImage) -> Signal<TelegramMediaFile?, NoError> {
    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
    |> castError(UploadStickerError.self)
    |> mapToSignal { peer -> Signal<UploadStickerStatus, UploadStickerError> in
        guard let peer = peer else {
            return .fail(.generic)
        }
        return context.engine.stickers.uploadSticker(peer: peer, resource: EngineMediaResource(tempStickerResource(image)), thumbnail: nil, alt: stickerPackDefaultEmoji, dimensions: image.dimensions, duration: nil, mimeType: "image/webp")
    }
    |> map { status -> TelegramMediaFile? in
        if case let .complete(resource, _) = status, let resource = resource._asResource() as? TelegramMediaResource {
            return stickerFile(resource, image: image)
        }
        return nil
    }
    |> filter { $0 != nil }
    |> take(1)
    |> `catch` { _ -> Signal<TelegramMediaFile?, NoError> in
        return .single(nil)
    }
}

func showAddedToStickerPack(context: any AccountContextProtocol, info: StickerPackCollectionInfo, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    let controller = stickerSetScreen(context: context, [.stickers(.id(id: info.id.id, accessHash: info.accessHash))], analyticsContext: analyticsContext)
    guard let controller else { return }
    controller.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    LoomScreens.present(controller, for: context.window)
    StickerCreationPresentation.feedback("packAdded", title: info.title, context: context, analyticsContext: analyticsContext)
}

private final class StickerWriteGate {
    private(set) var isBusy = false

    func pass<T, E>(_ signal: Signal<T, E>) -> Signal<T, E>? {
        guard !isBusy else { return nil }
        isBusy = true
        return signal |> afterDisposed { [weak self] in
            Queue.mainQueue().justDispatch { self?.isBusy = false }
        }
    }
}

private func startStickerWrite<T, E>(
    analyticsContext: AnalyticsContext,
    journey: AnalyticsStickerJourney?,
    signal: Signal<T, E>,
    present: (Signal<T, E>) -> Signal<T, E>,
    next: @escaping (T, AnalyticsStickerSubmission?) -> Void,
    error: ((E, AnalyticsStickerSubmission?) -> Void)? = nil,
    completed: (() -> Void)? = nil
) -> Disposable {
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = journey?.beginSubmission()
    return analyticsContext.preservingPresentation(present(signal |> deliverOnMainQueue)).start(
        next: { next($0, submission) },
        error: { error?($0, submission) },
        completed: {
            submission?.end()
            completed?()
        }
    )
}

private func addStickerToFavorites(context: any AccountContextProtocol, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, gate: StickerWriteGate, done: @escaping () -> Void) {
    let upload = uploadedStickerFile(context: context, image: image)
    |> mapToSignal { file -> Signal<SavedStickerUpdateResult?, NoError> in
        guard let file else { return .single(nil) }
        return context.engine.stickers.saveStickerWithResult(file: file) |> map(Optional.init) |> `catch` { _ in .single(nil) }
    }
    guard let signal = gate.pass(upload) else { return }
    _ = startStickerWrite(analyticsContext: analyticsContext, journey: journey, signal: signal, present: { pendingToast($0, for: context.window) }, next: { result, submission in
        if let result { submission?.complete { result.locallyApplied ? .accepted : nil } }
        let outcome: String
        switch result?.result {
        case .some(.generic):
            outcome = "favoriteAdded"
        case .some(.limitExceeded):
            outcome = "favoriteLimit"
        case .none:
            submission?.complete { .retryableFailure(.requestFailed) }
            outcome = "failed"
        }
        StickerCreationPresentation.feedback(outcome, context: context, analyticsContext: analyticsContext, close: done)
    })
}

private func createStickerPack(context: any AccountContextProtocol, title: String, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?) -> Signal<StickerPackCollectionInfo?, NoError> {
    let signal = context.engine.stickers.createStickerSet(title: title, shortName: "", stickers: [importSticker(image)], thumbnail: nil, type: .stickers(content: .image), software: nil)
    |> map { status -> StickerPackCollectionInfo? in
        if case let .complete(info, _) = status { return info }
        return nil
    }
    |> filter { $0 != nil } |> take(1) |> `catch` { _ -> Signal<StickerPackCollectionInfo?, NoError> in .single(nil) }
    return Signal { subscriber in
        return startStickerWrite(analyticsContext: analyticsContext, journey: journey, signal: signal, present: { $0 }, next: { info, submission in
            submission?.complete { info != nil ? .accepted : .retryableFailure(.requestFailed) }
            subscriber.putNext(info)
            subscriber.putCompletion()
        }, completed: {
            subscriber.putCompletion()
        })
    }
}

private func addStickerToPack(context: any AccountContextProtocol, info: StickerPackCollectionInfo, image: EntertainmentStickerImage, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, gate: StickerWriteGate, done: @escaping () -> Void) {
    guard let signal = gate.pass(context.engine.stickers.addStickerToStickerSet(packReference: .id(id: info.id.id, accessHash: info.accessHash), sticker: importSticker(image))) else { return }
    _ = startStickerWrite(analyticsContext: analyticsContext, journey: journey, signal: signal, present: { pendingToast($0, for: context.window) }, next: { accepted, submission in
        submission?.complete { accepted ? .accepted : .retryableFailure(.requestFailed) }
    }, error: { _, submission in
        submission?.complete { .retryableFailure(.requestFailed) }
        StickerCreationPresentation.feedback("failed", context: context, analyticsContext: analyticsContext)
    }, completed: {
        done()
        showAddedToStickerPack(context: context, info: info, analyticsContext: analyticsContext)
    })
}

func presentCreateSticker(context: any AccountContextProtocol, chatInteraction: (any ChatInteractionProtocol)?, analyticsContext: AnalyticsContext) {
    let journey = AnalyticsStickerJourney(context: analyticsContext, entry: .composerCreate, source: .chatInputStickers)
    let myPacks = Atomic<[StickerPackCollectionInfo]>(value: [])
    let gate = StickerWriteGate()
    _ = context.engine.stickers.getMyStickerSets().start(next: { sets in
        _ = myPacks.swap(sets.map { $0.0 })
    })

    EntertainmentAppActions.makeStickerImageObserved(context, context.window, analyticsContext: analyticsContext, journey: journey, doneMenu: { image, close in
        let available = myPacks.with { $0 }
        let sets: [Value] = available.enumerated().map { index, info in
            .record([
                "index": .int(index), "title": .string(info.title),
                "cloudStickers": .bool(info.id.namespace == Namespaces.ItemCollection.CloudStickerPacks),
                "emoji": .bool(info.flags.contains(.isEmoji)),
            ])
        }
        let hasChat = Value.bool(chatInteraction != nil)
        let menu: Value = .record(["chat": hasChat, "packs": .list(sets)])
        return LoomMenuHost.items("sticker.create.menu", bundle: .module, data: menu) { id in
            guard case let .record(row) = id, let action = row["action"]?.asString else { return }
            let info = row["index"]?.asInt.flatMap { available.indices.contains($0) ? available[$0] : nil }
            let count = info.map { Value.int(Int($0.count)) } ?? .null
            let destination = StickerCreationPresentation.resolve("choose", [
                .string(action), hasChat, .bool(gate.isBusy), count,
            ])?.asString
            switch destination {
            case "send":
                guard let chatInteraction else { return }
                journey.chooseDestination(.send)
                let request = journey.prepareSend()
                let presentation = analyticsContext.beginPresentation()
                defer { withExtendedLifetime(presentation) {} }
                close()
                EntertainmentUIHooks.shared.sendCreatedStickerObserved(chatInteraction, file: stickerFile(tempStickerResource(image), image: image), analyticsContext: analyticsContext, request: request)
            case "favorites":
                journey.chooseDestination(.favorites)
                addStickerToFavorites(context: context, image: image, analyticsContext: analyticsContext, journey: journey, gate: gate, done: close)
            case "newPack":
                guard let title = row["title"]?.asString else { return }
                journey.chooseDestination(.newPack)
                var created: StickerPackCollectionInfo?
                let submit: (String) -> Signal<Bool, NoError> = { title in
                    createStickerPack(context: context, title: title, image: image, analyticsContext: analyticsContext, journey: journey)
                    |> map { info -> Bool in
                        created = info
                        return info != nil
                    }
                }
                LoomScreens.present("stickers.packtitle", context: context, state: ["name": "", "renaming": false],
                                    native: ["title": title, "analyticsContext": analyticsContext, "prompt": StickerTitlePrompt(analyticsContext, journey, submit: submit)], onResult: { result in
                    guard result.asString != nil, let info = created else { return }
                    close()
                    showAddedToStickerPack(context: context, info: info, analyticsContext: analyticsContext)
                })
            case "fullPack", "existingPack":
                guard let info else { return }
                journey.chooseDestination(.existingPack)
                if destination == "fullPack" {
                    journey.blocked(.packLimit)
                    StickerCreationPresentation.feedback("fullPack", context: context, analyticsContext: analyticsContext)
                } else {
                    addStickerToPack(context: context, info: info, image: image, analyticsContext: analyticsContext, journey: journey, gate: gate, done: close)
                }
            default:
                break
            }
        }
    }, completion: { _ in })
}

func showExistingStickerPicker(context: any AccountContextProtocol, control: LoomPresentationHost, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, picked: @escaping (TelegramMediaFile) -> Void) {
    guard let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, context.peerId) else { return }
    let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
    let chat = StickersPanelChat()
    chat.update(interactions: interactions, chatInteraction: chatInteraction)
    guard let controller = (LoomScreens.controller("entertainment.stickers", context: context, state: ["mode": "intro"], native: ["chat": chat]) as? LoomScreenController) else { return }
    let presentation = analyticsContext.beginPresentation()
    controller.analyticsContext = analyticsContext
    controller.onDeinit = {
        journey?.endInteraction()
        presentation.end()
    }
    interactions.sendSticker = { [weak controller] file, _, _, _ in
        _ = chatInteraction
        journey?.existingStickerSelected()
        picked(file)
        controller?.closePopover()
    }
    LoomPopovers.show(controller, for: control, edge: .maxY, isStatic: true)
}

public func stickerSetScreen(context: any AccountContextProtocol, _ sources: [StickerPackPreviewSource], peerId: PeerId? = nil, analyticsContext: AnalyticsContext? = nil, state: [String: Value] = [:], onResult: ((Value) -> Void)? = nil) -> LoomScreenModal? {
    LoomScreens.modal("stickers.set", context: context, state: state, native: ["set": StickerSetMedia(context, peerId, sources, analyticsContext)], onResult: onResult)
}

public final class StickerSetMedia: LoomScreenLibrary {
    public typealias Upload = Signal<Bool, Void>
    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let origin: AnalyticsContext
    private let references: [StickerPackReference]
    let emoji: Bool
    private let uploads = DisposableSet()
    private var media: [String: TelegramMediaFile] = [:]

    init(_ context: any AccountContextProtocol, _ peer: PeerId?, _ sets: [StickerPackPreviewSource], _ inherited: AnalyticsContext?) {
        self.context = context
        peerId = peer ?? context.peerId
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        references = sets.map(\.reference)
        if case .emoji = sets.first { emoji = true } else { emoji = false }
    }

    deinit { uploads.dispose() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["emoji"] = .bool(emoji)
        screen.state["linkPrefix"] = .string(context.meUrlPrefix)
        screen.libraries = LoomTelegramLibraries.mediaPicker(peek: { [weak self] in self?.peek($0) }, commit: { [weak self] in self?.commit($0, $1, $2, $3, $4) == true })
        screen.layers = { [weak self] in self?.layer($0) }
    }

    private var chat: (any ChatInteractionProtocol)? { AppActions.perform(.entertainmentCurrentChatInteraction, context) ?? nil }

    public var binding: ([StickerPackReference], Bool, () -> (Bool, Int64?, Bool), ([String: TelegramMediaFile]) -> Void, () -> AnyObject,
                         (LoomCall, String, @escaping (String) -> Upload) -> Void,
                         (LoomCall, String, [String], @escaping (ImportSticker) -> Upload) -> Void) {
        (references, emoji, {
            let chat = self.chat
            return (chat != nil, chat?.presentationSendPaidMessageStars?.value, chat?.presentationIsNormalState ?? false)
        }, { self.media = $0 }, { self.origin.beginPresentation() }, rename, pick)
    }

    private func analytics() -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin)
    }

    func layer(_ element: Element) -> LoomHostedLayer? {
        guard let file = media[element.style.image] else { return nil }
        let options: LoomRecord
        if case let .record(fields) = element.style.playback { options = fields } else { options = [:] }
        let lite = options["liteMode"]?.asString.flatMap(LiteModeKey.init(rawValue:)).map { context.isLite($0) } == true
        return StickerPackPreviewMedia(account: context.account, file: file, playPolicy: lite ? .framesCount(1) : .loop,
                                       fetchMode: options["fetchWhileVisible"]?.isTruthy == true ? .whileVisible : .always)
    }

    func peek(_ call: LoomCall) {
        guard let view = call.origin as? LoomView, let window = view.hostWindow else { return }
        startModalPreviewHandle(PickerPressPreview(view: view, picker: .pack) { [weak self] in self?.media[$0] }, window: window, context: context)
    }

    func commit(_ id: String, _ kind: String, _ silent: Bool, _ scheduled: Bool, _ call: LoomCall) -> Bool {
        guard kind == (emoji ? "emoji" : "sticker"), id.hasPrefix("packFile:"), let file = media[id], let chat else { return false }
        let analytics = analytics(), presentation = analytics.beginPresentation()
        defer { presentation.end() }
        if emoji {
            EntertainmentUIHooks.shared.appendPackEmojiObserved(chat, file: file, analyticsContext: analytics)
            chat.showEmojiUseTooltip()
        } else if let slowMode = chat.presentationSlowMode, slowMode.hasLocked {
            if let view = call.origin as? LoomView { showSlowModeTimeoutTooltip(slowMode, at: .init(view: view, rect: view.bounds)) }
            return false
        } else {
            EntertainmentUIHooks.shared.sendPackStickerObserved(chat, file: file, silent: silent, scheduled: scheduled, analyticsContext: analytics)
        }
        return true
    }

    private func rename(_ call: LoomCall, _ title: String, submit: @escaping (String) -> Upload) {
        let analytics = analytics(), journey = AnalyticsStickerJourney(context: analytics, entry: .packRename, source: .stickersSet)
        LoomScreens.present("stickers.packtitle", context: context, state: ["renaming": true, "name": .string(title)],
                            native: ["title": L.stickerPack.previewModalControllerEditNameTitle, "analyticsContext": analytics, "prompt": StickerTitlePrompt(analytics, journey)],
                            window: call.ownerScreen?.window ?? context.window, onResult: { result in
            guard let title = result.asString else { return }
            let signal = submit(title), submission = journey.beginSubmission()
            _ = analytics.preservingPresentation(signal).start(next: { applied in submission?.complete { applied ? .accepted : nil } },
                error: { _ in submission?.complete { .terminalFailure(.requestFailed) } }, completed: { submission?.end() })
        })
    }

    private func pick(_ call: LoomCall, _ operation: String, _ emojis: [String], upload: @escaping (ImportSticker) -> Upload) {
        let analytics = analytics(), presentation = analytics.beginPresentation(), uploads = uploads
        defer { presentation.end() }
        let journey = AnalyticsStickerJourney(context: analytics, entry: operation == "existing" ? .packAddExisting : operation == "replace" ? .packReplace : .packAddImage, source: .stickersSet)
        func submit(_ input: ImportSticker) {
            let submission = journey.beginSubmission()
            uploads.add(analytics.preservingPresentation(upload(input)).start(
                next: { accepted in submission?.complete { accepted ? .accepted : .terminalFailure(.requestFailed) } },
                error: { _ in submission?.complete { .terminalFailure(.requestFailed) }; submission?.end() },
                completed: { submission?.end() }))
        }
        if operation == "existing" {
            guard let anchor = (call.origin as? LoomView)?.popoverAnchor(id: "addSticker") else { return }
            showExistingStickerPicker(context: context, control: anchor, analyticsContext: analytics, journey: journey) { submit(importSticker(existing: $0)) }
        } else {
            EntertainmentAppActions.makeStickerImageObserved(context, call.ownerScreen?.window ?? context.window, analyticsContext: analytics, journey: journey, doneMenu: nil) {
                submit(importSticker($0, emojis: emojis))
            }
        }
    }
}

private final class StickerTitlePrompt: LoomScreenLibrary {
    private let journey: AnalyticsStickerJourney
    private let submit: ((String) -> Signal<Bool, NoError>)?
    private let presentation: AnalyticsPresentation
    private var resolved = false

    init(_ analytics: AnalyticsContext, _ journey: AnalyticsStickerJourney, submit: ((String) -> Signal<Bool, NoError>)? = nil) {
        (self.journey, self.submit, presentation) = (journey, submit, analytics.beginPresentation())
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            guard let self, command == "submit", let name = args.first?.asString else { return call.fail("invalid") }
            resolved = true
            journey.nameAccepted()
            guard let submit else { return call.reply(.null) }
            call.complete(submit(name) |> take(1) |> castError(Void.self) |> mapToSignal { accepted -> Signal<Void, Void> in
                accepted ? .single(()) : .fail(())
            })
        }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onEvent = { [weak self] event, _ in
            if event == "titleBlocked" { self?.journey.blocked(.emptyName) }
            if event == "titleCancelled" { self?.resolved = true; self?.journey.cancelNaming() }
        }
    }

    func close() {
        if !resolved { journey.endInteraction() }
        presentation.end()
    }
}
