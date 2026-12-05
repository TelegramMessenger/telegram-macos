import ChatHistoryModel
import ChatUI
import Cocoa
import DocumentXPC
import HiddenChats
import InlineStickers
import InputDataUI
import InstantPageUI
import LockdownMode
import LoomCore
import LoomUI
import Postbox
import SelectPeersUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import WebAppUI

private final class AppBrowserInstantViewSession: BrowserInstantViewSession {
    private let session: InstantViewBrowserSession

    init?(_ context: any AccountContextProtocol, webPage: TelegramMediaWebpage, url: String, anchor: String?) {
        guard let session = InstantViewBrowserSession(context: context, webPage: webPage, url: url, anchor: anchor) else {
            return nil
        }
        self.session = session
    }

    var source: LoomScreenSource { InstantViewBrowserSession.source }
    var initialState: [String: Value] { InstantViewBrowserSession.initialState }
    var libraries: LoomLibraries { session.libraries }
    var media: LoomNativeControlFactory { session.media }
    var chromeState: Signal<BrowserInstantViewChrome, NoError> {
        session.chrome.get() |> map { BrowserInstantViewChrome(isBackButton: $0.isBackButton, title: $0.title) }
    }
    var fontSerif: Bool { session.fontSerif }
    var canGoBack: Bool { session.canGoBack }
    var currentArticle: BrowserInstantViewArticle? {
        session.currentArticle.map {
            BrowserInstantViewArticle(instantPage: $0.instantPage, webPage: $0.webPage, defaultBarTitle: $0.defaultBarTitle, url: $0.url)
        }
    }

    var isEditingFindText: Bool { session.isEditingFindText }

    func performPageFind(_ action: NSTextFinder.Action) -> Bool {
        session.performPageFind(action)
    }

    func dismissPageFind() -> Bool {
        session.dismissPageFind()
    }

    func attach(_ screen: LoomScreenController) {
        session.attach(screen)
    }

    func setWindow(_ window: Window?) {
        session.setWindow(window)
    }

    func back() {
        session.back()
    }

    func add(url: String, webPage: TelegramMediaWebpage, anchor: String?) -> Bool {
        session.add(url: url, webPage: webPage, anchor: anchor)
    }

    func viewWillAppear(_ animated: Bool) {
        session.viewWillAppear(animated)
    }

    func viewDidAppear(_ animated: Bool) {
        session.viewDidAppear(animated)
    }

    func viewWillDisappear(_ animated: Bool) {
        session.viewWillDisappear(animated)
    }

    func viewDidDisappear(_ animated: Bool) {
        session.viewDidDisappear(animated)
    }
}

func installBrowserUIHooks() {
    var hooks = BrowserHooks(makeSharePreviewMessageItem: { initialSize, context, message, heightDidChange in
        let interactions = ChatInteraction(chatLocation: .peer(context.peerId), context: context, isLogInteraction: true)
        let entry = ChatHistoryEntry.MessageEntry(message, .init(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, message.media.first is TelegramMediaWidget {
            return ChatMessagePreview.makeWidgetPreviewRow(initialSize, entry: entry, interaction: interactions, presentation: theme, heightDidChange: heightDidChange)
        }
        return ChatMessagePreview.makeRow(initialSize, entry: entry, interaction: interactions, presentation: theme)
    }, makeInstantViewSession: { context, webPage, url, anchor in
        AppBrowserInstantViewSession(context, webPage: webPage, url: url, anchor: anchor)
    })
    hooks.importFavicon = { data, size, scale, allowSVG in
        Signal { subscriber in
            let importer = DocumentImageImport(faviconSize: size, scale: scale, allowSVG: allowSVG, client: .fast)
            importer.load(.data(data)) { image in
                subscriber.putNext(image)
                subscriber.putCompletion()
            }
            return ActionDisposable { importer.cancel() }
        }
    }
    hooks.hiddenChatsActivityFilter = { account in
        HiddenChatsContext.context(for: account).visibility |> map { visibility in
            { peerId in visibility.allowsActivity(from: peerId) }
        }
    }
    hooks.usesNonPersistentWebStorage = { account, botId in
        let hiddenChats = HiddenChatsContext.context(for: account).current
        return hiddenChats.isPrivate || botId.map({ hiddenChats.hiddenPeerIds.contains($0) }) == true
    }
    hooks.loadInlineEmoji = { context, fileId in
        context.inlinePacksContext.load(fileId: fileId)
    }
    hooks.markFileQuarantine = { path in
        FileQuarantine.mark(path)
    }
    hooks.presentBotInvitePicker = { context, window, bot in
        presentBotInvitePicker(context: context, window: window, bot: bot)
    }
    installBrowserHooks(hooks)
}
