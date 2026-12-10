import AppKit
import BasicAlerts
import NoticeModals
import Localization
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum GroupCallInviteLinkLoomLibrary {
    static func make(context: any AccountContextProtocol, call createdCall: EngineCreatedGroupCall, presentation: TelegramPresentationTheme) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupCallInviteLink])
        let requests = Requests()
        let reference = InternalGroupCallReference.id(id: createdCall.callInfo.id, accessHash: createdCall.callInfo.accessHash)

        libraries.implementAction("groupCallInviteLink.copy") { args, _ in
            guard let link = args.first?.asString else { return }
            copyToClipboard(link)
        }
        libraries.implementAction("groupCallInviteLink.share") { args, call in
            guard let link = args.first?.asString else { return }
            let window = Self.window(call, context: context)
            guard !callActionBlockedByPasscodeLock(window) else { return }
            if let modal = AppActions.perform(.callsMakeShareLinkModal, context, (link, presentation, [])) ?? nil {
                showModal(with: modal, for: window)
            }
        }
        libraries.implementAction("groupCallInviteLink.revoke") { args, call in
            guard args.count == 2, let link = args[1].asString else { return }
            let event = args[0].text
            guard createdCall.callInfo.isCreator else {
                call.send(event, [.string("failed"), .null])
                return
            }
            let signal = context.engine.calls.revokeConferenceInviteLink(reference: reference, link: link)
            requests.progress.set(withProgress(signal, window: window(call, context: context), success: { links in
                call.send(event, [.string("revoked"), .string(links.listenerLink)])
            }, failure: {
                call.send(event, [.string("failed"), .null])
            }, cancelled: {
                call.send(event, [.string("cancelled"), .null])
            }))
        }
        libraries.implementAction("groupCallInviteLink.join") { _, call in
            let window = Self.window(call, context: context)
            DispatchQueue.main.async {
                let signal = context.engine.calls.getCurrentGroupCall(reference: reference)
                _ = showModalProgress(signal: signal, for: window).startStandalone(next: { summary in
                    guard let summary else {
                        alert(for: context.window, info: L.error.anError)
                        return
                    }
                    JoinGroupCallLoomLibrary.join(context: context, info: summary.info, reference: reference)
                }, error: { _ in
                    showCallTextNotice(for: window, text: L.unscoped.unknownError)
                })
            }
        }
        return libraries
    }

    private static func window(_ call: LoomCall, context: any AccountContextProtocol) -> Window {
        ((call.origin as? NSView)?.window as? Window) ?? context.window
    }

    private static func withProgress<T, E>(_ signal: Signal<T, E>, window: Window, success: @escaping (T) -> Void, failure: @escaping () -> Void, cancelled: @escaping () -> Void) -> Disposable {
        var settled = false
        var disposed = false
        func finish(_ deliver: @escaping () -> Void) {
            guard !settled else { return }
            settled = true
            DispatchQueue.main.async {
                if !disposed {
                    deliver()
                }
            }
        }
        let tracked = (signal |> deliverOnMainQueue) |> afterDisposed {
            DispatchQueue.main.async { finish(cancelled) }
        }
        let disposable = showModalProgress(signal: tracked, for: window).start(next: { value in
            finish { success(value) }
        }, error: { _ in
            finish(failure)
        })
        return ActionDisposable {
            disposed = true
            disposable.dispose()
        }
    }

    private final class Requests {
        let progress = MetaDisposable()

        deinit {
            progress.dispose()
        }
    }
}
