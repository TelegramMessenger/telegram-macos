import Cocoa
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum BusinessIntroLoomLibrary {
    static func make(context: any AccountContextProtocol, initial: Signal<(TelegramBusinessIntro?, TelegramMediaFile?), NoError>? = nil) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.businessIntro])
        let files = LoomStickerFiles()
        let images = BusinessIntroStickerImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let titleLimit: Int32 = context.appConfiguration.getGeneralValue("intro_title_length_limit", orElse: 32)
        let messageLimit: Int32 = context.appConfiguration.getGeneralValue("intro_description_length_limit", orElse: 70)
        let cachedIntro = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessIntro(id: context.peerId))
        let randomSticker = Signal<FoundStickerItem?, NoError>.single(nil) |> then(context.engine.stickers.randomGreetingSticker())

        libraries.implementSource("businessIntro.state") { _, _, update in
            let snapshots = initial ?? (combineLatest(cachedIntro, randomSticker) |> map { intro, random in
                if case let .known(value) = intro {
                    return (value, random?.file)
                }
                return (nil, random?.file)
            })
            let disposable = (snapshots |> deliverOnMainQueue).start(next: { intro, random in
                update(.record([
                    "ready": .bool(true),
                    "intro": intro.map { intro in
                        .record([
                            "title": .string(intro.title),
                            "text": .string(intro.text),
                            "sticker": intro.stickerFile.map { .string(files.register($0)) } ?? .null,
                        ])
                    } ?? .null,
                    "random": random.map { .string(files.register($0)) } ?? .null,
                    "titleLimit": .int(Int(titleLimit)),
                    "messageLimit": .int(Int(messageLimit)),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("businessIntro.thumbnail") { args, _, update in
            update(.null)
            guard let key = args.first?.asString, let file = files.file(key) else { return {} }
            return images.loadThumbnail(key: key, file: file, account: context.account, update: update)
        }
        var picker: (any BusinessStickerPicker)?
        var sendSelection: ((TelegramMediaFile) -> Void)?
        libraries.implementAction("businessIntro.openStickers") { args, call in
            guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args[0].text) else { return }
            let event = args[1].text
            sendSelection = { file in
                call.send(event, [.string(files.register(file))])
            }
            if picker == nil {
                picker = AppActions.perform(.businessMakeStickerPicker, context, { file in sendSelection?(file) })
            }
            picker?.showStickerPicker(for: anchor)
        }
        libraries.implementAction("businessIntro.save") { args, _ in
            let title = args[0].text
            let message = args[1].text
            let key = args[2].text
            let sticker = files.file(key)
            guard key.isEmpty || sticker != nil else { return }
            let intro = title.isEmpty && message.isEmpty && sticker == nil ? nil : TelegramBusinessIntro(title: title, text: message, stickerFile: sticker)
            _ = context.engine.accountData.updateBusinessIntro(intro: intro).startStandalone()
        }
        let media: LoomNativeControlFactory = { element, _ in
            guard files.file(element.style.image) != nil else { return nil }
            return BusinessIntroStickerPreview(files: files, size: element.frame.size, context: context)
        }
        return (libraries, media, images)
    }
}

private final class BusinessIntroStickerPreview: LoomNativeControl {
    private let sticker: (any BusinessStickerPreviewView)?
    private let fallbackView: NSView
    private let files: LoomStickerFiles
    private let context: any AccountContextProtocol
    private var currentFile: TelegramMediaFile?
    var view: NSView { sticker ?? fallbackView }

    init(files: LoomStickerFiles, size: CGSize, context: any AccountContextProtocol) {
        self.files = files
        self.context = context
        let rect = CGRect(origin: .zero, size: size)
        sticker = AppActions.perform(.businessMakeStickerPreviewView, context, rect)
        fallbackView = NSView(frame: rect)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let file = files.file(element.style.image), currentFile != file else { return }
        currentFile = file
        sticker?.updateBusinessSticker(file: file, size: element.frame.size, context: context)
    }
}

private final class BusinessIntroStickerImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private var name: String?
    private var frames: ValuePromise<CGImage?>?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func loadThumbnail(key: String, file: TelegramMediaFile, account: Account, update: @escaping (Value) -> Void) -> () -> Void {
        let name = "business-intro-thumbnail:" + key
        let frames = ValuePromise<CGImage?>(nil)
        self.name = name
        self.frames = frames

        let layer = InlineStickerItemLayer(account: account, file: file, size: CGSize(width: 25, height: 25), contentDidUpdate: { [weak frames] image in
            frames?.set(image)
        })
        let disposable = (frames.get() |> deliverOnMainQueue |> map { $0?.backingSize } |> distinctUntilChanged).start(next: { size in
            guard let size else { return }
            update(.record([
                "sticker": .string(key),
                "name": .string(name),
                "width": .double(size.width),
                "height": .double(size.height),
            ]))
        })
        layer.isPlayable = true
        return { [weak self] in
            disposable.dispose()
            layer.contentDidUpdate = nil
            layer.isPlayable = false
            if self?.frames === frames {
                self?.name = nil
                self?.frames = nil
            }
        }
    }

    func handles(_ name: String) -> Bool {
        name == self.name || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == self.name, let frames else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let disposable = (frames.get() |> deliverOnMainQueue).start(next: { update($0, false) })
        return LoomImageRequest { disposable.dispose() }
    }
}
