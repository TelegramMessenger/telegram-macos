import AppAnalytics
import Foundation
import InputDataUI
import LoomApp; import LoomCore
import PlatformServices; import FoundationUtils
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

final class StorageUsageSegmentsControl: LoomNativePlaybackControl, LoomFixedControl {
    private static let topInset: CGFloat = 64
    private let page: LoomScreenController, shown: (Bool) -> Void
    private var playable = false
    var nativeHost: LoomHost { page.view }
    var playsInBackgroundWindow: Bool { true }
    init(page: LoomScreenController, shown: @escaping (Bool) -> Void) { (self.page, self.shown) = (page, shown) }
    deinit { if playable { shown(false) } }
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
final class StorageUsageInstantVideo: LoomSlotLayer {
    let nativeContent: LoomHostLayer = SimpleLayer(), playsMedia = true, playbackVisibleAncestorID: String?
    private let player = GIFPlayer(), disposable = MetaDisposable()
    private let thumbnail: Signal<ImageDataTransformation, NoError>
    private var playable = false, data: AVGifData?, size: CGSize = .zero
    init(engine: TelegramEngine, message: EngineRawMessage, file: TelegramMediaFile) {
        playbackVisibleAncestorID = LoomMediaImages.key(message.id)
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        thumbnail = chatMessagePhoto(account: engine.account, imageReference: .message(message: MessageReference(message), media: image), scale: System.backingScale)
        layer.addSublayer(player.layer)
        disposable.set((engine.resources.data(id: .init(file.resource.id)) |> deliverOnResourceQueue |> map { $0.isComplete ? AVGifData.dataFrom($0.storagePath) : nil } |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.data = data; self?.player.set(data: self?.playable == true ? data : nil)
        }))
    }
    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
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
    showLowDiskWarning("space", .int(Int(freeSpace)), context: context)
}

public func showVoiceNotStoredWarning<Context: AccountContextProtocol>(sentDuration: Double?, context: Context) {
    showLowDiskWarning("voice", sentDuration.map(Value.double) ?? .null, context: context)
}

public func showVideoNotStoredWarning<Context: AccountContextProtocol>(duration: Double?, isSent: Bool, context: Context) {
    showLowDiskWarning("video", duration.map(Value.double) ?? .null, isSent: isSent, context: context)
}

private func showLowDiskWarning<Context: AccountContextProtocol>(_ kind: String, _ value: Value, isSent: Bool = false, context: Context) {
    guard let document = try? LoomScreenSource.bundled(id: "storage.notices", bundle: .module).bundledDocument(),
          case let .record(text)? = LoomRule(document: document, environment: LoomStrings.shared, libraries: .standard, trust: .app).run("warn", [.string(kind), value, .bool(isSent)], reading: "result"),
          let title = text["title"]?.asString, let info = text["info"]?.asString, let ok = text["ok"]?.asString, let third = text["third"]?.asString
    else { preconditionFailure("Could not evaluate storage.notices") }
    let owner = LowDiskWarningOwner()
    openLowDiskWarning = owner
    Analytics.shared.screens.showStandalone(.appLowDiskSpace, owner: owner)
    showModalAlert(for: context.window, data: ModalAlertData(title: title, info: info, ok: ok, mode: .confirm(text: third, isThird: true)), completion: { result in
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
        return StorageUsageResources.cached(images)
    }
}
