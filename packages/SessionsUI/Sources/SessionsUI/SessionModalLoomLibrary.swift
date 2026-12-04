import Cocoa
import AlertsUI
import DateUtils
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum SessionModalLoomLibrary {
    private final class Requests {
        let acceptance = MetaDisposable()
        let termination = MetaDisposable()
        let location = MetaDisposable()
        var preview: ModalViewController?

        func cancel() {
            acceptance.set(nil)
            termination.set(nil)
            location.set(nil)
            preview = nil
        }

        deinit {
            acceptance.dispose()
            termination.dispose()
            location.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, session: RecentAccountSession) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.session])
        if !session.isCurrent { libraries.useFullHeaderConfirmations(fallbackWindow: context.window) }
        let requests = Requests()
        libraries.implementSource("session.details") { [weak context] _, _, update in
            guard let context else { return {} }
            let title = SessionTitlePresentation()
            var hasInitialDeviceName = false
            let deviceName = renamedDeviceModel.get()
                |> deliverOnMainQueue
                |> map { name -> (String?, Bool) in
                    let renamedWhileOpen = hasInitialDeviceName
                    hasInitialDeviceName = true
                    return (name, renamedWhileOpen)
                }
            let signal = combineLatest(context.activeSessionsContext.state, deviceName)
                |> deliverOnMainQueue
            let disposable = signal.start(next: { state, deviceName in
                let (renamedDevice, renamedWhileOpen) = deviceName
                let latest = state.sessions.first(where: { $0.hash == session.hash }) ?? session
                var record = details(latest, renamedDevice: session.isCurrent ? renamedDevice : nil)
                record["renamedWhileOpen"] = .bool(renamedWhileOpen)
                guard session.isCurrent else {
                    update(.record(record))
                    return
                }
                title.update(renamedDevice ?? latest.deviceModel) { text in
                    var record = record
                    record["displayName"] = .string(text)
                    update(.record(record))
                }
            })
            return {
                disposable.dispose()
                title.reset()
            }
        }
        libraries.implementAction("session.setAcceptance") { [weak context] args, call in
            guard let context else {
                call.send(args[0].text, [.string("error")])
                return
            }
            let sessions = context.activeSessionsContext
            let accepts = args[2].isTruthy
            let signal: Signal<Never, UpdateSessionError>
            switch args[1].text {
            case "secret":
                signal = sessions.updateSessionAcceptsSecretChats(session, accepts: accepts)
            case "calls":
                signal = sessions.updateSessionAcceptsIncomingCalls(session, accepts: accepts)
            default:
                call.send(args[0].text, [.string("error")])
                return
            }
            requests.acceptance.set(run(signal, in: context.window, event: args[0].text, call: call) { _ in "error" })
        }
        libraries.implementAction("session.reload") { [weak context] _, _ in
            context?.activeSessionsContext.loadMore()
        }
        libraries.implementAction("session.resolveLocation") { [weak context] args, call in
            guard let context else {
                call.send(args[0].text, [.bool(false)])
                return
            }
            let signal = (AppActions.perform(.featureMakeLocationPreviewController, context, args[1].text) ?? .single(nil))
                |> deliverOnMainQueue
                |> take(1)
            requests.location.set(signal.start(next: { [weak requests] controller in
                requests?.preview = controller
            }, completed: { [weak requests] in
                call.send(args[0].text, [.bool(requests?.preview != nil)])
            }))
        }
        libraries.implementAction("session.showLocation") { [weak context] _, _ in
            guard let context, let preview = requests.preview else { return }
            requests.preview = nil
            showModal(with: preview, for: context.window)
        }
        libraries.implementAction("session.rename") { [weak context] args, call in
            guard let context, let controller = LoomScreens.modal("sessions.renamedevice", context: context, state: SessionsLoomLibrary.renameDeviceState()) else { return }
            let source = (call.origin as? LoomView)?.interactionView(id: args[0].text)
            showModal(with: controller, for: context.window, morphSource: { [weak source] in source })
        }
        libraries.implementAction("session.terminate") { [weak context] args, call in
            guard let context else {
                call.send(args[0].text, [.string("error")])
                return
            }
            let signal = context.activeSessionsContext.remove(hash: session.hash)
            requests.termination.set(run(signal, in: context.window, event: args[0].text, call: call) { error in
                switch error {
                case .freshReset: return "freshReset"
                case .generic: return "error"
                }
            })
        }
        libraries.implementAction("session.cancel") { _, _ in requests.cancel() }
        libraries.implementAction("session.close") { args, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            if args[0].isTruthy, let modal = screen.hostModal as? LoomModalController {
                modal.closeDirectly(animationType: .noMorph)
            } else {
                screen.finish(.null)
            }
        }
        return libraries
    }

    private static func run<E>(_ signal: Signal<Never, E>, in window: Window, event: String, call: LoomCall, status: @escaping (E) -> String) -> Disposable {
        var settled = false
        func reply(_ result: String) {
            guard !settled else { return }
            settled = true
            call.send(event, [.string(result)])
        }
        let tracked = signal |> afterDisposed {
            Queue.mainQueue().async { reply("cancelled") }
        }
        return showModalProgress(signal: tracked, for: window).start(error: { error in
            reply(status(error))
        }, completed: {
            reply("success")
        })
    }

    private static func details(_ session: RecentAccountSession, renamedDevice: String?) -> [String: Value] {
        let (_, sticker, color, keyPaths) = iconForSession(session)
        return details([
            "device": .string(session.deviceModel),
            "renamedDevice": renamedDevice.map(Value.string) ?? .null,
            "app": .string(session.appName),
            "version": .string(session.appVersion),
            "platform": .string(session.platform),
            "system": .string(session.systemVersion),
            "official": .bool(session.flags.contains(.isOfficial)),
            "ip": .string(session.ip),
            "country": .string(session.country),
            "region": .string(session.region),
            "secret": .bool(session.flags.contains(.acceptsSecretChats)),
            "calls": .bool(session.flags.contains(.acceptsIncomingCalls)),
        ], creationDate: session.creationDate, activityDate: session.activityDate, sticker: sticker, color: color, keyPaths: keyPaths ?? [])
    }

    static func details(_ fields: [String: Value], creationDate: Int32, activityDate: Int32, sticker: LocalAnimatedSticker?, color: NSColor?, keyPaths: [String]) -> [String: Value] {
        let formatter = DateFormatter()
        formatter.locale = appAppearance.locale
        formatter.timeZone = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.doesRelativeDateFormatting = false

        let lastSeen: String = DateUtils.string(forLastSeen: activityDate)
        var details = fields
        details["sticker"] = sticker.map { .string($0.rawValue) } ?? .null
        details["stickerRGB"] = color.map { .int(Int($0.rgb)) } ?? .null
        details["stickerColors"] = color.map { .list(stickerTileColors($0)) } ?? .null
        details["stickerKeyPaths"] = .list(keyPaths.map(Value.string))
        details["lastSeen"] = .string(lastSeen)
        details["firstSignedAt"] = .string(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(creationDate))))
        details["lastActive"] = .string(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(activityDate))))
        return details
    }

    private static func stickerTileColors(_ color: NSColor) -> [Value] {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func hex(_ boost: CGFloat) -> Value {
            let r = Int((min(1.0, rgb.redComponent + boost) * 255.0).rounded())
            let g = Int((min(1.0, rgb.greenComponent + boost) * 255.0).rounded())
            let b = Int((min(1.0, rgb.blueComponent + boost) * 255.0).rounded())
            return .string(String(format: "#%02X%02X%02X", r, g, b))
        }
        return [hex(41.0 / 255.0), hex(13.0 / 255.0), hex(0.0)]
    }
}
