import AppKit
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import LocalAnimations
import ChatUI
import StickerSettingsUI
import TelegramContext

private final class LabStickerFileMedia: NSView, LoomNativeControl {
    private var fileId: Int64 = 0
    private let context: LabAccountContext
    private var player: StickerMediaContentView?
    private var shown: (fileId: Int64, size: NSSize)?
    private var size: NSSize = .zero

    var view: NSView { self }

    init(fileId: Int64, context: LabAccountContext) {
        self.fileId = fileId
        self.context = context
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let id = LoomStickerFiles.fileId(element.style.image), id != fileId {
            fileId = id
            if size != .zero { load(size) }
        }
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        load(size)
    }

    private func load(_ size: NSSize) {
        guard let file = LoomStickerFiles.owner(of: self)?.file(id: fileId) else { return }
        let current: StickerMediaContentView
        if let player {
            current = player
        } else {
            current = StickerMediaContentView(frame: size.bounds)
            current.userInteractionEnabled = false
            addSubview(current)
            player = current
        }
        current.frame = size.bounds
        if shown?.fileId != file.fileId.id || shown?.size != size {
            current.update(with: file, size: size, context: context, parent: nil)
            shown = (file.fileId.id, size)
        }
    }

    override func viewDidMoveToWindow() {
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension LabAccountContext {
    var loomMedia: LoomNativeControlFactory? {
        return { [weak self] element, _ in
            if let native = NewsLabEmojiNative.make(element) { return native }
            if let self, let status = LabPeerStatusMedia.make(element.style.image, context: self) { return status }
            guard let self, element.style.image.hasPrefix(LoomStickerFiles.prefix), let id = LoomStickerFiles.fileId(element.style.image) else { return nil }
            return LabStickerFileMedia(fileId: id, context: self)
        }
    }
}

enum InstalledStickersScene {
    static func prepare() {
        LabAccount.open()
        StickerSettingsLoomScreens.register()
        seed(count: 250)
    }

    private static let thumbnails: [LocalAnimatedSticker] = [.smart_guy, .fly_dollar, .gift, .keychain, .keyboard_typing, .swap_money, .write_words, .chiken_born, .sad, .success, .monkey_unsee, .monkey_see, .think_spectacular, .brilliant_static, .freeze_duck, .direct_messages, .birthday_cake]

    private static func seed(count: Int) {
        let account = LabAccount.account
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        var infos: [(ItemCollectionId, ItemCollectionInfo)] = []
        var items: [ItemCollectionId: [ItemCollectionItem]] = [:]
        for i in 0 ..< count {
            let id = ItemCollectionId(namespace: namespace, id: 900_000 + Int64(i))
            let resource = LocalFileMediaResource(fileId: 800_000 + Int64(i))
            if let data = thumbnails[i % thumbnails.count].data {
                account.postbox.mediaBox.storeResourceData(resource.id, data: data)
            }
            let thumbnail = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, typeHint: .animated)
            let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 1, title: "Lab Pack \(i + 1) \(String(repeating: "Stickers ", count: i % 3))", shortName: "labpack\(i)", thumbnail: thumbnail, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: Int32(20 + i % 30))
            infos.append((id, info))
            let fileResource = LocalFileMediaResource(fileId: 700_000 + Int64(i))
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 700_000 + Int64(i)), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "😀", packReference: .id(id: id.id, accessHash: 1), maskData: nil), .Animated, .FileName(fileName: "sticker.tgs")], alternativeRepresentations: [])
            items[id] = [StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: file.fileId.id), file: file, indexKeys: [])]
        }
        var done = false
        _ = account.postbox.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            for (id, list) in items {
                transaction.replaceItemCollectionItems(collectionId: id, items: list)
            }
        }.start(completed: { done = true })
        _ = Measure.spin(until: { done }, timeout: 30)
        Measure.pump(0.5)
    }

    private static var flip = false

    private static func toggleLoop() {
        flip.toggle()
        let on = flip
        _ = updateAutoplayMediaSettingsInteractively(postbox: LabAccount.account.postbox, { $0.withUpdatedLoopAnimatedStickers(on) }).start()
    }

    static func loom(_ variant: String) -> ScreenSide {
        guard let screen = LoomScreens.controller("stickers.installed", context: LabAccount.context!) as? LoomScreenController else { fatalError("stickers.installed is not a Loom screen") }
        return ScreenSide(controller: screen, content: screen, update: toggleLoop, applied: { [weak screen] in
            screen?.loomView?.hasPendingUpdate != true
        }, ready: { [weak screen] in
            guard let screen, let view = screen.loomView else { return true }
            return screen.didSetReady && !view.hasPendingUpdate && view.element(id: "pack-900000") != nil
        })
    }
}
