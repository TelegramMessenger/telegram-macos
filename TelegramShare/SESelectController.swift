import ImageDecodeXPC
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Localization
import Postbox
import InAppSettings
import ObjcUtils
import TelegramThemeShare
import LoomCore
import LoomUI

class ShareObject {
    let context: AccountContext
    let shareContext: NSExtensionContext

    var threadIds: [PeerId: Int32] = [:]

    init(_ context: AccountContext, _ shareContext: NSExtensionContext) {
        self.context = context
        self.shareContext = shareContext
    }

    private let progressView = SEModalProgressView()

    func perform(to entries: [PeerId], view: NSView, comment: String) {

        var signals: [Signal<Float, NoError>] = []

        var k: Int = 0
        let total = shareContext.inputItems.reduce(0) { (current, item) -> Int in
            if let item = item as? NSExtensionItem {
                if let _ = item.attributedContentText?.string {
                    return current + 1
                } else if let attachments = item.attachments {
                    return current + attachments.count
                }
            }
            return current
        }

        func requestIfNeeded() {
            Queue.mainQueue().async {
                if k == total {
                    self.progressView.frame = view.bounds
                    view.addSubview(self.progressView)

                    self.progressView.layer?.animateAlpha(from: 0, to: 1, duration: 0.35)

                    let signal = combineLatest(signals) |> deliverOnMainQueue

                    let disposable = signal.start(next: { states in

                        let progress = states.reduce(0, { (current, value) -> Float in
                            return current + value
                        })

                        self.progressView.set(progress: CGFloat(min(progress / Float(total), 1)))
                    }, completed: {
                        self.progressView.markComplete()
                        delay(2.0, closure: {
                            self.shareContext.completeRequest(returningItems: nil, completionHandler: nil)
                        })
                    })

                    self.progressView.cancelImpl = {
                        self.cancel()
                        disposable.dispose()
                    }

                }
            }
        }

        for peerId in entries {
            let threadId = threadIds[peerId]

            if !comment.isEmpty {
                signals.append(self.sendText(comment, to: peerId, threadId: threadId))
            }

            for j in 0 ..< shareContext.inputItems.count {
                if let item = shareContext.inputItems[j] as? NSExtensionItem {
                    if let text = item.attributedContentText?.string {
                        signals.append(sendText(text, to: peerId, threadId: threadId))
                        k += 1
                        requestIfNeeded()
                    } else if let attachments = item.attachments {

                        for i in 0 ..< attachments.count {
                            attachments[i].loadItem(forTypeIdentifier: kUTTypeURL as String, options: nil, completionHandler: { (coding, error) in
                                if let url = coding as? URL {
                                    if !url.isFileURL {
                                        signals.append(self.sendText(url.absoluteString, to: peerId, threadId: threadId))
                                    } else {
                                        signals.append(self.sendMedia(url, to: peerId, threadId: threadId))
                                    }
                                    k += 1
                                } else if let data = coding as? Data, let string = String(data: data, encoding: .utf8), let url = URL(string: string) {
                                    if !url.isFileURL {
                                        signals.append(self.sendText(url.absoluteString, to: peerId, threadId: threadId))
                                    } else {
                                        signals.append(self.sendMedia(url, to: peerId, threadId: threadId))
                                    }
                                    k += 1
                                }
                                requestIfNeeded()
                            })
                            if k != total {
                                attachments[i].loadDataRepresentation(forTypeIdentifier: kUTTypeImage as String, completionHandler: { (data, error) in
                                    if let data = data {
                                        signals.append(self.sendMedia(nil, data, to: peerId, threadId: threadId))
                                        k += 1
                                        requestIfNeeded()
                                    }
                                })
                            }
                        }
                    }
                }
            }
        }

    }

    private let queue: Queue = Queue(name: "proccessShareFilesQueue")

    private func prepareMedia(_ path: URL?, _ pasteData: Data? = nil) -> Signal<StandaloneMedia, NoError> {
        return Signal { subscriber in
            let data = pasteData ?? (path != nil ? try? Data(contentsOf: path!) : nil)
            if let data = data {
                let mimeType = path.map { MIMEType($0.path) } ?? "application/octet-stream"
                let fileName = path?.lastPathComponent ?? "Unnamed.file"
                let wantsImage = path == nil || (mimeType.hasPrefix("image/") && !mimeType.hasSuffix("gif"))
                if wantsImage {
                    let options = NSMutableDictionary()
                    options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
                    options.setValue(1280 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                    options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                    if let imageSource = remoteImageSourceCreateWithData(data as CFData, nil),
                       let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options),
                       let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.83]) {
                        subscriber.putNext(StandaloneMedia.image(jpeg))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    Logger.shared.log("ShareImageDecode", "Image preparation unavailable; sending original bytes as a file")
                }
                subscriber.putNext(StandaloneMedia.file(data: data, mimeType: mimeType, attributes: [.FileName(fileName: fileName)]))
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(queue)
    }

    private func sendMedia(_ path: URL?, _ data: Data? = nil, to peerId: PeerId, threadId: Int32?) -> Signal<Float, NoError> {
        return Signal<Float, NoError>.single(0) |> then(prepareMedia(path, data) |> mapToSignal { media -> Signal<Float, NoError> in
            return standaloneSendMessage(account: self.context.account, peerId: peerId, text: "", attributes: [], media: media, replyToMessageId: nil, threadId: threadId) |> `catch` { _ in return .complete() }
        })
    }

    private func sendText(_ text: String, to peerId: PeerId, threadId: Int32?) -> Signal<Float, NoError> {
        return Signal<Float, NoError>.single(0) |> then(standaloneSendMessage(account: context.account, peerId: peerId, text: text, attributes: [], media: nil, replyToMessageId: nil, threadId: threadId) |> `catch` { _ in return .complete() } |> map { _ in return 1 })
    }

    func cancel() {
        let cancelError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)
        shareContext.cancelRequest(withError: cancelError)
    }
}

class SESelectController: ViewController {
    private let share: ShareObject
    private var library: ShareExtensionLoomLibrary?
    private var libraries: LoomLibraries?
    private var loomView: LoomView?
    private var disappeared = false

    init(_ share: ShareObject) {
        self.share = share
        super.init(frame: NSMakeRect(0, 0, 300, 400))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        backgroundColor = theme.colors.background

        let library = ShareExtensionLoomLibrary(share: share, onReady: { [weak self] in
            self?.readyOnce()
        })
        library.hostView = view
        let libraries = library.makeLibraries()
        self.library = library
        self.libraries = libraries

        if let document = ShareExtensionDocumentLoader.cached() {
            mountLoomView(document, library: library, libraries: libraries)
            return
        }

        let bundle = Bundle(for: ShareViewController.self)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let document = ShareExtensionDocumentLoader.load(bundle: bundle, libraries: libraries)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.disappeared else { return }
                if let document {
                    self.mountLoomView(document, library: library, libraries: libraries)
                } else {
                    self.readyOnce()
                }
            }
        }
    }

    private func mountLoomView(_ document: Document, library: ShareExtensionLoomLibrary, libraries: LoomLibraries) {
        let uiContext = shareExtensionLoomContext(theme, libraries: libraries)
        let loomView = LoomView(
            document: document,
            context: uiContext,
            frame: view.bounds,
            images: library.images,
            media: library.makeMediaFactory(),
            trust: .app
        )
        loomView.mediaMeasure = library.makeMediaMeasure()
        loomView.autoresizingMask = [.width, .height]
        library.loomView = loomView
        self.loomView = loomView
        view.addSubview(loomView)
        loomView.updateNow()
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        loomView?.frame = view.bounds
    }

    override func updateLocalizationAndTheme(theme presentation: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: presentation)
        backgroundColor = theme.colors.background
        guard let loomView, let libraries, let telegramTheme = presentation as? TelegramPresentationTheme else {
            return
        }
        loomView.update(theme: shareExtensionLoomContext(telegramTheme, libraries: libraries))
    }

    override var canBecomeResponder: Bool {
        return true
    }

    override func becomeFirstResponder() -> Bool? {
        return false
    }

    override func firstResponder() -> NSResponder? {
        return loomView?.textInputResponder(id: "search")
    }

    override func escapeKeyAction() -> KeyHandlerResult {
        if loomView?.handle("escapePressed") == true {
            return .invoked
        }
        share.cancel()
        return .invoked
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        disappeared = true
        loomView?.removeFromSuperview()
        loomView = nil
    }
}
