import ImageDecodeXPC
import Cocoa
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import TelegramThemeShare
import LoomCore
import LoomUI

class ShareObject {
    let context: AccountContext
    let shareContext: NSExtensionContext

    var threadIds: [EnginePeer.Id: Int32] = [:]

    init(_ context: AccountContext, _ shareContext: NSExtensionContext) {
        self.context = context
        self.shareContext = shareContext
    }

    private var progress: ShareUploadProgress?
    private let failed = Atomic<Bool>(value: false)

    func perform(to entries: [EnginePeer.Id], view: NSView, comment: String) {

        _ = failed.swap(false)
        var signals: [Signal<Float, NoError>] = []

        var k: Int = 0
        let total = entries.count * shareContext.inputItems.reduce(0) { (current, item) -> Int in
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
                    let upload = self.progress ?? ShareUploadProgress(frame: view.bounds)
                    self.progress = upload
                    if let uploadView = upload.view {
                        uploadView.frame = view.bounds
                        view.addSubview(uploadView)
                    }

                    let signal = combineLatest(signals) |> deliverOnMainQueue

                    let disposable = signal.start(next: { states in

                        let progress = states.reduce(0, { (current, value) -> Float in
                            return current + value
                        })

                        upload.set(progress: Double(min(progress / Float(total), 1)))
                    }, completed: {
                        if self.failed.with({ $0 }) {
                            upload.markFailed()
                            return
                        }
                        upload.markComplete()
                        delay(2.0, closure: {
                            self.shareContext.completeRequest(returningItems: nil, completionHandler: nil)
                        })
                    })

                    upload.cancelImpl = {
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

                        for attachment in attachments {
                            ShareAttachmentLoader.load(attachment, completion: { loaded in
                                switch loaded {
                                case let .webURL(url):
                                    signals.append(self.sendText(url.absoluteString, to: peerId, threadId: threadId))
                                    k += 1
                                case let .fileURL(url):
                                    signals.append(self.sendMedia(url, to: peerId, threadId: threadId))
                                    k += 1
                                case let .image(data):
                                    signals.append(self.sendMedia(nil, data, to: peerId, threadId: threadId))
                                    k += 1
                                case nil:
                                    _ = self.failed.swap(true)
                                    k += 1
                                }
                                requestIfNeeded()
                            })
                        }
                    }
                }
            }
        }

    }

    private let queue: Queue = Queue(name: "proccessShareFilesQueue")

    private func prepareMedia(_ path: URL?, _ pasteData: Data? = nil) -> Signal<StandaloneMedia, StandaloneSendMessageError> {
        return Signal { subscriber in
            let data = pasteData ?? (path != nil ? try? Data(contentsOf: path!) : nil)
            if let data = data {
                let mimeType = path.map { MIMEType($0.path) } ?? "application/octet-stream"
                let fileName = path?.lastPathComponent ?? "Unnamed.file"
                let wantsImage = path == nil || (mimeType.hasPrefix("image/") && !mimeType.hasSuffix("gif"))
                if wantsImage {
                    if let jpeg = ShareImagePreparation.photoJPEG(from: data) {
                        subscriber.putNext(StandaloneMedia.image(jpeg))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    Logger.shared.log("ShareImageDecode", "Image preparation unavailable; sending original bytes as a file")
                }
                subscriber.putNext(StandaloneMedia.file(data: data, mimeType: mimeType, attributes: [.FileName(fileName: fileName)]))
            } else {
                subscriber.putError(.generic)
                return EmptyDisposable
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(queue)
    }

    private func sendMedia(_ path: URL?, _ data: Data? = nil, to peerId: EnginePeer.Id, threadId: Int32?) -> Signal<Float, NoError> {
        let sent: Signal<Float, StandaloneSendMessageError> = prepareMedia(path, data) |> mapToSignal { media in
            return standaloneSendMessage(account: self.context.account, peerId: peerId, text: "", attributes: self.topicAttributes(peerId, threadId: threadId), media: media, replyToMessageId: nil)
        }
        return tracked(sent)
    }

    private func sendText(_ text: String, to peerId: EnginePeer.Id, threadId: Int32?) -> Signal<Float, NoError> {
        return tracked(standaloneSendMessage(account: context.account, peerId: peerId, text: text, attributes: topicAttributes(peerId, threadId: threadId), media: nil, replyToMessageId: nil) |> map { _ in return 1 })
    }

    private func topicAttributes(_ peerId: EnginePeer.Id, threadId: Int32?) -> [ReplyMessageAttribute] {
        guard let threadId, threadId != 1 else { return [] }
        return [ReplyMessageAttribute(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: threadId), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)]
    }

    private func tracked(_ sent: Signal<Float, StandaloneSendMessageError>) -> Signal<Float, NoError> {
        let failed = self.failed
        return Signal<Float, NoError>.single(0) |> then(sent |> `catch` { _ -> Signal<Float, NoError> in
            _ = failed.swap(true)
            return .complete()
        })
    }

    func cancel() {
        let cancelError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)
        shareContext.cancelRequest(withError: cancelError)
    }
}

final class SESelectController {
    private let share: ShareObject
    private var library: ShareExtensionLoomLibrary?
    private(set) var view: LoomView?
    let ready = Promise<Bool>()
    private var readyPending = false
    private var readyDelivered = false
    private var loaded = false

    init(_ share: ShareObject) {
        self.share = share
    }

    func load(frame: NSRect) {
        guard !loaded else { return }
        loaded = true

        let library = ShareExtensionLoomLibrary(share: share, onReady: { [weak self] in
            self?.readyOnce()
        })
        let libraries = library.makeLibraries()
        self.library = library

        if let document = ShareExtensionDocumentLoader.cached() {
            mountLoomView(document, frame: frame, library: library, libraries: libraries)
            return
        }

        let bundle = Bundle(for: SESelectController.self)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let document = ShareExtensionDocumentLoader.load(bundle: bundle, libraries: libraries)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let document {
                    self.mountLoomView(document, frame: frame, library: library, libraries: libraries)
                } else {
                    self.mountLoomView(Document(state: [], exprs: [], nodes: []), frame: frame, library: library, libraries: libraries)
                    self.view?.backgroundToken = "card"
                    self.readyOnce()
                }
            }
        }
    }

    func appear(animated: Bool) {
        _ = view?.handle("appear", [.bool(animated)])
    }

    private func readyOnce() {
        readyPending = true
        guard view != nil, !readyDelivered else { return }
        readyDelivered = true
        ready.set(.single(true))
    }

    private func mountLoomView(_ document: Document, frame: NSRect, library: ShareExtensionLoomLibrary, libraries: LoomLibraries) {
        let uiContext = shareExtensionLoomContext(theme, libraries: libraries)
        let loomView = LoomView(
            document: document,
            context: uiContext,
            initialState: ["commentFontSize": .double(Double(theme.fontSize))],
            frame: frame,
            images: library.images,
            media: library.makeMediaFactory(),
            trust: .app
        )
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        library.loomView = loomView
        self.view = loomView
        loomView.updateNow()
        if readyPending {
            readyOnce()
        }
    }
}
