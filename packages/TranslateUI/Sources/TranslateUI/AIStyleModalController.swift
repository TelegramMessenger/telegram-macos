import Foundation
import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI
import Localization
import AppAnalytics

public func AIStyleModalController(context: any AccountContextProtocol, editing: TelegramComposeAIMessageMode.CloudStyle? = nil, onCompleted: ((Int64?) -> Void)? = nil, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let session = AIStyleLoomLibrary.Session(context: context, editing: AIStyleLoomLibrary.editing(editing), origin: origin, onCompleted: onCompleted)
    return LoomScreens.make(.bundled(id: "ai.style.edit", bundle: .module), environment: environment, account: context,
                            title: editing != nil ? L.aiStyleModal.editStyleTitle : L.aiStyleModal.newStyleTitle,
                            state: AIStyleLoomLibrary.state(session, editing: editing), libraries: AIStyleLoomLibrary.make(session),
                            modal: { AIStyleLoomLibrary.makeModal($0, interactions: $1, size: $2, session: session) }) as? ModalViewController
}
