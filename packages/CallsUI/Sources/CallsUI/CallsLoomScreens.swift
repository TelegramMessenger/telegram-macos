import InputDataUI
import TelegramCallsCore
import LoomCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public enum CallsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("calls.feedback", bundle: .module)
        LoomScreenRegistry.register("calls.rating", bundle: .module) { context, arguments in
            let callId: CallId?
            if let native = arguments.native("callId", as: CallId.self) {
                callId = native
            } else if case let .record(fields)? = arguments.state["call"],
                      let id = fields["id"]?.asInt,
                      let accessHash = fields["accessHash"]?.asInt {
                callId = CallId(id: Int64(id), accessHash: Int64(accessHash))
            } else {
                callId = nil
            }
            guard let callId else { return nil }
            let userInitiated = arguments.state["userInitiated"]?.isTruthy ?? false
            let isVideo = arguments.state["video"]?.isTruthy ?? false
            return CallRatingLoomLibrary.make(context: context, callId: callId, userInitiated: userInitiated, isVideo: isVideo)
        }
        LoomScreenRegistry.register("calls.groupinvitelink", bundle: .module) { context, arguments in
            guard let call = arguments.native("call", as: EngineCreatedGroupCall.self) else {
                return nil
            }
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) ?? theme
            return GroupCallInviteLinkLoomLibrary.make(context: context, call: call, presentation: presentation)
        }
        LoomScreenRegistry.registerScreen("calls.desktopcapture", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: DesktopCaptureListSession.self) else {
                return nil
            }
            let made = DesktopCaptureListLoomLibrary.make(session: session)
            return LoomScreenConfiguration(
                libraries: made.libraries,
                media: made.media,
                configure: { $0.bar = .init(height: 0) }
            )
        }
        LoomScreenRegistry.registerScreen("calls.settings", bundle: .module) { _, arguments in
            let account = arguments.account ?? arguments.native("sharedContext", as: (any SharedAccountContextProtocol).self)
            let environment: LoomUIEnvironment?
            if let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) {
                guard let resolved = CallSettingsHooks.shared.loomEnvironment(presentation) else {
                    return nil
                }
                environment = resolved
            } else {
                environment = nil
            }
            return LoomScreenConfiguration(
                environment: environment,
                account: account,
                libraries: CallSettingsLoom.captionsLibraries(session: arguments.native("captionSession", as: PCallSession.self)),
                media: CallSettingsLoom.media
            )
        }
    }
}
