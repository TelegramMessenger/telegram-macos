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

final class StorageUsageSegmentsControl: LoomNativePlaybackControl, LoomHostProvider {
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
final class StorageUsageInstantVideo: LoomLayerProvider {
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
        images["icon.storageUsage.privateChats"] = { TelegramLoomImages.flipped(generateSettingsIcon(themeImage(.iconColoredPrivate).precomposed(flipVertical: true))) }
        images["icon.storageUsage.groups"] = { TelegramLoomImages.flipped(generateSettingsIcon(themeImage(.iconColoredGroup).precomposed(flipVertical: true))) }
        images["icon.storageUsage.channels"] = { TelegramLoomImages.flipped(generateSettingsIcon(themeImage(.iconColoredChannel).precomposed(flipVertical: true))) }
        images["icon.storageUsage.stories"] = { StorageUsageResources.storiesIcon }
        return images.mapValues { make in var image: LoomPixelImage?; return { if image == nil { image = make() }; return image } }
    }
}
