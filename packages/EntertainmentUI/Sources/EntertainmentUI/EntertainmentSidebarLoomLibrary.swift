import Cocoa
import ChatPermissions
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum EntertainmentSidebarLoomLibrary {
    static var macOS26: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    static func make(context: any AccountContextProtocol, entertainment: ViewController) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.entertainmentSidebar])
        let picker = EntertainmentSidebarPicker(entertainment: entertainment)
        let postbox = context.account.postbox
        let location = context.globalPeerHandler
        libraries.implementSource("entertainmentSidebar.canSendMessages") { _, _, update in
            let disposable = (location.get() |> mapToSignal { location -> Signal<Bool, NoError> in
                guard let location else { return .single(false) }
                switch location {
                case let .peer(peerId):
                    return getPeerView(peerId: peerId, postbox: postbox) |> map { peer in
                        peer?.canSendMessage(false) ?? false
                    }
                case let .thread(message):
                    let info = postbox.transaction { transaction in
                        transaction.getMessageHistoryThreadInfo(peerId: message.peerId, threadId: message.threadId)
                    }
                    return combineLatest(getPeerView(peerId: message.peerId, postbox: postbox), info) |> map { peer, info in
                        peer?.canSendMessage(true, threadData: info?.data.get(MessageHistoryThreadData.self)) ?? false
                    }
                }
            } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { canSend in
                update(.bool(canSend))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("entertainmentSidebar.pickerWillAppear") { args, _ in
            picker.willAppear(args[0].isTruthy)
        }
        libraries.implementAction("entertainmentSidebar.pickerDidAppear") { args, _ in
            entertainment.viewDidAppear(args[0].isTruthy)
        }
        libraries.implementAction("entertainmentSidebar.pickerWillDisappear") { args, _ in
            entertainment.viewWillDisappear(args[0].isTruthy)
        }
        libraries.implementAction("entertainmentSidebar.pickerDidDisappear") { args, _ in
            picker.didDisappear(args[0].isTruthy)
        }
        return (libraries, { element, _ in element.style.image == "entertainment:picker" ? picker : nil })
    }
}

private final class EntertainmentSidebarPicker: LoomNativeControl {
    let view = NSView(frame: .zero)
    private let entertainment: ViewController

    init(entertainment: ViewController) {
        self.entertainment = entertainment
        view.wantsLayer = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func willAppear(_ animated: Bool) {
        if let popover = entertainment.popover {
            popover.animates = false
            popover.hide()
        }
        let content = entertainment.view
        if content.superview !== view {
            view.addSubview(content)
        }
        content.frame = view.bounds
        (content as? EntertainmentView)?.showsTabsEdge = false
        (content as? EntertainmentView)?.showsGlassBackground = false
        entertainment.viewWillAppear(animated)
    }

    func didDisappear(_ animated: Bool) {
        let content = entertainment.view as? EntertainmentView
        content?.showsTabsEdge = true
        content?.showsGlassBackground = true
        entertainment.viewDidDisappear(animated)
    }
}

public final class EntertainmentSidebarPane: LoomSplitPane {
    public static let paneWidth: CGFloat = 358
    private let screen: LoomScreenController

    public init(screen: LoomScreenController) {
        self.screen = screen
    }

    public var splitPaneView: NSView { screen.view }
    public var splitPaneIsLoaded: Bool { screen.isLoaded() }
    public var splitPaneInsets: NSEdgeInsets { NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 8) }

    public func splitPanePrepare(frame: NSRect) {
        screen._frameRect = frame
    }

    public func canShow(inChat chatEligible: Bool) -> Bool {
        screen.loadViewIfNeeded()
        guard let runtime = screen.loomView?.runtime, runtime.handle("checkAvailability", [.bool(chatEligible)]) else { return false }
        return runtime.value(of: "canShow")?.isTruthy == true
    }

    public func splitPaneWillAppear(_ animated: Bool) {
        screen.viewWillAppear(animated)
        screen.handle("paneWillAppear", [.bool(animated)])
    }

    public func splitPaneDidAppear(_ animated: Bool) {
        screen.viewDidAppear(animated)
        screen.handle("paneDidAppear", [.bool(animated)])
    }

    public func splitPaneWillDisappear(_ animated: Bool) {
        screen.viewWillDisappear(animated)
        screen.handle("paneWillDisappear", [.bool(animated)])
    }

    public func splitPaneDidDisappear(_ animated: Bool) {
        screen.viewDidDisappear(animated)
        screen.handle("paneDidDisappear", [.bool(animated)])
    }
}
