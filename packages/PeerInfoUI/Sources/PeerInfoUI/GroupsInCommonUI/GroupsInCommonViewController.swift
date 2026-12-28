import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class GroupsInCommonPage: LoomBoundLibrary {
    private let standalone: Bool
    private let profileColors: Signal<PeerInfoRowTheme?, NoError>
    private let colors = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        standalone = arguments.state["standalone"] == true
        profileColors = arguments.native("colors") ?? .single(nil)
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { PeerInfoRequests() }
        screen.onPublish = { [weak screen] value in
            guard let screen, let context = screen.account as? any AccountContextProtocol, let id = EnginePeer.Id(loomArgument: value) else { return }
            let chatOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: id, inherited: screen.analyticsContext)
            let presentation = chatOrigin.beginPresentation()
            defer { presentation.end() }
            context.pushChat(id, additional: true, analyticsContext: chatOrigin)
        }
        screen.scrollElasticity = .none
        if standalone {
            screen.barHeight = 50
        } else {
            screen.isEmbeddedPage = true
            colors.set((profileColors |> deliverOnMainQueue).start(next: { [weak screen] value in
                screen?.set("profileColors", value.map { ["text": .string(PeerInfoLoomRowsItem.hex($0.textColor)), "background": .string(PeerInfoLoomRowsItem.hex($0.backgroundColor)), "border": .string(PeerInfoLoomRowsItem.hex($0.borderColor))] } ?? .null)
            }))
        }
    }

    func close() { colors.dispose() }
}
