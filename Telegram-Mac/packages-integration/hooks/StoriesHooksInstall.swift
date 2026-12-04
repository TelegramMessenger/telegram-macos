import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import StoriesUI
import AlertsUI
import AvatarEditorUI
import ImageCanvasUI
import EntertainmentUI
import TelegramContext
import DiceCache
import TelegramTheme
import LocationUI
import CoreLocation
import MapKit
import Localization
import TelegramMediaUtils
import ChatUI
import EmojiReplacements
import InputDataUI
import SelectPeersUI

func installStoriesUIHooks() {
    var hooks = StoriesHooks(generateLiveStreamBadge: { fontSize, outerColor in
        return generateLiveStreamBadge(fontSize: fontSize, outerColor: outerColor)
    }, generateTheme: { palette, cloudTheme, bubbled, fontSize, wallpaper in
        return generateTheme(palette: palette, cloudTheme: cloudTheme, bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper)
    }, findShareModal: { controller in
        return findModal(LoomModalController.self, isAboveTo: controller)
    }, executeInAppLink: { link, afterComplete in
        execute(inapp: link as! inAppLink, afterComplete: afterComplete)
    })
    hooks.loomEnvironment = telegramLoomEnvironment
    hooks.makeStoryCameraInset = { photo, frame, referenceSize in
        EditImageCanvasEntity.cameraInset(photo, frame: frame, referenceSize: referenceSize).map {
            RetainedStoryCanvasEdits(paintings: [], entities: [$0])
        }
    }
    hooks.restoreStoryCanvas = { data in
        let restored = try EditImageCanvasArchive.decode(data)
        return RetainedStoryCanvasEdits(paintings: restored.paintings, entities: restored.entities)
    }
    hooks.reverseGeocodeCityStreet = { latitude, longitude in
        return reverseGeocodeLocation(latitude: latitude, longitude: longitude) |> map { ($0?.city, $0?.street) }
    }
    hooks.configureLocationPinMap = { map, coordinate in
        map.register(LocationPinAnnotationView.self, forAnnotationViewWithReuseIdentifier: LocationPinAnnotationView.reuseIdentifier)
        map.focusVenue(at: coordinate)
    }
    hooks.dequeueLocationPinView = { mapView, annotation in
        return mapView.dequeueReusableAnnotationView(withIdentifier: LocationPinAnnotationView.reuseIdentifier, for: annotation)
    }
    hooks.fixUndefinedEmojies = { text in
        text.fixUndefinedEmojies()
    }
    hooks.selectStoryPrivacyPeers = { window, context, title, presentation, selectedPeerIds in
        let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], customTheme: { .initialize(presentation) })
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior, selectedPeerIds: selectedPeerIds)
    }
    StoriesHooks.install(hooks)
}

func makeStoryCanvasController(context: any AccountContextProtocol, image: CGImage, setup: StoryCanvasSetup, previous: (any StoryCanvasEdits)?, apply: @escaping ((any StoryCanvasEdits)?) -> Void, cancel: @escaping () -> Void) -> ViewController? {
    let previous = previous as? RetainedStoryCanvasEdits
    let referenceSize = CGSize(width: image.width, height: image.height)
    var entities = previous?.entities.map { $0.cameraInsetFitted(to: referenceSize) } ?? []
    if let legacyLink = setup.legacyLink {
        entities.append(EditImageCanvasLink.migrate(url: legacyLink.url, title: legacyLink.title, coordinates: legacyLink.area.coordinates,
            referenceSize: CGSize(width: image.width, height: image.height)))
    }
    var applied = false
    var options = EditImageCanvasOptions(embeddedInStory: true, storyPreviewFrame: setup.previewFrame, alone: true)
    options.pickStoryLocation = { window, previous, completion in
        let coordinate = previous.map { CLLocationCoordinate2D(latitude: $0.venue.latitude, longitude: $0.venue.longitude) } ?? setup.sourceLocation
        guard let picker = LocationModalController(storyContext: context, coordinate: coordinate, selection: { venue, title, country in
            completion(EditImageCanvasLocation(venue: venue, title: title, countryCode: country))
        }) else { return }
        showModal(with: picker, for: window)
    }
    let defaultLimit = EngineConfiguration.UserLimits.defaultValue.maxStoriesLinksCount
    let configuredLimit = context.appConfiguration.data?["stories_area_url_max"] as? Double
    if let configuredLimit, configuredLimit.isFinite, configuredLimit >= 0, configuredLimit <= Double(Int32.max) {
        options.maximumStoryLinks = Int(configuredLimit)
    } else {
        options.maximumStoryLinks = Int(defaultLimit)
    }
    options.pickStoryLink = { window, existing, completion in
        guard existing != nil || context.isPremium else {
            AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, theme, nil))
            return
        }
        if let controller = StoryLinkPickerController(context: context, existing: existing, completion: completion) {
            showModal(with: controller, for: window)
        }
    }
    let reactionLimitKey = "stories_suggested_reactions_limit_" + (context.isPremium ? "premium" : "default")
    let reactionLimit = context.appConfiguration.data?[reactionLimitKey] as? Double
    if let reactionLimit, reactionLimit.isFinite, reactionLimit >= 0, reactionLimit <= Double(Int32.max) {
        options.maximumStoryReactions = Int(reactionLimit)
    } else {
        options.maximumStoryReactions = Int(EngineConfiguration.UserLimits.defaultValue.maxStoriesSuggestedReactions)
    }
    options.loadStoryHeartArtwork = {
        context.engine.stickers.availableReactions() |> take(1)
            |> mapToSignal { available -> Signal<EditImageCanvasReaction?, NoError> in
                guard let heart = available?.reactions.first(where: { $0.value == .builtin("❤") }) else { return .single(nil) }
                return storyReactionArtwork(account: context.account, reaction: heart.value, file: heart.staticIcon._parse(), useFallback: false)
            } |> deliverOnMainQueue
    }
    options.makeStoryReactionPicker = { current, completion in
        return storyReactionPicker(context: context as! AccountContext, current: current, completion: completion)
    }
    options.loadStoryWeather = { storyWeather(context: context) }
    switch setup.tool {
    case .draw: break
    case .text: options.initialTool = .text
    case .stickers: options.initialTool = .stickers
    case .link: options.initialTool = .link
    case let .preview(point): options.initialTool = .storyPreview(point)
    }
    return EditImageCanvasStoryController(image: image, actions: previous?.paintings ?? [], entities: entities,
        context: context, updatedImage: { paintings, entities in
            applied = true
            apply(paintings.isEmpty && entities.isEmpty ? nil : RetainedStoryCanvasEdits(paintings: paintings, entities: entities))
        }, closeHandler: {
            if !applied {
                cancel()
            }
        }, options: options)
}

private final class RetainedStoryCanvasEdits: StoryCameraInsetEdits {
    let paintings: [EditImageDrawTouch]
    let entities: [EditImageCanvasEntity]
    private let edits: EditedImageData

    init(paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity], forPosting: Bool = false) {
        self.paintings = paintings
        self.entities = entities
        self.mediaAreas = entities.compactMap(\.storyMediaArea)
        let rendered = forPosting ? entities.filter { !$0.drawsInStoryViewer } : entities
        self.edits = EditedImageData(originalUrl: FileManager.default.temporaryDirectory, paintings: paintings, entities: rendered)
    }

    func forPosting() -> any StoryCanvasEdits {
        guard entities.contains(where: \.drawsInStoryViewer) else { return self }
        return RetainedStoryCanvasEdits(paintings: paintings, entities: entities, forPosting: true)
    }

    func cameraInset(at point: CGPoint) -> StoryCameraInsetTransform? {
        guard let entity = entities.last(where: { $0.containsStoryPoint(point) }),
              case let .sticker(sticker) = entity.content, sticker.isCameraInset else { return nil }
        let size = entity.referenceSize
        guard size.width > 0, size.height > 0 else { return nil }
        return StoryCameraInsetTransform(id: entity.id,
            center: CGPoint(x: entity.position.x / size.width, y: entity.position.y / size.height),
            widthFraction: sticker.baseSize.width * entity.scale / size.width, rotation: entity.rotation)
    }

    func placingCameraInset(_ transform: StoryCameraInsetTransform) -> any StoryCanvasEdits {
        var entities = self.entities
        guard let index = entities.firstIndex(where: { $0.id == transform.id }),
              case let .sticker(sticker) = entities[index].content, sticker.isCameraInset, sticker.baseSize.width > 0 else { return self }
        let size = entities[index].referenceSize
        entities[index].position = CGPoint(x: transform.center.x * size.width, y: transform.center.y * size.height)
        entities[index].scale = transform.widthFraction * size.width / sticker.baseSize.width
        entities[index].rotation = transform.rotation
        return RetainedStoryCanvasEdits(paintings: paintings, entities: entities)
    }

    var hasAnimation: Bool { edits.hasAnimatedStickers }
    let mediaAreas: [MediaArea]

    func archive() throws -> Data {
        return try EditImageCanvasArchive.encode(paintings: paintings, entities: entities)
    }

    func renderPhoto(_ image: CGImage) -> CGImage {
        return edits.makeImage(image, interface: false)
    }

    func videoOverlay(size: CGSize) -> ((Double) -> CGImage?)? {
        guard let base = generateImage(size, contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
        }, scale: 1) else { return nil }
        if let animated = edits.videoOverlay(base: base) {
            return animated
        }
        let overlay = renderPhoto(base)
        return { _ in overlay }
    }

    func animatedPhotoFrames(_ image: CGImage) -> ((Double) -> CGImage?)? {
        return edits.videoOverlay(base: image)
    }

    func renderAnimatedPhoto(_ image: CGImage) -> Signal<URL?, NoError> {
        return edits.renderAnimatedPhoto(image)
    }
}

private func storyReactionArtwork(account: Account, reaction: MessageReaction.Reaction, file: TelegramMediaFile,
                                  useFallback: Bool = true) -> Signal<EditImageCanvasReaction?, NoError> {
    return imageCanvasStickerPreview(account: account, file: file, size: CGSize(width: 384, height: 384))
        |> timeout(5, queue: .mainQueue(), alternate: .single(nil))
        |> map { image in
            var resolved = image
            if resolved == nil, useFallback, case let .builtin(value) = reaction {
                resolved = editImageCanvasEmojiImage(value)
            }
            return resolved.map { EditImageCanvasReaction(reaction: reaction, image: $0, isTemplate: file.isCustomTemplateEmoji) }
        }
}

private func storyReactionPicker(context: AccountContext, current: MessageReaction.Reaction,
                                 completion: @escaping (EditImageCanvasReaction) -> Void) -> ViewController? {
    let selection: EmojiesSectionRowItem.SelectedItem.Source?
    switch current {
    case let .builtin(value): selection = .builtin(value)
    case let .custom(fileId): selection = .custom(fileId)
    case .stars: selection = nil
    }
    let panel = EmojiesPanel(selectedItems: selection.map { [.init(source: $0, type: .normal)] } ?? [])
    guard let picker = EmojiesController(context, mode: .reactions, panel: panel) else { return nil }
    let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
    let request = MetaDisposable()
    let visibility = picker.viewOnStage |> deliverOnMainQueue
    let disposables = DisposableSet()
    disposables.add(request)
    disposables.add(visibility.start(next: { shown in
        if !shown { request.set(nil) }
    }))
    picker.onDeinit = { disposables.dispose() }
    interactions.sendAnimatedEmoji = { [weak picker] item, _, _, _, _ in
        let file = item.file._parse()
        let result = context.engine.stickers.availableReactions()
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { reactions -> Signal<EditImageCanvasReaction?, NoError> in
                let builtin = reactions?.reactions.first { $0.selectAnimation.fileId == file.fileId }
                let reaction: MessageReaction.Reaction
                if let builtin {
                    reaction = builtin.value
                } else if file.isCustomEmoji {
                    guard context.isPremium else {
                        picker?.closePopover()
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumStickers, false, nil, nil))
                        return .complete()
                    }
                    reaction = .custom(file.fileId.id)
                } else {
                    return .single(nil)
                }
                return storyReactionArtwork(account: context.account, reaction: reaction, file: builtin?.staticIcon._parse() ?? file)
            } |> deliverOnMainQueue
        request.set(result.start(next: { [weak picker] selected in
            guard let picker, picker.popover?.isShown == true else { return }
            if let selected {
                picker.closePopover()
                completion(selected)
            } else if let window = picker.window {
                showModalText(for: window, text: L.storiesHooksInstall.reactionLoadFailed)
            }
        }))
    }
    panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
    return picker
}

private func storyWeather(context: any AccountContextProtocol) -> Signal<EditImageCanvasWeatherResult, NoError> {
    let username = (context.appConfiguration.data?["weather_search_username"] as? String ?? "izweatherbot")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !username.isEmpty else { return .single(.unavailable) }
    let location: Signal<CLLocation?, NoError> = requestUserLocation()
        |> map { result -> CLLocation? in
            if case let .success(location) = result { return location }
            return nil
        }
        |> `catch` { _ in .single(nil) }
        |> timeout(15, queue: .mainQueue(), alternate: .single(nil))
    return location |> mapToSignal { location -> Signal<EditImageCanvasWeatherResult, NoError> in
        guard let location else { return .single(.locationUnavailable) }
        let coordinate = location.coordinate
        let weather = context.engine.peers.resolvePeerByName(name: username, referrer: nil)
            |> filter {
                if case .result = $0 { return true }
                return false
            }
            |> take(1)
            |> mapToSignal { result -> Signal<ChatContextResultCollection?, NoError> in
                guard case let .result(peer?) = result else { return .single(nil) }
                return context.engine.messages.requestChatContextResults(botId: peer.id, peerId: context.peerId, query: "",
                    location: .single((coordinate.latitude, coordinate.longitude)), offset: "")
                    |> map { $0?.results }
                    |> `catch` { _ in .single(nil) }
            }
            |> timeout(8, queue: .mainQueue(), alternate: .single(nil))
        return weather |> mapToSignal { collection -> Signal<EditImageCanvasWeatherResult, NoError> in
            guard let result = collection?.results.first, let emoji = result.title,
                  let temperature = result.description.flatMap(Double.init),
                  let reading = EditImageCanvasWeather(emoji: emoji, temperature: temperature) else { return .single(.unavailable) }
            return storyWeatherArtwork(context: context, reading: reading)
        }
    } |> deliverOnMainQueue
}

private func storyWeatherArtwork(context: any AccountContextProtocol, reading: EditImageCanvasWeather) -> Signal<EditImageCanvasWeatherResult, NoError> {
    let animated = context.diceCache.animatedEmojies(for: [reading.emoji])
        |> take(1)
        |> map { items -> TelegramMediaFile? in
            let emoji = reading.emoji
            let stripped = emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
            return (items[emoji] ?? items[stripped] ?? items[stripped + "\u{fe0f}"])?.file._parse()
        }
        |> timeout(2, queue: .mainQueue(), alternate: .single(nil))
    return animated |> mapToSignal { file -> Signal<EditImageCanvasWeatherResult, NoError> in
        guard let file else { return .single(.weather(reading)) }
        let preview = imageCanvasStickerPreview(account: context.account, file: file, size: CGSize(width: 256, height: 256))
        let animation: Signal<EditImageCanvasStickerAnimation?, NoError>
        if file.isAnimatedSticker || file.isVideoSticker {
            animation = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)
                |> map { EditImageCanvasStickerAnimation(kind: file.isVideoSticker ? .webm : .lottie, path: $0.storagePath) }
        } else {
            animation = .single(nil)
        }
        return combineLatest(preview, animation)
            |> take(1)
            |> map { image, animation -> EditImageCanvasWeatherResult in
                let result = EditImageCanvasWeather(emoji: reading.emoji, temperature: reading.temperature, image: image, animation: animation)
                return .weather(result ?? reading)
            }
            |> timeout(3, queue: .mainQueue(), alternate: .single(.weather(reading)))
    }
}
