import ChatCore
import EntertainmentUI
import Foundation
import FoundationUtils
import ImageCanvasUI
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

func installImageCanvasActions() {
    AppActions.register(.imageCanvasMakeStickerPicker) { context, _ in ImageCanvasStickerPickerImpl(context: context) }
}

private final class ImageCanvasEntertainment {
    private static var cached: ImageCanvasEntertainment?

    let entertainment: LoomScreenHost
    let chatInteraction: ChatInteraction
    private weak var context: (any AccountContextProtocol)?
    private let accountsDisposable = MetaDisposable()

    private init(context: any AccountContextProtocol) {
        self.context = context
        self.chatInteraction = ChatInteraction(chatLocation: .peer(EnginePeer.Id(0)), context: context)
        self.entertainment = EntertainmentPanel.screen(context: context, presentation: darkAppearance)
        EntertainmentPanel.binding(self.entertainment)?.update(with: chatInteraction)
    }

    deinit {
        accountsDisposable.dispose()
    }

    static func get(_ context: any AccountContextProtocol) -> ImageCanvasEntertainment {
        if let cached = cached, cached.context === context {
            return cached
        }
        let value = ImageCanvasEntertainment(context: context)
        cached = value
        let accountId = context.account.id
        value.accountsDisposable.set((context.sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak value] accounts in
            if accounts.primary?.id != accountId, let value, cached === value {
                cached = nil
            }
        }))
        return value
    }
}

private final class ImageCanvasStickerPickerImpl: EditImageCanvasStickerPicker {
    private let context: any AccountContextProtocol
    private let entertainment: LoomScreenHost
    private let disposable = MetaDisposable()
    private let dragDisposable = MetaDisposable()
    private let visibilityDisposable = MetaDisposable()
    var visibilityChanged: ((Bool) -> Void)?

    init(context: any AccountContextProtocol) {
        self.context = context
        self.entertainment = ImageCanvasEntertainment.get(context).entertainment
        visibilityDisposable.set((entertainment.viewOnStage |> deliverOnMainQueue).start(next: { [weak self] isShown in
            self?.visibilityChanged?(isShown)
        }))
    }

    deinit {
        disposable.dispose()
        dragDisposable.dispose()
        visibilityDisposable.dispose()
        let interactions = EntertainmentPanel.binding(entertainment)?.interactions
        interactions?.sendSticker = { _, _, _, _ in }
        interactions?.sendAnimatedEmoji = { _, _, _, _, _ in }
        interactions?.sendEmoji = { _, _ in }
        interactions?.sendGIF = { _, _, _ in }
        interactions?.dragItem = nil
    }

    func show(for control: LoomPresentationHost, select: @escaping (EditImageCanvasStickerPick) -> Void, drag: @escaping (EditImageCanvasStickerDrag) -> Void) {
        let interactions = EntertainmentPanel.binding(entertainment)?.interactions
        let pick: (EntertainmentDragItem) -> Void = { [weak self] item in
            guard let self else { return }
            self.pick(item, disposable: self.disposable, select: select)
            self.entertainment.closePopover()
        }
        interactions?.sendSticker = { file, _, _, _ in pick(.file(file)) }
        interactions?.sendAnimatedEmoji = { item, _, _, _, _ in pick(.file(item.file._parse())) }
        interactions?.sendEmoji = { emoji, _ in pick(.emoji(emoji)) }
        interactions?.sendGIF = { file, _, _ in pick(.file(file)) }
        var dragImage: LoomPixelImage?
        var isDragging = false
        interactions?.dragItem = { [weak self] item, image, phase in
            guard let self else {
                return
            }
            switch phase {
            case let .moved(point):
                if let image = image {
                    dragImage = image
                }
                if !isDragging {
                    isDragging = true
                    drag(.moved(dragImage, point))
                    self.pick(item, disposable: self.dragDisposable, select: { pick in
                        if isDragging {
                            dragImage = pick.image
                            drag(.preview(pick))
                        }
                    })
                } else {
                    drag(.moved(dragImage, point))
                }
            case let .ended(point):
                isDragging = false
                dragImage = nil
                self.dragDisposable.set(nil)
                drag(.ended)
                self.pick(item, disposable: self.disposable, select: { pick in
                    drag(.dropped(pick, point))
                })
            }
        }
        let inset = CGPoint(x: floor((control.bounds.width - entertainment.frame.width) / 2) - 7, y: 0)
        LoomPopovers.show(entertainment, for: control, inset: inset, isStatic: true)
    }

    func close() {
        entertainment.closePopover()
    }

    private func pick(_ item: EntertainmentDragItem, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        switch item {
        case let .emoji(emoji):
            if let image = editImageCanvasEmojiImage(emoji) {
                select(EditImageCanvasStickerPick(image: image, fileId: nil))
            }
        case let .file(file):
            if file.isAnimated && file.isVideo && !file.isVideoSticker {
                renderGif(file, disposable: disposable, select: select)
            } else {
                render(file, disposable: disposable, select: select)
            }
        }
    }

    private func renderGif(_ file: TelegramMediaFile, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        let fileId = file.fileId.id
        let fetch = freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start()
        let signal = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(resourcesQueue) |> map { data -> EditImageCanvasStickerPick? in
            guard let image = editImageCanvasVideoPreview(path: data.storagePath) else {
                return nil
            }
            return EditImageCanvasStickerPick(image: image, fileId: fileId, animation: EditImageCanvasStickerAnimation(kind: .video, path: data.storagePath))
        }
        let disposableSet = DisposableSet()
        disposableSet.add(fetch)
        disposableSet.add((signal |> deliverOnMainQueue).start(next: { pick in
            if let pick = pick {
                select(pick)
            }
        }))
        disposable.set(disposableSet)
    }

    private func render(_ file: TelegramMediaFile, disposable: MetaDisposable, select: @escaping (EditImageCanvasStickerPick) -> Void) {
        let fileId = file.fileId.id
        let isVideo = file.fileName == "webm-preview" || file.isVideoSticker
        let animationKind: EditImageCanvasStickerAnimation.Kind? = file.mimeType == "image/webp" ? nil : (isVideo ? .webm : .lottie)
        let image = imageCanvasStickerPreview(account: context.account, file: file)
        let animation: Signal<EditImageCanvasStickerAnimation?, NoError>
        if let animationKind = animationKind {
            animation = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> map { data in
                return EditImageCanvasStickerAnimation(kind: animationKind, path: data.storagePath)
            }
        } else {
            animation = .single(nil)
        }
        disposable.set((combineLatest(image, animation) |> take(1) |> deliverOnMainQueue).start(next: { image, animation in
            if let image = image {
                select(EditImageCanvasStickerPick(image: image, fileId: fileId, animation: animation))
            }
        }))
    }
}

public func imageCanvasStickerPreview(account: Account, file: TelegramMediaFile,
                                      size: CGSize = CGSize(width: 1024, height: 1024)) -> Signal<LoomPixelImage?, NoError> {
    let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
    let reference = FileMediaReference.standalone(media: file)
    let signal: Signal<ImageDataTransformation, NoError>
    if file.mimeType == "image/webp" {
        signal = chatMessageSticker(engine: TelegramEngine(account: account), file: reference, small: false, scale: 1.0, fetched: true)
    } else {
        let isVideo = file.fileName == "webm-preview" || file.isVideoSticker
        signal = chatMessageAnimatedSticker(engine: TelegramEngine(account: account), file: reference, small: false, scale: 1.0, size: aspectSize,
            fetched: true, thumbAtFrame: 0, isVideo: isVideo)
    }
    let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: aspectSize, scale: 1.0)
    return signal |> filter { $0.data.fullSizeComplete } |> map { data -> LoomPixelImage? in
        return data.execute(arguments, data.data)?.makeImage()
    } |> filter { $0 != nil } |> take(1)
}
