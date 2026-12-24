import LoomCore
import Foundation
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia

public enum ChatLoomDrawnInvoiceImages {
    public static let prefix = "chatrichinvoice:"
    public static let limit = 256

    private struct Entry {
        let signal: (Account) -> Signal<ImageDataTransformation, NoError>
        let arguments: TransformImageArguments
        let fetch: (Account) -> Disposable
    }

    private static var entries: [String: Entry] = [:]
    private static let queue = Queue(name: "org.telegram.loom.invoice", qos: .userInitiated)

    public static func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    private static func register(_ name: String, _ entry: Entry) -> String {
        let full = prefix + name
        if entries.count >= limit, entries[full] == nil { entries.removeAll(keepingCapacity: true) }
        entries[full] = entry
        return full
    }

    public static func key(_ message: Message, arguments: TransformImageArguments) -> String {
        "\(ChatLoomDrawnWebpage.messageToken(message))_\(Int(arguments.boundingSize.width * 100))x\(Int(arguments.boundingSize.height * 100))"
    }

    public static func photo(_ photo: TelegramMediaWebFile, message: Message, arguments: TransformImageArguments) -> String {
        let reference = MediaResourceReference.media(media: AnyMediaReference.message(message: MessageReference(message), media: photo), resource: photo.resource)
        let peerId = message.id.peerId
        return register("photo_" + key(message, arguments: arguments) + "_" + photo.resource.id.stringRepresentation, Entry(signal: { account in
            chatMessageWebFilePhoto(account: account, photo: photo, scale: System.backingScale)
        }, arguments: arguments, fetch: { account in
            fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peerId), userContentType: .image, reference: reference).start()
        }))
    }

    public static func load(_ name: String, account: Account, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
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
                let image = empty ? nil : data.execute(arguments, data.data)?.makeImage()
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
        disposable.add(entry.fetch(account))
        return LoomImageRequest { disposable.dispose() }
    }
}
