import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import PlatformServices; import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

final class StorageUsageScope: LoomScreenLibrary {
    let sessionKey: ObjectIdentifier, peerId: PeerId?, parentKey: ObjectIdentifier?, tag: String?
    init(sessionKey: ObjectIdentifier, peerId: PeerId? = nil, parentKey: ObjectIdentifier? = nil, tag: String? = nil) {
        (self.sessionKey, self.peerId, self.parentKey, self.tag) = (sessionKey, peerId, parentKey, tag)
    }
}

final class StorageUsagePager: LoomBoundLibrary {
    private let context: any AccountContextProtocol, peerId: PeerId?, parentKey: ObjectIdentifier?
    private weak var outer: LoomScreenController?
    private(set) var scope: StorageUsageScope?
    private var pages: [String: LoomScreenController] = [:], shownPages: [String: Int] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, self.peerId, self.parentKey) = (context, arguments.native("peerId"), arguments.native("parentSessionKey"))
    }

    func bind(_ screen: inout LoomScreenConfiguration) { screen.media = { [weak self] in self?.media($0, $1) } }

    func attach(_ screen: LoomScreenController) {
        outer = screen
        scope = StorageUsageScope(sessionKey: ObjectIdentifier(screen), peerId: peerId, parentKey: parentKey)
    }

    func media(_ element: Element, _: @escaping (Value) -> Void) -> LoomNativeControl? {
        guard let outer, let tab = StorageUsageTabRoute.tab(from: element.style.image) else { return nil }
        if pages[tab] == nil {
            var native: [String: Any] = ["scope": StorageUsageScope(sessionKey: ObjectIdentifier(outer), tag: tab == "peers" ? nil : tab), "tab": tab]
            if tab != "peers" { native["bridge"] = StorageUsageMediaBridge(context: context, tag: tab) }
            guard let page = LoomScreens.controller(tab == "peers" ? "storage.chats" : "storage.medialist", context: context, native: native) as? LoomScreenController else { return nil }
            page.isEmbeddedPage = true; page.scrollElasticity = .none
            page.pageExternalScroll = { [weak outer, weak page] event in
                guard let outer, let page else { return false }
                return StorageUsageSegmentsControl.handOff(event, page: page, outer: outer)
            }
            pages[tab] = page
        }
        guard let page = pages[tab] else { return nil }
        if !page.isLoaded() { page.loadViewIfNeeded(CGRect(origin: .zero, size: element.frame.size)) }
        return StorageUsageSegmentsControl(page: page, shown: { [weak self] shown in self?.setShown(tab, shown) })
    }

    private func setShown(_ tab: String, _ shown: Bool) {
        guard let page = pages[tab] else { return }
        let step = StorageUsageShownCounter.step(current: shownPages[tab] ?? 0, shown: shown)
        shownPages[tab] = step.next
        switch step.transition {
        case .appear: page.viewWillAppear(false); page.viewDidAppear(false)
        case .disappear: page.viewWillDisappear(false); page.viewDidDisappear(false)
        case .none: break
        }
    }
}

final class StorageUsageMediaBridge: LoomScreenLibrary {
    private let images: LoomMediaImages
    private let context: any AccountContextProtocol, tag: String
    private var messages: [String: Message] = [:], thumbnails: Set<String> = []

    init(context: any AccountContextProtocol, tag: String) {
        (self.context, self.tag) = (context, tag)
        self.images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    func bind(_ screen: inout LoomScreenConfiguration) { (screen.layers, screen.images) = ({ [weak self] in self?.layer(for: $0) }, images) }

    private func layer(for element: Element) -> (any LoomHostedLayer)? {
        guard let key = StorageUsageTabRoute.videoKey(from: element.style.image), let message = messages[key],
              let file = message.anyMedia as? TelegramMediaFile, file.isInstantVideo else { return nil }
        return StorageUsageInstantVideo(account: context.account, message: message, file: file)
    }

    func sync(_ items: [(key: String, thumbKey: String, message: Message, name: String, hasArt: Bool)]) {
        var nextMessages: [String: Message] = [:], nextThumbs: Set<String> = [], changed: [String: LoomMediaImages.Item] = [:]
        for item in items {
            nextMessages[item.key] = item.message
            if item.hasArt {
                nextThumbs.insert(item.thumbKey)
                if !thumbnails.contains(item.thumbKey) || messages[item.key] != item.message {
                    changed[item.thumbKey] = Self.thumbnail(message: item.message, name: item.name, tag: tag, context: context)
                }
            }
        }
        messages = nextMessages
        images.remove(Array(thumbnails.subtracting(nextThumbs)))
        images.update(changed)
        thumbnails = nextThumbs
    }

    private static func thumbnail(message: Message, name: String, tag: String, context: any AccountContextProtocol) -> LoomMediaImages.Item? {
        let account = context.account
        guard tag == "media" else { return .messageThumbnail(account: account, message: message, fileName: name, autoFetchFullSize: false) }
        let layout = MediaGridItem(message: message, context: context)
        if layout.isSpoiler {
            let reference: ImageMediaReference
            if let image = layout.imageMedia { reference = image }
            else if let file = layout.fileMedia?.media { reference = layout.makeImageReference(TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])) }
            else { return nil }
            return .init(media: reference.media, dimensions: nil, usesSharedCache: false, signal: { chatSecretPhoto(account: account, imageReference: reference, scale: $0, synchronousLoad: false) })
        }
        if let reference = layout.imageMedia, let dims = largestImageRepresentation(reference.media.representations)?.dimensions.size {
            return .init(media: reference.media, dimensions: dims, signal: { layout.isSecret ? chatSecretPhoto(account: account, imageReference: reference, scale: $0) : mediaGridMessagePhoto(account: account, imageReference: reference, scale: $0) })
        }
        if let reference = layout.fileMedia {
            let file = reference.media, dims = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
            if layout.isSecret { return .init(media: file, dimensions: dims, signal: { chatSecretMessageVideo(account: account, fileReference: reference, scale: $0) }) }
            if file.previewRepresentations.isEmpty {
                let blur = TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                return .init(media: blur, dimensions: dims, signal: { mediaGridMessagePhoto(account: account, imageReference: layout.makeImageReference(blur), scale: $0) })
            }
            return .init(media: file, dimensions: dims, signal: { chatMessageVideo(account: account, fileReference: reference, scale: $0) })
        }
        return nil
    }
}

private final class StorageUsageSegmentsControl: LoomNativePlaybackControl, LoomHostProvider {
    private static let topInset: CGFloat = 64
    private let page: LoomScreenController, shown: (Bool) -> Void
    private var playable = false
    var nativeHost: LoomHost { page.view }
    var playsInBackgroundWindow: Bool { true }
    init(page: LoomScreenController, shown: @escaping (Bool) -> Void) { (self.page, self.shown) = (page, shown) }
    deinit { if playable { shown(false) } }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func setPlayable(_ playable: Bool) { guard playable != self.playable else { return }; self.playable = playable; shown(playable) }
    static func handOff(_ event: PlatformInputEvent, page: LoomScreenController, outer: LoomScreenController) -> Bool {
        guard let view = outer.loomView, let pane = view.element(id: "segments") else { return false }
        let top = view.absoluteFrame(pane).minY, inner = page.pageOffset.y
        switch StorageUsageScrollHandoff.plan(paneTop: Double(top), topInset: Double(topInset), innerOffsetY: Double(inner), outerOffsetY: Double(outer.pageOffset.y), scrollingDeltaY: Double(event.scrollingDeltaY)) {
        case .ignore:
            return false
        case let .forwardToOuter(scrollOuterToY):
            if let scrollOuterToY { outer.pageScroll(toY: CGFloat(scrollOuterToY)) }
            outer.pageScrollWheel(with: event)
            return true
        }
    }
}
private final class StorageUsageInstantVideo: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer(), playsMedia = true, playbackVisibleAncestorID: String?
    private let player = GIFPlayer(), disposable = MetaDisposable()
    private let thumbnail: Signal<ImageDataTransformation, NoError>
    private var playable = false, data: AVGifData?, size: CGSize = .zero
    init(account: Account, message: Message, file: TelegramMediaFile) {
        playbackVisibleAncestorID = LoomMediaImages.key(message.id)
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        thumbnail = chatMessagePhoto(account: account, imageReference: .message(message: MessageReference(message), media: image), scale: System.backingScale)
        layer.addSublayer(player.layer)
        disposable.set((account.postbox.mediaBox.resourceData(file.resource) |> deliverOnResourceQueue |> map { $0.complete ? AVGifData.dataFrom($0.storagePath) : nil } |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.data = data; self?.player.set(data: self?.playable == true ? data : nil)
        }))
    }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size; player.resize(size)
        player.thumbnailLayer.display(thumbnail, arguments: TransformImageArguments(corners: LoomImageOptions(radius: 20), imageSize: size, boundingSize: size))
    }
    func setPlayable(_ playable: Bool) { self.playable = playable; player.set(data: playable ? data : nil) }
    deinit { disposable.dispose() }
}

private final class LowDiskWarningOwner {}
private weak var openLowDiskWarning: LowDiskWarningOwner?

public func showOutOfMemoryWarning<Context: AccountContextProtocol>(freeSpace: UInt64, context: Context) {
    guard openLowDiskWarning == nil else { return }
    showLowDiskWarning(L.system.memoryWarningText(freeSpace == 0 ? L.system.memoryWarningLessThen1GB : L.system.memoryWarningFreeSpace(Int(freeSpace))), context: context)
}

public func showVoiceNotStoredWarning<Context: AccountContextProtocol>(sentDuration: Double?, context: Context) {
    showLowDiskWarning(sentDuration.map { L.system.memoryWarningVoiceCut(.durationTransformed(elapsed: Int($0))) } ?? L.system.memoryWarningVoiceLost, context: context)
}

public func showVideoNotStoredWarning<Context: AccountContextProtocol>(duration: Double?, isSent: Bool, context: Context) {
    let length = duration.map { String.durationTransformed(elapsed: Int($0.rounded(.up))) }
    showLowDiskWarning(length.map { isSent ? L.system.memoryWarningVideoCut($0) : L.system.memoryWarningVideoKept($0) } ?? L.system.memoryWarningVideoLost, context: context)
}

private func showLowDiskWarning<Context: AccountContextProtocol>(_ info: String, context: Context) {
    let owner = LowDiskWarningOwner()
    openLowDiskWarning = owner
    Analytics.shared.screens.showStandalone(.appLowDiskSpace, owner: owner)
    showModalAlert(for: context.window, data: ModalAlertData(title: L.system.memoryWarningHeader, info: info, ok: L.system.memoryWarningOK, mode: .confirm(text: L.system.memoryWarningDataAndStorage, isThird: true)), completion: { result in
        if result.selected[0] == true { LoomScreens.open("storage.usage", context: context, presentation: .push) }
    }, onDeinit: { Analytics.shared.screens.hideStandalone(owner: owner) })
}

public enum StorageUsageLoomImages {
    private static let loomIds: [(StorageUsageCategory, String)] = [
        (.photos, "photos"), (.videos, "videos"), (.files, "files"), (.music, "music"),
        (.other, "other"), (.stickers, "stickers"), (.avatars, "avatars"), (.misc, "misc"), (.stories, "stories"),
    ]
    public static func named() -> [String: () -> LoomPixelImage?] {
        var images: [String: () -> LoomPixelImage?] = [:]
        for (category, id) in loomIds {
            images["icon.storageUsage.particle." + id] = { StorageUsageResources.particle(for: category) }
            images["icon.storageUsage.check." + id] = { generateChatGroupToggleSelected(foregroundColor: category.color, backgroundColor: .white) }
        }
        images["icon.storageUsage.privateChats"] = { TelegramLoomImages.flipped(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredPrivate).precomposed(flipVertical: true))) }
        images["icon.storageUsage.groups"] = { TelegramLoomImages.flipped(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredGroup).precomposed(flipVertical: true))) }
        images["icon.storageUsage.channels"] = { TelegramLoomImages.flipped(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconColoredChannel).precomposed(flipVertical: true))) }
        images["icon.storageUsage.stories"] = { StorageUsageResources.storiesIcon }
        return images.mapValues { make in var image: LoomPixelImage?; return { if image == nil { image = make() }; return image } }
    }
}
