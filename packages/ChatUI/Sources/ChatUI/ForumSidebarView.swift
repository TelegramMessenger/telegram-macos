import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramContext
import Postbox
import SwiftSignalKit

public protocol ForumSidebarRowsContent: AnyObject {
    var view: NSView { get }
    var searchView: NSView { get }
    func setBackingScale(_ scale: CGFloat)
    func updateLocalizationAndTheme(theme: PresentationTheme)
    func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)
    func search(query: String?, peerId: PeerId, loadingUpdated: @escaping (Bool) -> Void)
    func selectSearchResult()
}

final class ForumSidebarController: GenericViewController<ForumSidebarView>, TrailingOverlayAdaptable {
    private let context: any AccountContextProtocol
    private var compactOverlay = false
    private var newTopicRequested = false
    private var isPresented = false
    private var pendingUpdate: ((ForumSidebarView) -> Void)?
    private let appearanceDisposable = MetaDisposable()
    var onSelect: ((Int64?, MessageId?) -> Void)?
    var onNewTopic: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onNavigationChanged: (() -> Void)?

    init(context: any AccountContextProtocol) {
        self.context = context
        super.init(frame: NSMakeRect(0, 0, 358, 0))
        bar = .init(height: 0)
        insets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 8)
        context.bindings.rootNavigation().add(listener: WeakReference(value: self))
    }

    override func initializer() -> ForumSidebarView {
        let view = ForumSidebarView(frame: initializationRect, context: context)
        view.onSelect = { [weak self] threadId, messageId in
            guard let self else { return }
            self.onSelect?(threadId, messageId)
            if self.compactOverlay {
                self.onDismiss?()
            }
        }
        view.onNewTopic = { [weak self] in self?.requestNewTopic() }
        return view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            self?.updateLocalizationAndTheme(theme: appearance.presentation)
        }))
        readyOnce()
    }

    deinit {
        appearanceDisposable.dispose()
    }

    override func navigationWillChangeController() {
        super.navigationWillChangeController()
        onNavigationChanged?()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isPresented = true
        if let pendingUpdate {
            self.pendingUpdate = nil
            pendingUpdate(genericView)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        isPresented = false
        super.viewWillDisappear(animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        newTopicRequested = false
        context.window.set(handler: { [weak self] _ in
            guard let self, !hasModals(self.context.window), !contextMenuOnScreen() else { return .rejected }
            return self.escapeKeyAction()
        }, with: self, for: .Escape, priority: .supreme)
        context.window.set(handler: { [weak self] _ in
            guard let self, !hasModals(self.context.window), !contextMenuOnScreen() else { return .rejected }
            self.genericView.focusSearch()
            return .invoked
        }, with: self, for: .K, priority: .high, modifierFlags: [.command])
        context.window.set(handler: { [weak self] _ in
            guard let self, !hasModals(self.context.window), !contextMenuOnScreen() else { return .rejected }
            return self.genericView.activateSearchResult() ? .invoked : .rejected
        }, with: self, for: .Return, priority: .modal, modifierFlags: [])
    }

    override func viewDidDisappear(_ animated: Bool) {
        context.window.removeAllHandlers(for: self)
        genericView.cancelSearch()
        super.viewDidDisappear(animated)
    }

    func performNewTopic() { requestNewTopic() }

    private func requestNewTopic() {
        guard !newTopicRequested else { return }
        newTopicRequested = true
        if compactOverlay {
            onDismiss?()
        }
        onNewTopic?()
    }

    override func escapeKeyAction() -> KeyHandlerResult {
        if compactOverlay {
            onDismiss?()
            return .invoked
        }
        return genericView.cancelSearch() ? .invoked : .rejected
    }

    func set(items: [MonoforumItem], selectedThreadId: Int64?, title: String, peerId: PeerId, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer) {
        let update: (ForumSidebarView) -> Void = { view in
            view.set(items: items, selectedThreadId: selectedThreadId, title: title, peerId: peerId, kind: kind, parentPeer: parentPeer)
        }
        if isPresented {
            update(genericView)
        } else {
            pendingUpdate = update
        }
    }

    var isCompactOverlay: Bool { compactOverlay }

    func setTrailingOverlayMode(_ compact: Bool) {
        compactOverlay = compact
    }

    func dismissTrailingOverlay() {
        onDismiss?()
    }
}
