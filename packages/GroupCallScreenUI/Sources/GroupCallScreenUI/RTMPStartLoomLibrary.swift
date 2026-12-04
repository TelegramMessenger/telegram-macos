import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore

public enum RTMPStartLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        let credentialsByReference = Atomic<[String: GroupCallStreamCredentials]>(value: [:])
        libraries.implementSource("rtmp.credentials") { args, call, update in
            update(.record(["status": .string("loading")]))
            guard let view = call.origin as? NSView,
                  let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol,
                  let peerId = args.first?.asInt else { return {} }
            let credentials = context.engine.calls.getGroupCallStreamCredentials(peerId: .init(Int64(peerId)), isLiveStream: true, revokePreviousCredentials: false)
            let reference = UUID().uuidString
            let disposable = (credentials |> deliverOnMainQueue).start(next: { credentials in
                _ = credentialsByReference.modify { current in
                    var current = current
                    current[reference] = credentials
                    return current
                }
                update(.record(["status": .string("ready"), "reference": .string(reference), "keyLength": .int(credentials.streamKey.count)]))
            }, error: { _ in
                update(.record(["status": .string("error")]))
            })
            return {
                disposable.dispose()
                _ = credentialsByReference.modify { current in
                    var current = current
                    current.removeValue(forKey: reference)
                    return current
                }
            }
        }
        libraries.implement("rtmp.credential") { args in
            guard args.count == 2, let credentials = credentialsByReference.with({ $0[args[0].text] }) else { return .string("") }
            switch args[1].text {
            case "server-url": return .string(credentials.url)
            case "stream-key": return .string(credentials.streamKey)
            default: return .string("")
            }
        }
        libraries.implementAction("rtmp.copyCredential") { args, _ in
            guard let value = args.first?.asString, !value.isEmpty else { return }
            copyToClipboard(value)
        }
    }
}
