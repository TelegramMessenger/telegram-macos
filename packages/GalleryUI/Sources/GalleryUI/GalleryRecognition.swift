import Foundation
import GalleryRecognitionModel
import InputDataUI
import LoomCore
import OnDeviceSpeech
import SwiftSignalKit
import TelegramCore
import PlatformServices; import LoomSignalBridge; import FoundationUtils
import LoomUI
import TelegramTheme
import TelegramContext
import ColorPalette

func galleryTranslationAvailability(for text: String, context: any AccountContextProtocol) -> (language: String?, isAllowed: Bool) {
    let language = Translate.detectLanguage(for: text)
    let excluded = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode]).map(Translate.canonicalLanguageCode)
    return (language, language.map { !excluded.contains(Translate.canonicalLanguageCode($0)) } ?? true)
}

public final class GalleryRecognition {
    private let item: MGalleryPhotoItem
    private let disposable = MetaDisposable()
    private let translateDisposable = MetaDisposable()
    private let subjectDisposable = MetaDisposable()
    private let loadedDisposable = MetaDisposable()
    private var isFullImageLoaded: Bool = false
    
    public var openLink: ((String) -> Void)?
    
    private var result: AnyObject?
    private var translation: AnyObject?
    private var codes: [Any] = []
    private var selectedTextValue: String?
    private var subjectShown: (() -> Void)?
    private let images = LoomPickedImages(limit: 1)
    private let screen: LoomEmbeddedScreen

    public var view: LoomView { screen.view }

    public init?(_ item: MGalleryItem) {
        guard #available(macOS 10.15, *), let item = item as? MGalleryPhotoItem else {
            return nil
        }
        if let message = item.entry.message, message.isCopyProtected() {
            return nil
        }
        guard let environment = (item.context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.recognition", bundle: .module), environment: environment, account: nil,
                                              frame: .zero, images: images, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.item = item
        self.screen = screen
        screen.onEvent = { [weak self] name, arguments in
            self?.handle(name, arguments)
        }
        let postbox = item.context.account.postbox
        let mediaId = item.entry.mediaId
        let fullImageLoaded = item.path.get() |> take(1) |> map { _ in Void() }
        let image: Signal<TextRecognizing.Result?, TextRecognizing.Error> = combineLatest(item.image.get(), item.magnify.get(), item.appearValue, fullImageLoaded) |> castError(TextRecognizing.Error.self) |> mapToSignal { image, magnify, visible, _ in
            guard magnify == 1, visible, let renderedImage = image.image else { return .single(nil) }
            return TextRecognizing.recognize(renderedImage.nsImage._cgImage!, postbox: postbox, stableId: image.recognitionCacheId(for: mediaId)) |> map(Optional.init)
        } |> deliverOnMainQueue
        
        disposable.set(image.start(next: { [weak self] result in
            self?.applyResult(result)
        }))
        
        loadedDisposable.set((fullImageLoaded |> deliverOnMainQueue).start(next: { [weak self] in
            self?.isFullImageLoaded = true
        }))
    }

    @available(macOS 10.15, *)
    private func handle(_ name: String, _ arguments: [Value]) {
        switch name {
        case "selection":
            selectedTextValue = arguments.first?.asString
        case "openBarcode":
            if let barcode = barcode(arguments.first) {
                open(barcode)
            }
        case "barcodeMenu":
            if let barcode = barcode(arguments.first), let event = Platform.current.input.nativeEvent, let menu = barcodeMenu(barcode) {
                LoomMenuHost.present(menu, event: event, for: screen.view)
            }
        case "subjectShown":
            let shown = subjectShown
            subjectShown = nil
            shown?()
        default:
            break
        }
    }

    @available(macOS 10.15, *)
    private func barcode(_ index: Value?) -> TextRecognizing.Result.Barcode? {
        guard let index = index?.asInt, codes.indices.contains(index) else { return nil }
        return codes[index] as? TextRecognizing.Result.Barcode
    }

    @available(macOS 10.15, *)
    private func barcodeMenu(_ barcode: TextRecognizing.Result.Barcode) -> LoomMenuHost? {
        let link = barcode.link
        let items = LoomMenuHost.items("gallery.barcode.menu", bundle: .module, data: .bool(link != nil)) { [weak self] action in
            switch (action, link) {
            case let (.string("openLink"), link?):
                self?.openLink?(link)
            case let (.string("copyLink"), link?):
                self?.copy(link)
            case (.string("copyPayload"), nil):
                self?.copy(barcode.payload)
            default:
                break
            }
        }
        guard !items.isEmpty else { return nil }
        return LoomMenuHost.menu(items, presentation: darkPalette, betterInside: true)
    }

    deinit {
        disposable.dispose()
        translateDisposable.dispose()
        subjectDisposable.dispose()
        loadedDisposable.dispose()
    }
    
    @available(macOS 10.15, *)
    private func open(_ barcode: TextRecognizing.Result.Barcode) {
        if let link = barcode.link {
            openLink?(link)
        } else {
            copy(barcode.payload)
        }
    }
    
    private func copy(_ text: String) {
        Platform.current.pasteboard.copy(text)
        if let window = view.hostWindow {
            LoomAppUI.toast(L.context.alertCopied, for: window)
        }
    }
    
    public func prewarmSubjectLifting() {
        if #available(macOS 14.0, *), isFullImageLoaded {
            TextRecognizing.prewarmSubjectLifting()
        }
    }

    public var canLiftSubject: Bool {
        if #available(macOS 14.0, *) {
            return isFullImageLoaded
        } else {
            return false
        }
    }
    
    @available(macOS 14.0, *)
    private func liftSubject(at windowPoint: CGPoint?, completion: @escaping (TextRecognizing.Subject) -> Void) {
        let point = windowPoint.flatMap { normalizedPoint(fromWindow: $0) }
        let signal = item.image.get()
        |> take(1)
        |> mapToSignal { value -> Signal<TextRecognizing.Subject?, NoError> in
            guard let image = value.image?.nsImage._cgImage else { return .single(nil) }
            return TextRecognizing.liftSubject(image, at: point)
        }
        |> deliverOnMainQueue
        
        subjectDisposable.set(signal.start(next: { [weak self] subject in
            guard let self else {
                return
            }
            if let subject {
                self.subjectShown = { completion(subject) }
                let name = self.images.add(subject.image)
                let rect = subject.rect
                self.screen.handle("liftSubject", [.string(name), .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })])
            } else if let window = self.view.hostWindow {
                LoomAppUI.toast(L.gallery.subjectNotFound, for: window)
            }
        }))
    }
    
    public func copySubject(at windowPoint: CGPoint?) {
        guard #available(macOS 14.0, *) else {
            return
        }
        liftSubject(at: windowPoint, completion: { [weak self] subject in
            guard Platform.current.pasteboard.copyImage(PlatformImage(subject.image)) else { return }
            if let window = self?.view.hostWindow {
                LoomAppUI.toast(L.context.alertCopied, for: window)
            }
        })
    }
    
    public func sendSubjectAsSticker(at windowPoint: CGPoint?, send: @escaping (String) -> Void) {
        guard #available(macOS 14.0, *) else {
            return
        }
        liftSubject(at: windowPoint, completion: { subject in
            let signal: Signal<String?, NoError> = Signal { subscriber in
                subscriber.putNext(GalleryRecognition.writeSticker(subject))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            |> runOn(.concurrentDefaultQueue())
            |> deliverOnMainQueue
            
            _ = signal.start(next: { path in
                if let path {
                    send(path)
                }
            })
        })
    }
    
    @available(macOS 14.0, *)
    private static func writeSticker(_ subject: TextRecognizing.Subject) -> String? {
        guard let data = subject.stickerData() else {
            return nil
        }
        let path = NSTemporaryDirectory() + "subject_sticker_\(arc4random64()).webp"
        do {
            try data.write(to: URL(fileURLWithPath: path))
        } catch {
            return nil
        }
        return path
    }
    @available(macOS 10.15, *)
    public func canTranslate() -> Bool {
        guard let result = result as? TextRecognizing.Result, case let .finish(_, text, _) = result else { return false }
        return galleryTranslationAvailability(for: text.map(\.text).joined(separator: "\n"), context: item.context).isAllowed
    }

    @available(macOS 10.15, *)
    func toggleTranslate() {
        guard let result = result as? TextRecognizing.Result else { return }
        guard translation == nil else {
            applyResult(result)
            return
        }

        if case let .finish(image, text, _) = result {
            let toLang = Translate.normalizeLanguageCode(appAppearance.languageCode)
            let blocks = text.map(\.text)
            let request = RecognitionOverlay.request(blocks)
            let entities = request.ranges.map { MessageTextEntity(range: $0, type: .BlockQuote(isCollapsed: false)) }
            let signal: Signal<(result: String, entities: [MessageTextEntity])?, TranslationError>
            signal = item.context.engine.messages.translate(text: request.text, toLang: toLang, entities: entities) |> mapToSignal { value in
                .single(value.map { result in
                    (result.0, result.1.filter { entity in
                        if case .BlockQuote = entity.type { return true }
                        return false
                    })
                })
            } |> deliverOnMainQueue

            translateDisposable.set(signal.startStrict(next: { [weak self] translated in
                guard let translated,
                      let items = RecognitionOverlay.translations(of: blocks, result: translated.result, ranges: translated.entities.map(\.range)) else {
                    self?.applyResult(result)
                    return
                }
                let texts = items.map { TextRecognizing.TranslateResult.Value(text: $0.text, detected: text[$0.index]) }
                let filtered = items.map { text[$0.index] } + text.dropFirst(translated.entities.count)
                self?.applyResult(result, translate: .success(translated: texts, original: .finish(image: image, text: filtered, barcodes: [])))
            }, error: { [weak self] _ in
                self?.applyResult(result)
            }))
        }
        applyResult(result, translate: .progress(result))
    }

    public func hasTranslation() -> Bool {
        return translation != nil
    }
    
    
    @available(macOS 10.15, *)
    private func applyResult(_ result: TextRecognizing.Result?, translate: TextRecognizing.TranslateResult? = nil) {
        self.result = result as AnyObject?
        self.translation = translate as AnyObject?
        self.codes = result?.barcodes ?? []
        screen.handle("result", [GalleryRecognitionValues.result(result), GalleryRecognitionValues.translation(translate)])
        
        if translate == nil {
            self.translateDisposable.set(nil)
        }
    }
    
    private func normalizedPoint(fromWindow windowPoint: CGPoint) -> CGPoint? {
        RecognitionOverlay.normalizedPoint(view.convert(windowPoint, from: nil), in: view.bounds, flipped: view.isFlipped)
    }

    public func hitsControl(at windowPoint: CGPoint) -> Bool {
        return screen.view.interactiveElement(at: screen.view.convert(windowPoint, from: nil)) != nil
    }

    public var hasRecognition: Bool {
        return result != nil
    }

    public var hasSelectedText: Bool {
        return selectedTextValue != nil
    }

    public func cancelSelection() {
        screen.handle("cancelSelection")
    }

    public func copySelectedText() -> Bool {
        guard let selectedText = selectedTextValue else {
            return false
        }
        let pasteboard = Platform.current.pasteboard
        pasteboard.clearContents()
        pasteboard.setString(selectedText, forType: .string)
        return true
    }

    public var selectedText: String? {
        return selectedTextValue
    }
}

@available(macOS 10.15, *)
private enum GalleryRecognitionValues {
    static func point(_ point: CGPoint) -> Value {
        return .list([.double(Double(point.x)), .double(Double(point.y))])
    }

    static func block(_ block: TextRecognizing.Result.Detected) -> Value {
        return .record(LoomRecord(["text": .string(block.text), "tl": point(block.topLeft), "tr": point(block.topRight), "br": point(block.bottomRight), "bl": point(block.bottomLeft)]))
    }

    static func code(_ code: TextRecognizing.Result.Barcode) -> Value {
        return .record(LoomRecord(["payload": .string(code.payload), "link": code.link.map(Value.string) ?? .null,
                                   "tl": point(code.topLeft), "tr": point(code.topRight), "br": point(code.bottomRight), "bl": point(code.bottomLeft)]))
    }

    static func result(_ result: TextRecognizing.Result?) -> Value {
        switch result {
        case nil:
            return .null
        case let .progress(progress):
            return .record(LoomRecord(["progress": .double(progress.isNaN ? 1 : progress)]))
        case let .finish(_, text, barcodes):
            return .record(LoomRecord(["blocks": .list(text.map(block)), "barcodes": .list(barcodes.map(code))]))
        }
    }

    static func translation(_ translation: TextRecognizing.TranslateResult?) -> Value {
        switch translation {
        case nil:
            return .null
        case let .progress(result):
            return .record(LoomRecord(["blocks": .list(blocks(result).map(block))]))
        case let .success(translated, original):
            return .record(LoomRecord(["blocks": .list(blocks(original).map(block)), "texts": .list(translated.map { .string($0.text) })]))
        }
    }

    private static func blocks(_ result: TextRecognizing.Result) -> [TextRecognizing.Result.Detected] {
        if case let .finish(_, text, _) = result {
            return text
        }
        return []
    }
}
