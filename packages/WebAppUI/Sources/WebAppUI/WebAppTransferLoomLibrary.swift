import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum WebAppTransferLoomLibrary {
    static func make(context: any AccountContextProtocol, bot: EnginePeer, storedKeys: [WebAppSecureStorage.ExistingKey], completion: @escaping (String?) -> Void) -> LoomLibraries {
        let peer = bot._asPeer()
        let result = TransferResult(completion)
        let avatars = images(context: context, bot: bot)
        let libraries = LoomLibraries([LoomTelegramLibraries.webTransfer])
        libraries.implementSource("webTransfer.model") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = avatars
            }
            update(.record([
                "bot": .string(peer.displayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "accounts": .list(storedKeys.map { key in
                    .record(["name": .string(key.accountName), "timestamp": .int(Int(key.timestamp))])
                }),
            ]))
            return {}
        }
        libraries.implement("webTransfer.date") { args in
            guard let value = args.first?.asInt, let timestamp = Int32(exactly: value) else { return .string("") }
            return .string(stringForFullDate(timestamp: timestamp))
        }
        libraries.implementAction("webTransfer.revealAccount") { args, call in
            guard let view = call.origin as? LoomView, let id = args.first?.asString,
                  let row = view.element(id: id), let scroll = view.firstScroll() else { return }
            let viewport = view.absoluteFrame(scroll)
            let frame = view.absoluteFrame(row)
            let top = viewport.minY + scroll.contentInsetTop
            let bottom = viewport.maxY - scroll.contentInsetBottom
            guard frame.minY < top || frame.maxY > bottom else { return }
            let offset = scroll.scrollOffset.y + frame.minY - top
            view.scroll(scroll, toOffset: offset, animated: true, timingFunction: CAMediaTimingFunction(name: .linear))
        }
        libraries.implementAction("webTransfer.select") { args, _ in
            guard let index = args.first?.asInt, storedKeys.indices.contains(index) else { return }
            result.complete(storedKeys[index].uuid)
        }
        return libraries
    }

    static func images(context: any AccountContextProtocol, bot: EnginePeer) -> LoomPeerAvatars {
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(20) })
        avatars.update([bot._asPeer()])
        return avatars
    }
}

private final class TransferResult {
    private var completion: ((String?) -> Void)?

    init(_ completion: @escaping (String?) -> Void) {
        self.completion = completion
    }

    func complete(_ uuid: String?) {
        let callback = completion
        completion = nil
        callback?(uuid)
    }

    deinit {
        complete(nil)
    }
}
