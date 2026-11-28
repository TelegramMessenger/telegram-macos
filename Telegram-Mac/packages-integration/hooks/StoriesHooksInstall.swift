import ImageDecodeXPC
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
import InputDataUI
import GeneralRows
import TelegramContext
import TelegramTheme
import LocationUI
import CoreLocation
import Localization
import TelegramMediaUtils

func installStoriesUIHooks() {
    var hooks = StoriesHooks(navigateToChat: { navigation, context, chatLocation in
        navigateToChat(navigation: navigation, context: context as! AccountContext, chatLocation: chatLocation)
    }, pushPeerInfo: { navigation, context, peerId in
        PeerInfoController.push(navigation: navigation, context: context as! AccountContext, peerId: peerId)
    }, pushMyStories: { context in
        PeerMediaController.pushMyStories(context: context as! AccountContext)
    }, pushStoryMedia: { context, peerId, listContext, standalone, isArchived in
        StoryMediaController.push(context: context as! AccountContext, peerId: peerId, listContext: listContext, standalone: standalone, isArchived: isArchived)
    }, generateLiveStreamBadge: { fontSize, outerColor in
        return generateLiveStreamBadge(fontSize: fontSize, outerColor: outerColor)
    }, showListStory: { context, listContext, peerId, initialId in
        StoryModalController.ShowListStory(context: context as! AccountContext, listContext: listContext, peerId: peerId, initialId: initialId)
    }, makeStoryMonthRowItem: { initialSize, stableId, context, standalone, peerId, peerReference, items, selected, pinnedIds, rowCount, viewType, openStory, toggleSelected, menuItems, presentation in
        return StoryMonthRowItem(initialSize, stableId: stableId, context: context as! AccountContext, standalone: standalone, peerId: peerId, peerReference: peerReference, items: items, selected: selected, pinnedIds: pinnedIds, rowCount: rowCount, viewType: viewType, openStory: openStory, toggleSelected: toggleSelected, menuItems: menuItems, presentation: presentation)
    }, executeInApp: { link in
        switch link {
        case let .external(link, confirm):
            execute(inapp: .external(link: link, confirm))
        }
    }, showShareLink: { context, link, window in
        showModal(with: ShareModalController(ShareLinkObject(context, link: link)), for: window)
    }, generateTheme: { palette, cloudTheme, bubbled, fontSize, wallpaper in
        return generateTheme(palette: palette, cloudTheme: cloudTheme, bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper)
    }, pushPeerInfoIfNeeded: { context, peerId in
        let controller = context.bindings.rootNavigation().controller as? PeerInfoController

        if controller?.peerId != peerId {
            PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, peerId: peerId)
        }
    }, showShareStory: { context, media, hasLink, storyId, repostAction, presentation in
        let additionTopItems: ShareAdditionItems = .init(items: [.init(peer: TelegramStoryRepostPeerObject(), status: strings().storyRepostToMy)], topSeparator: "", bottomSeparator: "", selectable: false)

        showModal(with: ShareModalController(ShareStoryObject(context, media: media, hasLink: hasLink, storyId: storyId, additionTopItems: additionTopItems, repostAction: {
            repostAction()
        }), presentation: presentation), for: context.window)
    }, findShareModal: { controller in
        return findModal(ShareModalController.self, isAboveTo: controller)
    }, makeInAppLink: { url, context, openInfo in
        return inApp(for: url, context: context as? AccountContext, openInfo: openInfo)
    }, executeInAppLink: { link, afterComplete in
        execute(inapp: link as! inAppLink, afterComplete: afterComplete)
    }, makeSliderContextMenuItem: { volume, minValue, maxValue, midValue, drawable, drawable_muted, didUpdateValue in
        return SliderContextMenuItem(volume: volume, minValue: minValue, maxValue: maxValue, midValue: midValue, drawable: drawable, drawable_muted: drawable_muted, didUpdateValue)
    }, storiesBlockedPeersContext: { context in
        return (context as! AccountContext).storiesBlockedPeersContext
    })
    hooks.showListStoryWithContext = { context, listContext, peerId, initialId, analyticsContext in
        StoryModalController.ShowListStory(context: context as! AccountContext, listContext: listContext, peerId: peerId, initialId: initialId, analyticsContext: analyticsContext)
    }
    hooks.makeStoryCanvas = { context, image, setup, previous, apply, cancel in
        let previous = previous as? RetainedStoryCanvasEdits
        let referenceSize = CGSize(width: image.width, height: image.height)
        var entities = previous?.entities.map { $0.cameraInsetFitted(to: referenceSize) } ?? []
        if let legacyLink = setup.legacyLink {
            entities.append(EditImageCanvasLink.migrate(url: legacyLink.url, title: legacyLink.title, coordinates: legacyLink.area.coordinates,
                referenceSize: CGSize(width: image.width, height: image.height)))
        }
        var applied = false
        let editor = EditImageCanvasController(image: image, actions: previous?.paintings ?? [], entities: entities,
            context: context, updatedImage: { paintings, entities in
                applied = true
                apply(paintings.isEmpty && entities.isEmpty ? nil : RetainedStoryCanvasEdits(paintings: paintings, entities: entities))
            }, closeHandler: {
                if !applied {
                    cancel()
                }
            }, alone: true)
        editor.embeddedInStory = true
        editor.storyPreviewFrame = setup.previewFrame
        editor.pickStoryLocation = { window, previous, completion in
            let coordinate = previous.map { CLLocationCoordinate2D(latitude: $0.venue.latitude, longitude: $0.venue.longitude) } ?? setup.sourceLocation
            let picker = LocationModalController(storyContext: context, coordinate: coordinate) { venue, title, country in
                completion(EditImageCanvasLocation(venue: venue, title: title, countryCode: country))
            }
            showModal(with: picker, for: window)
        }
        let defaultLimit = EngineConfiguration.UserLimits.defaultValue.maxStoriesLinksCount
        let configuredLimit = context.appConfiguration.data?["stories_area_url_max"] as? Double
        if let configuredLimit, configuredLimit.isFinite, configuredLimit >= 0, configuredLimit <= Double(Int32.max) {
            editor.maximumStoryLinks = Int(configuredLimit)
        } else {
            editor.maximumStoryLinks = Int(defaultLimit)
        }
        editor.pickStoryLink = { window, existing, completion in
            guard existing != nil || context.isPremium else {
                FeatureNavigationHooks.shared.showPremiumBoarding(context, window, nil, false, theme)
                return
            }
            showModal(with: storyLinkPicker(context: context, existing: existing, completion: completion), for: window)
        }
        let reactionLimitKey = "stories_suggested_reactions_limit_" + (context.isPremium ? "premium" : "default")
        let reactionLimit = context.appConfiguration.data?[reactionLimitKey] as? Double
        if let reactionLimit, reactionLimit.isFinite, reactionLimit >= 0, reactionLimit <= Double(Int32.max) {
            editor.maximumStoryReactions = Int(reactionLimit)
        } else {
            editor.maximumStoryReactions = Int(EngineConfiguration.UserLimits.defaultValue.maxStoriesSuggestedReactions)
        }
        editor.loadStoryHeartArtwork = {
            context.engine.stickers.availableReactions() |> take(1)
                |> mapToSignal { available -> Signal<EditImageCanvasReaction?, NoError> in
                    guard let heart = available?.reactions.first(where: { $0.value == .builtin("❤") }) else { return .single(nil) }
                    return storyReactionArtwork(account: context.account, reaction: heart.value, file: heart.staticIcon._parse(), useFallback: false)
                } |> deliverOnMainQueue
        }
        editor.makeStoryReactionPicker = { current, completion in
            return storyReactionPicker(context: context as! AccountContext, current: current, completion: completion)
        }
        editor.loadStoryWeather = { storyWeather(context: context) }
        switch setup.tool {
        case .draw: break
        case .text: editor.initialTool = .text
        case .stickers: editor.initialTool = .stickers
        case .link: editor.initialTool = .link
        case let .preview(point): editor.initialTool = .storyPreview(point)
        }
        return editor
    }
    hooks.makeStoryCameraInset = { photo, frame, referenceSize in
        EditImageCanvasEntity.cameraInset(photo, frame: frame, referenceSize: referenceSize).map {
            RetainedStoryCanvasEdits(paintings: [], entities: [$0])
        }
    }
    hooks.restoreStoryCanvas = { data in
        let restored = try EditImageCanvasArchive.decode(data)
        return RetainedStoryCanvasEdits(paintings: restored.paintings, entities: restored.entities)
    }
    hooks.cropStoryPhoto = { context, window, url, completion in
        EditImageModalController.load(url, context: context, settings: .disableSizes(dimensions: .x9_16, circle: false), canCutOut: true, allowsAnimation: true) { editor in
            guard let editor else {
                completion(nil)
                alert(for: window, info: strings().unknownError)
                return
            }
            var completed = false
            let finish: (URL?) -> Void = { result in
                guard !completed else { return }
                completed = true
                completion(result)
            }
            _ = (editor.result |> take(1) |> deliverOnMainQueue).startStandalone(next: { editedURL, _ in
                finish(editedURL == url ? nil : editedURL)
            }, completed: {
                finish(nil)
            })
            showModal(with: editor, for: window)
        }
    }
    StoriesHooks.install(hooks)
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

private struct StoryLinkFormState: Equatable {
    var address: String
    var title: String
    var preview: EditImageCanvasLinkPreview?
    var loading: Bool

    init(_ existing: EditImageCanvasLink?) {
        address = existing?.url ?? ""
        title = existing?.title ?? ""
        preview = existing?.preview
        loading = existing != nil && preview == nil
    }

    var link: EditImageCanvasLink? {
        guard var link = EditImageCanvasLink(address: address, title: title) else { return nil }
        link.preview = preview
        return link
    }

    var url: String? { EditImageCanvasLink(address: address, title: "")?.url }

    mutating func update(address: String, title: String) {
        let previousURL = url
        self.address = address
        self.title = title
        if url != previousURL {
            preview = nil
            loading = url != nil
        }
    }

    mutating func accept(_ result: EditImageCanvasLinkPreview?, for url: String) {
        guard self.url == url else { return }
        loading = false
        var result = result
        if let preview {
            result?.isVisible = preview.isVisible
            result?.positionBelowText = preview.positionBelowText
            result?.largeMedia = preview.largeMedia
        }
        preview = result
    }
}

private func storyLinkWebpagePreview(account: Account, url: String) -> Signal<EditImageCanvasLinkPreview?, NoError> {
    return webpagePreview(account: account, urls: [url])
        |> filter { $0 != .progress }
        |> take(1)
        |> timeout(8, queue: .mainQueue(), alternate: .single(.result(nil)))
        |> mapToSignal { result -> Signal<EditImageCanvasLinkPreview?, NoError> in
            guard case let .result(resolved?) = result, case let .Loaded(content) = resolved.webpage.content else { return .single(nil) }
            let site = content.websiteName ?? content.displayUrl
            let headline = content.title ?? ""
            let preview = EditImageCanvasLinkPreview(site: site, headline: headline == site ? "" : headline, summary: content.text ?? "")
            let image: TelegramMediaImage?
            if let photo = content.image {
                image = photo
            } else if let file = content.file, let id = file.id, !file.previewRepresentations.isEmpty {
                image = TelegramMediaImage(imageId: id, representations: file.previewRepresentations,
                    immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
            } else {
                image = nil
            }
            guard let image, !image.representations.isEmpty else { return .single(preview) }
            let reference = ImageMediaReference.webPage(webPage: WebpageReference(resolved.webpage), media: image)
            let thumbnail = chatWebpageSnippetPhotoData(account: account, imageRefence: reference, small: false)
                |> filter { $0 != nil }
                |> take(1)
                |> timeout(8, queue: .mainQueue(), alternate: .single(nil))
                |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
                |> map { bytes -> EditImageCanvasLinkPreview? in
                    guard let bytes else { return preview }
                    var updated = preview
                    updated.setThumbnail(bytes)
                    return updated
                }
            return .single(preview) |> then(thumbnail)
        }
}

private final class StoryLinkPreviewRowItem: GeneralRowItem {
    let image: CGImage
    private let label: String

    init(_ initialSize: NSSize, stableId: AnyHashable, image: CGImage, label: String) {
        self.image = image
        self.label = label
        super.init(initialSize, height: CGFloat(image.height) / 2 + 12, stableId: stableId)
    }

    override func viewClass() -> AnyClass { StoryLinkPreviewRowView.self }
    override var accessibilityLabel: String? { label }
    override var accessibilityIncludesChildren: Bool { false }
}

private final class StoryLinkPreviewRowView: TableRowView {
    private let preview = ImageView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        preview.isAccessibilityDecorative = true
        addSubview(preview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? StoryLinkPreviewRowItem else { return }
        preview.image = item.image
        preview.setFrameSize(CGSize(width: CGFloat(item.image.width) / 2, height: CGFloat(item.image.height) / 2))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        preview.center()
    }
}

private func storyLinkPicker(context: any AccountContextProtocol, existing: EditImageCanvasLink?,
                             completion: @escaping (EditImageCanvasLink) -> Void) -> InputDataModalController {
    let address = InputDataIdentifier("story_link_address")
    let title = InputDataIdentifier("story_link_title")
    let initial = StoryLinkFormState(existing)
    var current = initial
    let state = ValuePromise(initial, ignoreRepeated: true)
    let update: ((inout StoryLinkFormState) -> Void) -> Void = { mutate in
        mutate(&current)
        state.set(current)
    }
    let titleText = strings().storiesHooksInstallStoryLink
    let addressPlaceholder = strings().storiesHooksInstallAddressPlaceholder
    let titlePlaceholder = strings().storiesHooksInstallLinkLabelPlaceholder
    let showPreview = strings().storiesHooksInstallShowWebpagePreview
    let belowLabel = strings().storiesHooksInstallPreviewBelowLink
    let largeThumbnail = strings().storiesHooksInstallLargeThumbnail
    let loadingText = strings().storiesHooksInstallLoadingPreview
    let makeToggle: (String, String, Bool, Int32, GeneralViewType, @escaping () -> Void) -> InputDataEntry = { id, text, value, index, viewType, action in
        .general(sectionId: 2, index: index, value: .none, error: nil, identifier: InputDataIdentifier(id),
            data: InputDataGeneralData(name: text, color: theme.colors.text, type: .switchable(value), viewType: viewType,
                switchAction: action, autoswitch: false))
    }
    let data = state.get() |> map { value -> InputDataSignalValue in
        var entries: [InputDataEntry] = [
            .sectionId(0, type: .customModern(10)),
            .input(sectionId: 1, index: 0, value: .string(value.address), error: nil, identifier: address, mode: .plain,
                data: InputDataRowData(viewType: .firstItem), placeholder: nil, inputPlaceholder: addressPlaceholder, filter: { $0 }, limit: 4096),
            .input(sectionId: 1, index: 1, value: .string(value.title), error: nil, identifier: title, mode: .plain,
                data: InputDataRowData(viewType: .lastItem), placeholder: nil, inputPlaceholder: titlePlaceholder, filter: { $0 }, limit: 80),
            .sectionId(1, type: .customModern(10))
        ]
        if let link = value.link, let preview = value.preview {
            if preview.isVisible, let image = link.previewImage(width: 284, dark: existing?.usesDarkPreview ?? false) {
                let label = [preview.site, preview.headline, preview.summary].filter { !$0.isEmpty }.joined(separator: ". ")
                entries.append(.custom(sectionId: 2, index: 0, value: .none, identifier: InputDataIdentifier("story_link_preview"),
                    equatable: .init(link), comparable: nil, item: { initialSize, stableId in
                        StoryLinkPreviewRowItem(initialSize, stableId: stableId, image: image, label: label)
                    }))
            }
            entries.append(makeToggle("story_link_visibility", showPreview, preview.isVisible, 1, preview.isVisible ? .firstItem : .singleItem) {
                update { $0.preview?.isVisible.toggle() }
            })
            if preview.isVisible {
                entries.append(makeToggle("story_link_position", belowLabel, preview.positionBelowText, 2, preview.hasImage ? .innerItem : .lastItem) {
                    update { $0.preview?.positionBelowText.toggle() }
                })
                if preview.hasImage {
                    entries.append(makeToggle("story_link_media", largeThumbnail, preview.largeMedia, 3, .lastItem) {
                        update { $0.preview?.largeMedia.toggle() }
                    })
                }
            }
        } else if value.loading {
            entries.append(.desc(sectionId: 2, index: 0, text: .plain(loadingText),
                data: InputDataGeneralTextData(color: theme.colors.grayText, viewType: .textTopItem)))
        }
        entries.append(.sectionId(2, type: .customModern(10)))
        return InputDataSignalValue(entries: entries)
    }
    let lookup = MetaDisposable()
    var close: (() -> Void)?
    var updateDone: ((Bool) -> Void)?
    let controller = InputDataController(dataSignal: data, title: titleText, validateData: { values in
        var accepted = current
        accepted.update(address: values[address]?.stringValue ?? "", title: values[title]?.stringValue ?? "")
        guard let link = accepted.link else { return .fail(.fields([address: .shake])) }
        lookup.dispose()
        close?()
        completion(link)
        return .none
    }, updateDatas: { values in
        update { $0.update(address: values[address]?.stringValue ?? "", title: values[title]?.stringValue ?? "") }
        updateDone?(current.url != nil)
        return .none
    })
    let interactions = ModalInteractions(acceptTitle: strings().modalDone, accept: { [weak controller] in
        controller?.validateInputValues()
    }, singleButton: true)
    let modal = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(340, 240))
    modal.onDeinit = { lookup.dispose() }
    close = { [weak modal] in modal?.close() }
    updateDone = { [weak interactions] enabled in interactions?.updateEnables(enabled) }
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in modal?.close() })
    controller.didAppear = { controller in
        controller.makeFirstResponderIfPossible(for: address, focusIdentifier: nil, scrollDown: false, scrollIfNeeded: true)
        updateDone?(current.url != nil)
    }

    let request = state.get() |> map { $0.url } |> distinctUntilChanged
        |> mapToSignal { url -> Signal<(String, EditImageCanvasLinkPreview?), NoError> in
            guard let url else { return .complete() }
            if url == initial.url, let preview = initial.preview { return .single((url, preview)) }
            return .single(url) |> delay(0.45, queue: .mainQueue()) |> mapToSignal { url in
                storyLinkWebpagePreview(account: context.account, url: url) |> map { (url, $0) }
            }
        } |> deliverOnMainQueue
    lookup.set(request.start(next: { url, preview in
        update { $0.accept(preview, for: url) }
    }))
    return modal
}

private func storyReactionArtwork(account: Account, reaction: MessageReaction.Reaction, file: TelegramMediaFile,
                                  useFallback: Bool = true) -> Signal<EditImageCanvasReaction?, NoError> {
    return imageCanvasStickerPreview(account: account, file: file, size: CGSize(width: 384, height: 384))
        |> timeout(5, queue: .mainQueue(), alternate: .single(nil))
        |> map { image in
            var resolved = image
            if resolved == nil, useFallback, case let .builtin(value) = reaction {
                resolved = ImageCanvasUIHooks.emojiImage(value)
            }
            return resolved.map { EditImageCanvasReaction(reaction: reaction, image: $0, isTemplate: file.isCustomTemplateEmoji) }
        }
}

private func storyReactionPicker(context: AccountContext, current: MessageReaction.Reaction,
                                 completion: @escaping (EditImageCanvasReaction) -> Void) -> ViewController {
    let selection: EmojiesSectionRowItem.SelectedItem.Source?
    switch current {
    case let .builtin(value): selection = .builtin(value)
    case let .custom(fileId): selection = .custom(fileId)
    case .stars: selection = nil
    }
    let picker = EmojiesController(context, mode: .reactions, selectedItems: selection.map { [.init(source: $0, type: .normal)] } ?? [])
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
                        FeatureNavigationHooks.shared.showPremiumBoarding(context, context.window, .premiumStickers, false, nil)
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
                showModalText(for: window, text: strings().storiesHooksInstallReactionLoadFailed)
            }
        }))
    }
    picker.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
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
