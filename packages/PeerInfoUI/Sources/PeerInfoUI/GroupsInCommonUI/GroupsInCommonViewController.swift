import AppAnalytics
import InputDataUI
import LoomTelegram
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext

public struct GroupsInCommonColors: Encodable {
    let text: String
    let background: String
    let border: String

    public init(text: String, background: String, border: String) {
        self.text = text
        self.background = background
        self.border = border
    }
}

public func GroupsInCommonViewController(context: any AccountContextProtocol, peerId: PeerId, standalone: Bool = false, profileColors: Signal<GroupsInCommonColors?, NoError> = .single(nil), analyticsContext: AnalyticsContext? = nil) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let colors = MetaDisposable()
    guard let screen = LoomScreens.make(
        .bundled(id: "profile.groupsincommon", bundle: .module),
        environment: environment,
        account: context,
        title: standalone ? nil : "",
        state: ["standalone": .bool(standalone), "peerId": .string(String(peerId.toInt64()))],
        onClose: { colors.dispose() }
    ) as? LoomScreenController else { return nil }
    screen.onPublish = { [weak context] value in
        guard let context, let raw = Int64(value.text) else { return }
        let id = PeerId(raw)
        let chatOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: id, inherited: origin)
        let presentation = chatOrigin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.groupsInCommonOpenChat, context, (id, chatOrigin))
    }
    screen.analyticsContext = origin
    screen.scrollElasticity = .none
    if standalone {
        screen.barHeight = 50
    } else {
        screen.isEmbeddedPage = true
        screen.analyticsScreen = .peerInfoMediaGroupsInCommon
        colors.set((profileColors |> deliverOnMainQueue).start(next: { [weak screen] value in
            screen?.set("profileColors", value.flatMap { try? LoomValueEncoder.encode($0) } ?? .null)
        }))
    }
    return screen
}
