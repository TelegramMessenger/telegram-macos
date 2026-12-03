import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public struct LoginWidgetData {
    public let domain: String
    public let bot: EnginePeer
    public let clientData: MessageActionUrlAuthResult.ClientData?
    public let flags: MessageActionUrlAuthResult.Flags
    public let subject: MessageActionUrlSubject
    public let matchCodes: [String]?
    public let userIdHint: EnginePeer.Id?

    public init(domain: String, bot: EnginePeer, clientData: MessageActionUrlAuthResult.ClientData?, flags: MessageActionUrlAuthResult.Flags, subject: MessageActionUrlSubject, matchCodes: [String]? = nil, userIdHint: EnginePeer.Id? = nil) {
        self.domain = domain
        self.bot = bot
        self.clientData = clientData
        self.flags = flags
        self.subject = subject
        self.matchCodes = matchCodes
        self.userIdHint = userIdHint
    }
}

public enum LoginWidgetResult {
    case accepted(url: String?)
    case cancelled
    case failed
}

public func LoginWidgetConfirmationController(context: any AccountContextProtocol, sharedContext: any SharedAccountContextProtocol, data: LoginWidgetData, completion: ((LoginWidgetResult) -> Void)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let input = LoginWidgetConfirmationLoomLibrary.make(context: context, sharedContext: sharedContext, data: data, reportsResult: completion != nil)
    return LoomScreens.make(
        .bundled(id: "auth.loginwidget", bundle: .module),
        environment: environment,
        account: context,
        state: input.state,
        libraries: input.libraries,
        layers: input.layers,
        images: input.images,
        onResult: { value in LoginWidgetConfirmationLoomLibrary.report(value, to: completion) }
    ) as? ModalViewController
}
