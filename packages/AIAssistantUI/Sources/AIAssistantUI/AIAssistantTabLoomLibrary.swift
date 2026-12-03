import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext

struct AIAssistantTabPresentation {
    var floatingAvailable: Bool
    var floatingShown: Bool
    var bottomInset: CGFloat

    static func live(bottomInset: CGFloat = 0) -> Self {
        Self(floatingAvailable: AIFloatingAssistant.isAvailable, floatingShown: AIFloatingAssistant.isShown, bottomInset: bottomInset)
    }

    var footerHeight: CGFloat {
        floatingAvailable && !floatingShown ? 48 : 0
    }

    var record: Value {
        .record([
            "floatingAvailable": .bool(floatingAvailable),
            "floatingShown": .bool(floatingShown),
            "bottomInset": .double(Double(bottomInset)),
        ])
    }
}

extension AIAssistantChats {
    public static var tabFooterHeight: CGFloat {
        AIAssistantTabPresentation.live().footerHeight
    }
}

enum AIAssistantTabLoomLibrary {
    static func make(context: any AccountContextProtocol, chats: AIAssistantChats, offlineSidebar: AIAssistantSidebarSnapshot? = nil, offlinePresentation: AIAssistantTabPresentation? = nil) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomPeerAvatars) {
        if offlineSidebar == nil { chats.pruneEmptyChats() }
        let sidebar = AIAssistantSidebarLoomLibrary.make(context: context, chats: chats, inTab: true, offline: offlineSidebar)
        let libraries = sidebar.libraries
        libraries.declare(LoomTelegramLibraries.assistantTab)
        libraries.implementSource("assistantTab.presentation") { args, call, update in
            guard args[0].isTruthy, offlinePresentation == nil,
                  let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return {} }
            let refresh: () -> Void = { [weak screen] in
                guard let screen else { return }
                update(AIAssistantTabPresentation.live(bottomInset: screen.containerContentInsets.bottom).record)
            }
            let observer = NotificationCenter.default.addObserver(forName: AIFloatingAssistant.visibilityChanged, object: nil, queue: .main) { _ in
                refresh()
            }
            let stage = screen.viewOnStage.start(next: { _ in refresh() })
            let layout = (context.layoutValue |> deliverOnMainQueue).start(next: { _ in
                DispatchQueue.main.async(execute: refresh)
            })
            return {
                stage.dispose()
                layout.dispose()
                NotificationCenter.default.removeObserver(observer)
            }
        }
        libraries.implementSource("assistantTab.onStage") { args, call, update in
            guard args[0].isTruthy, offlineSidebar == nil,
                  let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return {} }
            let stage = screen.viewOnStage.start(next: { update(.bool($0)) })
            return { stage.dispose() }
        }
        libraries.implementAction("assistantTab.setTabShown") { args, _ in
            guard offlineSidebar == nil else { return }
            chats.tabShown = args[0].isTruthy
        }
        libraries.implementAction("assistantTab.setFloatingShown") { args, _ in
            guard offlinePresentation == nil, AIFloatingAssistant.isAvailable else { return }
            AIFloatingAssistant.isShown = args[0].isTruthy
        }
        var state = sidebar.state
        state["tabChrome"] = .bool(true)
        state["tabPresentation"] = (offlinePresentation ?? .live()).record
        return (state, libraries, sidebar.media, sidebar.layers, sidebar.images)
    }
}
