import Foundation
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum GigagroupLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let request = Request(context: context, peerId: peerId)
        let libraries = LoomLibraries([LoomTelegramLibraries.gigagroup])
        libraries.implementAction("gigagroup.convert") { args, call in
            guard let event = args.first?.text else { return }
            request.start(event: event, call: call)
        }
        return libraries
    }

    private final class Request {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let disposable = MetaDisposable()

        init(context: any AccountContextProtocol, peerId: PeerId) {
            self.context = context
            self.peerId = peerId
        }

        deinit {
            disposable.dispose()
        }

        func start(event: String, call: LoomCall) {
            disposable.set(showModalProgress(signal: convertGroupToGigagroup(account: context.account, peerId: peerId), for: context.window).start(error: { _ in
                call.send(event, [.bool(false)])
            }, completed: {
                call.send(event, [.bool(true)])
            }))
        }
    }
}
