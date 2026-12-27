import BrowserFind
import Foundation; import InputDataUI
import Strings
import LockdownMode
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
@_exported import WebAppState

public protocol BrowserPage {
    var findTarget: (any BrowserPageFindTarget)? { get }
    func menuItems() -> Value
    func menuPick(_ id: Value)
    func backButtonPressed()
    func reloadPage()
    func cancelPendingInvoices()
    func cancelPendingPageActions()
    func fullscreenChanged(_ isFullscreen: Bool)
    var externalState: Signal<WebpageModalState, NoError> { get }
    func add(_ tab: BrowserTabData.Data) -> Bool
}

public extension BrowserPage {
    var findTarget: (any BrowserPageFindTarget)? { nil }
    func cancelPendingInvoices() {}
    func cancelPendingPageActions() { cancelPendingInvoices() }
    func fullscreenChanged(_ isFullscreen: Bool) {}
}

extension BrowserTabData {
    public var titleText: String { contentTitle ?? L.webBrowser.instantView }

    var contentTitle: String? {
        switch data {
        case let .mainapp(peer, _), let .simple(peer, _, _, _), let .webapp(peer, _, _, _, _, _, _, _):
            return peer._asPeer().displayTitle
        case let .straight(_, _, title, _):
            return title
        case let .tonsite(url):
            return external?.title ?? URL(string: url)?.host ?? (URL(string: url) == nil ? url : "")
        case .instantView:
            return external?.title
        case .game:
            return external?.title ?? "Game"
        }
    }
}

final class BrowserLinkManager {
    public weak var window: PageWindow?
    public let context: any AccountContextProtocol
    let unique: BrowserTabData.Unique
    private weak var session: WebappBrowserSession?
    private let analyticsOrigin: BrowserAnalyticsOrigin?

    init(context: any AccountContextProtocol, window: PageWindow?, unique: BrowserTabData.Unique, session: WebappBrowserSession?, analyticsOrigin: BrowserAnalyticsOrigin?) {
        self.window = window; self.context = context; self.unique = unique; self.session = session; self.analyticsOrigin = analyticsOrigin
    }

    public func close(confirm: Bool) {
        guard let window, LoomModals.has(in: window) else { session?.requestCloseTab(unique, checkConfirm: confirm); return }
        var question: NSObjectProtocol?
        question = NotificationCenter.default.addObserver(forName: LoomModals.stackDidChange, object: nil, queue: nil) { _ in
            question.map(NotificationCenter.default.removeObserver)
            DispatchQueue.main.async { self.close(confirm: confirm) }
        }
    }

    func whenShown(_ request: String, _ run: @escaping () -> Void) {
        if let session { session.whenShown(unique, request, run) } else { run() }
    }

    func dropWaiting() { session?.dropWaiting(unique) }

    public func open(_ tab: BrowserTabData.Data) {
        if LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: .extended) == .allow {
            session?.insertTab(tab, inheritedOrigin: analyticsOrigin, uniqueId: nil)
        } else {
            BrowserStateContext.get(context).open(tab: tab, analyticsContext: analyticsOrigin?.context, scope: .extended)
        }
    }

    func getExternal() -> WebpageModalState? {
        session?.externalState(for: unique)
    }
}
