import Cocoa
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

enum ChatLoomDrawnInvoiceImages {
    static let prefix = "chatrichinvoice:"
    static let limit = 256

    private struct Entry {
        let signal: (Account) -> Signal<ImageDataTransformation, NoError>
        let arguments: TransformImageArguments
        let fetch: ((Account) -> Disposable)?
    }

    private static var entries: [String: Entry] = [:]
    private static let queue = Queue(name: "org.telegram.loom.invoice", qos: .userInitiated)

    static func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    private static func register(_ name: String, _ entry: Entry) -> String {
        let full = prefix + name
        if entries.count >= limit, entries[full] == nil { entries.removeAll(keepingCapacity: true) }
        entries[full] = entry
        return full
    }

    static func key(_ message: Message, arguments: TransformImageArguments) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)_\(Int(arguments.boundingSize.width * 100))x\(Int(arguments.boundingSize.height * 100))"
    }

    static func photo(_ photo: TelegramMediaWebFile, message: Message, arguments: TransformImageArguments) -> String {
        let reference = MediaResourceReference.media(media: AnyMediaReference.message(message: MessageReference(message), media: photo), resource: photo.resource)
        let peerId = message.id.peerId
        return register("photo_" + key(message, arguments: arguments) + "_" + photo.resource.id.stringRepresentation, Entry(signal: { account in
            chatMessageWebFilePhoto(account: account, photo: photo, scale: System.backingScale)
        }, arguments: arguments, fetch: { account in
            fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .image, reference: reference).start()
        }))
    }

    static func preview(_ immediateThumbnailData: Data?, message: Message, arguments: TransformImageArguments) -> String {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
        let digest = immediateThumbnailData.map { "\($0.count)_\($0.hashValue)" } ?? "none"
        return register("preview_" + key(message, arguments: arguments) + "_" + digest, Entry(signal: { account in
            chatMessagePhoto(account: account, imageReference: .standalone(media: photo), scale: System.backingScale)
        }, arguments: arguments, fetch: nil))
    }

    static func load(_ name: String, account: Account, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let entry = entries[name] else {
            update(nil, false)
            return nil
        }
        let arguments = entry.arguments
        let queue = self.queue
        let disposable = DisposableSet()
        disposable.add((entry.signal(account) |> deliverOn(queue)).start(next: { data in
            let empty = data.data.thumbnailData == nil && data.data.fullSizeData == nil
            let final = data.data.fullSizeComplete
            let render = {
                let image = empty ? nil : data.execute(arguments, data.data)?.generateImage()
                if image != nil || final {
                    Queue.mainQueue().async { update(image, false) }
                }
            }
            if let prepare = data.prepare, !empty {
                prepare(arguments, data.data) { queue.async(render) }
            } else {
                render()
            }
        }))
        if let fetch = entry.fetch {
            disposable.add(fetch(account))
        }
        return LoomImageRequest { disposable.dispose() }
    }
}

enum ChatLoomDrawnInvoice {
    static let buttonSize = NSMakeSize(80, 32)
    static let buttonImageX: CGFloat = 10
    static let buttonPadding: CGFloat = 20
    static let buttonColor = NSColor(rgb: 0x000000, alpha: 0.3)
    private static var buttonLayouts: [String: TextViewLayout] = [:]

    static func buttonLayout(_ text: String) -> TextViewLayout {
        let key = "\(text)|\(System.backingScale)"
        if let cached = buttonLayouts[key] { return cached }
        if buttonLayouts.count >= 64 { buttonLayouts.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: text, color: .white, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        buttonLayouts[key] = layout
        return layout
    }

    static func lockImage() -> CGImage {
        theme.icons.extend_content_lock
    }

    static func buttonFrame(_ text: String, bounds: NSSize) -> CGRect {
        let layout = buttonLayout(text)
        let lock = lockImage().backingSize
        let size = NSMakeSize(layout.layoutSize.width + buttonPadding + lock.width, buttonSize.height)
        return CGRect(x: round((bounds.width - size.width) / 2), y: round((bounds.height - size.height) / 2), width: size.width, height: size.height)
    }

    struct Card {
        let message: Message
        let media: TelegramMediaInvoice
        let arguments: TransformImageArguments?
        let paymentText: String?
        let text: ChatDrawnSelectableText
        let textLines: Bool
        let contentSize: CGSize
        let originShift: CGFloat
        let elementsContentInset: CGFloat
        let innerInset: CGFloat
    }

    static func contentOrigin(_ card: Card, content: CGRect) -> CGPoint {
        CGPoint(x: content.minX + card.originShift, y: content.minY)
    }

    static func draw(_ card: Card, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let message = card.message
        let media = card.media
        let origin = contentOrigin(card, content: chrome.content)
        chrome.anchor("invoice", CGRect(origin: origin, size: card.contentSize))
        var topMaxY: CGFloat?
        var extendedButton: TextViewLayout?
        var buttonOrigin: CGPoint = .zero

        if let extended = media.extendedMedia, let arguments = card.arguments {
            guard case let .preview(_, immediateThumbnailData, _) = extended else { return nil }
            let bounds = CGRect(origin: origin, size: arguments.boundingSize)
            guard ChatLoomDrawnChrome.valid(bounds) else { return nil }
            let name = ChatLoomDrawnInvoiceImages.preview(immediateThumbnailData, message: message, arguments: arguments)
            let text = card.paymentText ?? ""
            let localButton = buttonFrame(text, bounds: arguments.boundingSize)
            let button = localButton.offsetBy(dx: origin.x, dy: origin.y)
            let corners = arguments.corners
            var dust = ChatLoomDrawnElement.rect("invoiceDust", bounds, color: buttonColor)
            dust.custom = "invoiceDust"
            dust.corners = .init(corners.topLeft.corner, corners.topRight.corner, corners.bottomLeft.corner, corners.bottomRight.corner)
            dust.extra = [
                "buttonX": .double(localButton.minX),
                "buttonY": .double(localButton.minY),
                "buttonWidth": .double(localButton.width),
                "buttonHeight": .double(localButton.height),
            ]
            guard chrome.element(.source("invoicePreview", name, bounds, mode: "stretch")),
                  chrome.element(dust) else { return nil }
            let lock = lockImage()
            let lockSize = lock.backingSize
            let lockFrame = CGRect(x: button.minX + buttonImageX, y: button.minY + round((button.height - lockSize.height) / 2), width: lockSize.width, height: lockSize.height)
            var lockElement = ChatLoomDrawnGeneratedImages.element("invoiceLock", lock, lockFrame)
            lockElement.overlay = true
            guard chrome.element(lockElement) else { return nil }
            let layout = buttonLayout(text)
            extendedButton = layout
            buttonOrigin = CGPoint(x: lockFrame.maxX, y: button.minY + round((button.height - layout.layoutSize.height) / 2))
            chrome.anchor("invoice:media", bounds)
            chrome.anchor("invoice:pay", button)
            topMaxY = bounds.height
        } else if media.extendedMedia == nil, let photo = media.photo, let arguments = card.arguments {
            let bounds = CGRect(origin: origin, size: arguments.boundingSize)
            guard ChatLoomDrawnChrome.valid(bounds) else { return nil }
            let name = ChatLoomDrawnInvoiceImages.photo(photo, message: message, arguments: arguments)
            guard chrome.element(.source("invoicePhoto", name, bounds, mode: "stretch")) else { return nil }
            chrome.anchor("invoice:media", bounds)
            topMaxY = bounds.height
        }

        let textPoint = CGPoint(x: origin.x + card.elementsContentInset, y: origin.y + (topMaxY.map { $0 + card.innerInset } ?? 0))
        let body: ChatLoomTextBubble.Text
        if card.textLines {
            guard let text = chrome.body(card.text, at: textPoint) else { return nil }
            body = text
            if let extendedButton {
                guard chrome.add("ip", extendedButton, at: buttonOrigin) != nil else { return nil }
            }
        } else if let extendedButton, let text = chrome.body(extendedButton, at: buttonOrigin) {
            body = text
        } else {
            return nil
        }
        return chrome.bubble(body: body)
    }

    static func corpusMedia(_ i: Int32, chat: PeerId) -> [Media] {
        let photo: TelegramMediaWebFile? = i % 2 == 0
            ? TelegramMediaWebFile(resource: LocalFileMediaResource(fileId: Int64(7_770_300 + i)), mimeType: "image/jpeg", size: 0,
                                   attributes: [.ImageSize(size: PixelDimensions(width: 640, height: 400))])
            : nil
        var flags: TelegramMediaInvoiceFlags = []
        if i % 3 == 0 { flags.insert(.isTest) }
        let receipt: MessageId? = i % 4 == 1 ? MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: max(1, i - 1)) : nil
        return [TelegramMediaInvoice(title: "Invoice \(i)", description: "A pair of lab sneakers in size \(40 + i % 6), delivered tomorrow", photo: photo,
                                     receiptMessageId: receipt, currency: "USD", totalAmount: Int64(1999 + Int64(i) * 100), startParam: "lab",
                                     extendedMedia: nil, subscriptionPeriod: nil, flags: flags, version: TelegramMediaInvoice.lastVersion)]
    }
}
