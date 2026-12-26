import ChatCore
import Foundation
import AppAnalytics
import Postbox
import TelegramCore
import SwiftSignalKit
import StoriesUI
import PreviewSenderUI
import ImageCanvasUI
import EntertainmentUI
import FeatureScreensUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import PlatformServices
import TelegramMedia
import ChatUI
import InputDataUI
import InputView
import LoomCore
import LoomUI

private final class StoryEntertainmentHostImpl: StoryEntertainmentHost {
    let entertainmentController: LoomScreenHost
    let emojiController: LoomScreenHost?
    let emojiPanel = EmojiesPanel()

    init(context: any AppAccountContext, size: CGSize, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext) {
        self.entertainmentController = EntertainmentPanel.screen(context: context, mode: .stories, size: size, presentation: presentation)
        self.emojiController = LoomScreens.controller("entertainment.emojies", context: context, state: ["glassSurface": .bool(true)], native: ["panel": emojiPanel, "presentation": presentation as Any]) as? LoomScreenController
        self.entertainmentController.analyticsContext = analyticsContext
        self.emojiController?.analyticsContext = analyticsContext
    }

    func update(chatInteraction: ChatInteraction) {
        EntertainmentPanel.binding(entertainmentController)?.update(with: chatInteraction)
    }

    func updateEmojiPanel(chatInteraction: ChatInteraction) {
        emojiPanel.update(with: EntertainmentPanel.binding(entertainmentController)?.interactions, chatInteraction: chatInteraction)
    }
}

extension AppEmojiPicker: StoryEmojiPopoverHost {
    public func show(for anchor: LoomPresentationHost, insert: @escaping (Updated_ChatTextInputState) -> Void) {
        interactions.sendEmoji = { text, _ in insert(Updated_ChatTextInputState(string: text)) }
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            insert(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
        }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        LoomPopovers.show(controller, for: anchor)
    }
}

func connectStories() {
    StoriesHooks.makeStoryCameraInset = { photo, frame, referenceSize in
        EditImageCanvasEntity.cameraInset(photo, frame: frame, referenceSize: referenceSize).map {
            RetainedStoryCanvasEdits(paintings: [], entities: [$0])
        }
    }
    StoriesHooks.restoreStoryCanvas = { data in
        let restored = try EditImageCanvasArchive.decode(data)
        return RetainedStoryCanvasEdits(paintings: restored.paintings, entities: restored.entities)
    }
    StoriesHooks.reverseGeocodeCityStreet = { latitude, longitude in
        return reverseGeocodeLocation(latitude: latitude, longitude: longitude) |> map { ($0?.city, $0?.street) }
    }
    StoriesHooks.makeStoryEntertainment = { context, size, presentation, analyticsContext in
        guard let context = context as? any AppAccountContext else { return nil }
        return StoryEntertainmentHostImpl(context: context, size: size, presentation: presentation, analyticsContext: analyticsContext)
    }
    StoriesHooks.makeStoryEmojiPopover = { context, presentation in
        AppEmojiPicker(context, presentation: presentation, glassSurface: true)
    }
    StoriesHooks.makeSeenPeerMenuItem = { title, peer, context, handler in
        ChatPeerMenuItem(peer, title: title, context: context, selfSaved: true, open: handler)
    }
    StoriesHooks.bindPreviewSendValidation = { AttachmentComposer.bindSendSourceValidation($1, to: $0) }
    StoriesHooks.attachPreviewJourney = { AttachmentComposer.attachJourney($1, to: $0) }
    StoriesHooks.makeStoryCanvas = makeStoryCanvas
}

private func makeStoryCanvas(context: any AccountContextProtocol, image: LoomPixelImage, setup: StoryCanvasSetup, onResult: @escaping (Value) -> Void) -> LoomScreenController? {
    let previous = setup.output.edits as? RetainedStoryCanvasEdits, referenceSize = CGSize(width: image.width, height: image.height)
    var entities = previous?.entities.map { $0.cameraInsetFitted(to: referenceSize) } ?? []
    if let legacyLink = setup.legacyLink {
        entities.append(EditImageCanvasLink.migrate(url: legacyLink.url, title: legacyLink.title, coordinates: legacyLink.area.coordinates, referenceSize: referenceSize))
    }
    var applied = false
    var options = EditImageCanvasOptions(embeddedInStory: true, storyPreviewFrame: setup.previewFrame, alone: true)
    options.pickStoryLocation = { window, previous, completion in
        let coordinate = if let previous { PlatformCoordinate(latitude: previous.venue.latitude, longitude: previous.venue.longitude) } else { setup.sourceLocation }
        let selection: (MediaArea.Venue, String, String?) -> Void = { completion(EditImageCanvasLocation(venue: $0, title: $1, countryCode: $2)) }
        LoomScreens.present("location.picker", context: context, native: ["destination": SelectLocationDestination.story(coordinate), "story": selection], window: window)
    }
    func limit(_ key: String, fallback: Int32) -> Int {
        guard let value = context.appConfiguration.data?[key] as? Double, value.isFinite, value >= 0, value <= Double(Int32.max) else { return Int(fallback) }
        return Int(value)
    }
    let defaults = EngineConfiguration.UserLimits.defaultValue
    options.maximumStoryLinks = limit("stories_area_url_max", fallback: defaults.maxStoriesLinksCount)
    options.pickStoryLink = { window, existing, completion in
        guard existing != nil || context.isPremium else {
            context.showPremium(in: window, theme: theme); return
        }
        let preview = StoryLinkPreview(context: context, existing: existing)
        LoomScreens.open("media.story_link", context: context, state: ["address": .string(existing?.url ?? ""), "label": .string(existing?.title ?? "")], native: ["preview": preview], window: window) { if let link = preview.link($0) { completion(link) } }
    }
    options.makeStoryReactionPicker = { reaction, select in (context as? any AppAccountContext).flatMap { makeStoryReactionPicker(context: $0, reaction: reaction, select: select) } }
    let reactionLimitKey = "stories_suggested_reactions_limit_" + (context.isPremium ? "premium" : "default")
    options.maximumStoryReactions = limit(reactionLimitKey, fallback: defaults.maxStoriesSuggestedReactions)
    switch setup.tool {
    case .draw: break
    case .text: options.initialTool = .text
    case .stickers: options.initialTool = .stickers
    case .link: options.initialTool = .link
    case let .preview(point): options.initialTool = .storyPreview(point)
    }
    return makeImageCanvas(image, context: context, actions: previous?.paintings ?? [], entities: entities, options: options, closed: { onResult(.bool(applied)) }, onResult: onResult) { paintings, entities in
        applied = true
        setup.output.edits = paintings.isEmpty && entities.isEmpty ? nil : RetainedStoryCanvasEdits(paintings: paintings, entities: entities)
    } as? LoomScreenController
}

private final class RetainedStoryCanvasEdits: StoryCameraInsetEdits {
    let paintings: [EditImageDrawTouch]
    let entities: [EditImageCanvasEntity]
    private let edits: EditedImageData

    init(paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity], forPosting: Bool = false) {
        (self.paintings, self.entities) = (paintings, entities)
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

    func archive() throws -> Data { try EditImageCanvasArchive.encode(paintings: paintings, entities: entities) }

    func renderPhoto(_ image: LoomPixelImage) -> LoomPixelImage { edits.makeImage(image, interface: false) }

    func videoOverlay(size: CGSize) -> ((Double) -> LoomPixelImage?)? { edits.videoOverlay(size: size) }

    func animatedPhotoFrames(_ image: LoomPixelImage) -> ((Double) -> LoomPixelImage?)? { edits.videoOverlay(base: image) }

    func renderAnimatedPhoto(_ image: LoomPixelImage) -> Signal<URL?, NoError> { edits.renderAnimatedPhoto(image) }
}

private func storyReactionArtwork(account: Account, reaction: MessageReaction.Reaction, file: TelegramMediaFile) -> Signal<EditImageCanvasReaction?, NoError> {
    return imageCanvasStickerPreview(account: account, file: file, size: CGSize(width: 384, height: 384))
        |> timeout(5, queue: .mainQueue(), alternate: .single(nil))
        |> map { image in
            var resolved = image
            if resolved == nil, case let .builtin(value) = reaction { resolved = editImageCanvasEmojiImage(value) }
            return resolved.map { EditImageCanvasReaction(reaction: reaction, image: $0, isTemplate: file.isCustomTemplateEmoji) }
        }
}

private func makeStoryReactionPicker(context: any AppAccountContext, reaction: EditImageCanvasReaction, select: @escaping (EditImageCanvasReaction) -> Void) -> LoomScreenController? {
    let selection: EmojiesSectionRowItem.SelectedItem.Source?
    switch reaction.reaction {
    case let .builtin(value): selection = .builtin(value)
    case let .custom(fileId): selection = .custom(fileId)
    case .stars: selection = nil
    }
    let panel = EmojiesPanel(selectedItems: selection.map { [.init(source: $0, type: .normal)] } ?? [])
    guard let picker = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": "reactions"], native: ["panel": panel]) as? LoomScreenController else { return nil }
    let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
    let request = MetaDisposable(), disposables = DisposableSet()
    let visibility = picker.viewOnStage |> deliverOnMainQueue
    disposables.add(request)
    disposables.add(visibility.start(next: { if !$0 { request.set(nil) } }))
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
                        context.showPremium(.premium_stickers)
                        return .complete()
                    }
                    reaction = .custom(file.fileId.id)
                } else { return .single(nil) }
                return storyReactionArtwork(account: context.account, reaction: reaction, file: builtin?.staticIcon._parse() ?? file) |> deliverOnMainQueue
            }
        request.set(result.start(next: { [weak picker] selected in
            guard let picker, picker.popover?.isShown == true else { return }
            if let selected {
                picker.closePopover()
                select(selected)
            } else if let window = picker.window { LoomAppUI.toast(L.storiesHooksInstall.reactionLoadFailed, for: window) }
        }))
    }
    panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
    return picker
}
