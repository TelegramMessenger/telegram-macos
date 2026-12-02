import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramUtils

public final class NewsController<Context: AccountContextProtocol>: TelegramGenericViewController<View, Context> {
    private let model: NewsFeedModel
    private let searchCloseDisposable = MetaDisposable()
    private let pagesDisposable = MetaDisposable()
    private var feeds: NewsHomeFeeds?
    private var home: LoomScreenController?
    private var homeFrameObserver: NSObjectProtocol?
    private var searchActive = false
    private var routingWheel = false
    private var searchQuery = ""

    public override var wantsContainerGlass: Bool {
        return false
    }

    public override var containerCornerRadius: CGFloat {
        return 0
    }

    public override convenience init(_ context: Context) {
        self.init(context, service: makeNewsFeedService(context: context))
    }

    init(_ context: Context, service: any NewsFeedService) {
        self.model = NewsFeedModel(context: context, service: service)
        super.init(context)
        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()
    }

    public func updateFeedAccess(_ isEnabled: Bool) {
        model.updateFeedAccess(isEnabled)
    }

    public func preload() {
        model.preload()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        model.attach(atomicSize: atomicSize, bottomInset: containerContentInsets.bottom, onContent: { [weak self] in
            self?.readyOnce()
        })
        installHome(initialPage: model.currentPage, frame: NSRect(origin: .zero, size: genericView.frame.size))
    }

    private func installHome(initialPage: Int, frame: NSRect) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let arguments = model.arguments else {
            return
        }
        let feeds = NewsHomeFeeds(context: context, arguments: arguments, surface: model.surface, pages: [model.forYouList, model.addedList], avatars: model.avatars, images: model.images, isActive: { [weak model] scope in
            model?.isActiveSurface(scope) ?? true
        })
        feeds.onNewPosts = { [weak self] tab in
            if tab == 0 {
                self?.model.forYouList.feed.scrollToTop(animated: true)
            } else {
                self?.model.pillTapped()
            }
        }
        self.feeds = feeds
        let actions = NewsHomeLoomLibrary.Actions(selectTab: { [weak self] index in
            self?.selectTab(index)
        }, reloadFeed: { [weak self] in
            self?.model.reloadFeed()
        }, markAllRead: { [weak self] in
            self?.model.markAllRead()
        }, setMode: { [weak self] mode in
            self?.model.changeDisplayMode(mode)
        }, search: { [weak self] text in
            self?.searchQuery = text
            if self?.searchActive == true {
                self?.home?.handle("search", [.string(text)])
            }
        }, searchState: { [weak self] focused, animated in
            if focused {
                self?.showSearch(animated: animated)
            } else {
                self?.hideSearch(animated: animated)
            }
        }, searchResponder: { [weak self] responder in
            self?.context.isInGlobalSearch = responder
        })
        let feature = NewsHomeLoomLibrary.make(state: model.displayModeState, actions: actions, feeds: feeds)
        var initialState = NewsHomeLoomLibrary.initialState()
        initialState["page"] = .int(initialPage)
        initialState["pos"] = .int(initialPage)
        initialState["bottomInset"] = .double(Double(containerContentInsets.bottom))
        guard let home = LoomScreens.make(.bundled(id: "news.home", bundle: .module), environment: environment, account: context, state: initialState, libraries: feature.libraries, media: feature.media, layers: feature.layers, images: feature.images) as? LoomScreenController else {
            return
        }
        home.isEmbeddedPage = true
        home.pageExternalScroll = { [weak self] event in
            return self?.routeSearchWheel(event) ?? false
        }
        home.loadViewIfNeeded(frame)
        home.view.frame = genericView.bounds
        home.view.autoresizingMask = [.width, .height]
        genericView.autoresizesSubviews = true
        genericView.addSubview(home.view)
        self.home = home
        if let loomView = home.loomView {
            loomView.nativesFollowAncestorScale = true
            feeds.attach(view: loomView)
            loomView.postsFrameChangedNotifications = true
            homeFrameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: loomView, queue: .main) { [weak feeds] _ in
                feeds?.viewResized()
            }
        }
    }

    private func routeSearchWheel(_ event: NSEvent) -> Bool {
        guard !routingWheel, searchActive, let loomView = home?.loomView, loomView.window === event.window,
              loomView.convert(event.locationInWindow, from: nil).y < NewsHomeLoomLibrary.searchTop,
              let scroll = loomView.scrollElement(id: "posts") else {
            return false
        }
        routingWheel = true
        loomView.scrollWheel(with: event, scrolling: scroll)
        routingWheel = false
        return true
    }

    private func selectTab(_ index: Int) {
        if index == model.currentPage {
            model.scrollActiveListToTop()
        } else {
            model.selectPage(index) { _, _ in }
        }
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        guard isLoaded() else {
            return
        }
        model.setBottomInset(insets.bottom)
        home?.handle("insets", [.double(Double(insets.bottom))])
    }

    private func showSearch(animated: Bool) {
        guard !searchActive, isLoaded(), let feeds, let home else {
            return
        }
        searchCloseDisposable.set(nil)
        _ = feeds.openSearch()
        searchActive = true
        model.searchLink = NewsFeedModel.SearchLink(presentation: { [weak home] arguments in
            _ = home?.handle("presentation", arguments)
        }, tracking: { [weak home] shown, activity in
            _ = home?.handle("tracking", [.bool(shown), .bool(activity)])
        }, closeReveal: { [weak home] in
            home?.loomView?.closeReveal()
        })
        home.handle("searchOpen", [.int(feeds.searchSession)])
        home.handle("searching", [.bool(true), .bool(animated)])
        model.setSearchVisible(true)
        model.updatePill(animated: animated)
        let presentation = model.stateValue.with { $0 }
        home.handle("presentation", NewsSearchLoomLibrary.presentationArguments(mode: presentation.displayMode, rowModes: presentation.rowModes[2] ?? [:], expandedText: presentation.expandedText))
        model.trackNewsReading()
        home.handle("search", [.string(searchQuery)])
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(true), .bool(animated)])
        pagesDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(animated ? 0.3 : 0, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.home?.handle("pagesGone", [.bool(true)])
        }))
    }

    private func hideSearch(animated: Bool) {
        guard searchActive, let home else {
            return
        }
        searchActive = false
        model.searchLink = nil
        pagesDisposable.set(nil)
        home.handle("pagesGone", [.bool(false)])
        home.handle("dismiss")
        home.handle("searching", [.bool(false), .bool(animated)])
        model.setSearchVisible(false)
        model.updatePill(animated: animated)
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(false), .bool(animated)])
        model.searchDidClose()
        searchCloseDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.6, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.home?.handle("searchClosed")
            self?.feeds?.closeSearch()
        }))
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        guard context.layout != .minimisize else {
            return .invoked
        }
        guard let home else {
            return .rejected
        }
        let state = home.currentState
        if state["searchFocused"]?.isTruthy != true {
            return home.handle("focusSearch", [.null]) ? .invoked : .rejected
        } else if !(state["query"]?.text ?? "").isEmpty {
            return home.handle("cancelSearch") ? .invoked : .rejected
        }
        return .rejected
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        home?.handle("pinchReset", [])
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.isShown = true
        model.didAppear()

        context.window.set(handler: { [weak self] _ in
            return self?.escapeKeyAction() ?? .invokeNext
        }, with: self, for: .Escape, priority: .low)

        context.window.set(handler: { [weak self] _ in
            guard let self, !self.searchActive else { return .rejected }
            self.home?.handle("pick", [.int(self.model.currentPage == 1 ? 0 : 1)])
            return .invoked
        }, with: self, for: .Tab, priority: .high)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.window.removeAllHandlers(for: self)
        model.willDisappear()
        home?.handle("pinchCancel", [])
    }

    public override func windowDidBecomeKey() {
        super.windowDidBecomeKey()
        model.trackAddedReading()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.isShown = false
        model.didDisappear()
    }

    public override func focusSearch(animated: Bool, text: String? = nil) {
        _ = home?.handle("focusSearch", [text.map { .string($0) } ?? .null])
    }

    public override func scrollup(force: Bool = false) {
        super.scrollup(force: force)
        model.scrollActiveListToTop()
    }

    deinit {
        searchCloseDisposable.dispose()
        pagesDisposable.dispose()
        if let homeFrameObserver {
            NotificationCenter.default.removeObserver(homeFrameObserver)
        }
    }
}
