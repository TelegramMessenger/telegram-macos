import TelegramCore; import ChatCore; import InputDataUI; import AppWiring
import Postbox
import SwiftSignalKit
import LoomAppKit
import LoomUI
import AppKit
import FeatureScreensUI
import TelegramMedia
import EntertainmentUI
import TelegramContext
import TelegramTheme
import TelegramUtils

extension AccountContext { var window: Window { hostWindow as! Window } }

private func installAccountWindowContent(on window: Window) {
    guard let nativeContent = window.contentView else { return }
    let content = FlippableView(frame: nativeContent.frame)
    content.flip = false
    content.wantsLayer = nativeContent.wantsLayer
    content.autoresizingMask = nativeContent.autoresizingMask
    content.autoresizesSubviews = nativeContent.autoresizesSubviews
    window.contentView = content
}

final class SupportAccountContext {
    
    private let didUpdate: () -> Void
    
    private let applicationContext: SharedApplicationContext
    
    var accountIds: [AccountRecordId] { contexts.map { $0.context.account.id } }
    
    private final class AccountWindow {
        let application: AuthorizedApplicationContext
        private weak var owner: SupportAccountContext?
        private let subscriptions = DisposableSet()
        private(set) var closed = false

        var context: AccountContext { application.context }

        init(application: AuthorizedApplicationContext, owner: SupportAccountContext) {
            self.application = application
            self.owner = owner
            subscriptions.add(context.isUnavailable.start(next: { [weak self] _ in
                Queue.mainQueue().async { [weak self] in self?.close() }
            }))
        }

        func close() {
            guard !closed else { return }
            closed = true
            owner?.close(account: context.account)
        }

        func presentWhenReady() {
            subscriptions.add((application.ready |> deliverOnMainQueue).start(next: { [weak self] _ in
                guard let self, !self.closed else { return }
                self.context.window.makeKeyAndOrderFront(self.owner)
            }))
        }

        func dispose() {
            closed = true
            subscriptions.dispose()
        }
    }

    private var contexts: [AccountWindow] = [] { didSet { didUpdate() } }
    private var windows: [Window] = []
    init(applicationContext: SharedApplicationContext, didUpdate: @escaping () -> Void) {
        self.didUpdate = didUpdate
        self.applicationContext = applicationContext
        chats.register()
    }
    
    func find(_ id: AccountRecordId) -> AccountContext? {
        contexts.first { $0.context.account.id == id }?.context
    }

    let chats = ChatWindows<SharedAccountContext, AccountContext>(open: { parent, size, minimum in
        let frame = Platform.current.screens.main?.frame ?? NSMakeRect(0, 0, 1920, 1080)
        let window = Window(contentRect: size.centered(in: frame), styleMask: [.closable, .miniaturizable, .resizable, .titled], backing: .buffered, defer: true)
        window.minSize = minimum
        window.isReleasedWhenClosed = false
        installAccountWindowContent(on: window)
        return AccountContext(sharedContext: parent.sharedContext, window: window, account: parent.account, isSupport: false, isExternal: true, initialData: AccountContextInitialData(isPremium: parent.isPremium, appConfiguration: .init(value: parent.appConfiguration)))
    }, show: { chat in
        let window: Window = chat.context.window
        telegramUpdateTheme(theme, window: window, animated: false)
        ChatComponentsHooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
        let windowControls = DetachedWindowControls.install(on: window, palette: theme.colors)
        let navigationBarEdgeInset: CGFloat = 12
        windowControls.reservedWidthChanged = { [weak navigation = chat.navigation] width in
            navigation?.navigationBarLeftPosition = max(0, width - navigationBarEdgeInset)
        }
        window.contentView?.addSubview(chat.split.view)
        windowControls.bringToFront()
        chat.subscriptions.add((themeSignal |> deliverOnMainQueue).start(next: { [weak windowControls] theme in
            windowControls?.apply(theme.colors)
        }))
        window.set(shortcut: "lock_passcode", with: chat.navigation, priority: .supreme) { _ -> KeyHandlerResult in
            appDelegate?.sharedApplicationContextValue?.notificationManager.updatePasslock()
            return .invoked
        }
    }, account: { appDelegate?.accountContext(for: $0) }, peer: { ChatController.binding($0)?.chatLocation.peerId },
       entertainment: { EntertainmentPanel.screen(context: $0) }, isLocked: { appDelegate?.isPasscodeLocked ?? .single(false) })

    func open(account: Account) {
        let folders = chatListFilterPreferences(engine: TelegramEngine(account: account))
        let initialData = account.postbox.transaction { AccountContextInitialData.read($0, peerId: account.peerId) }
        let data = combineLatest(folders, initialData, TelegramEngine(account: account).accountData.simBindState()) |> deliverOnMainQueue |> take(1)
        _ = data.start(next: { [self] folders, initialData, state in
            if state?.restricted == true {
                self.applicationContext.sharedContext.switchToAccount(id: account.id, action: nil)
                return
            }
            if let window = self.find(account.id)?.window {
                window.makeKeyAndOrderFront(nil)
                window.deminiaturize(nil)
                return
            }
            
            let sharedContext = self.applicationContext.sharedContext
            
            let window: Window
            if self.windows.isEmpty {
                window = Window(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.closable, .miniaturizable, .resizable, .titled], backing: .buffered, defer: true)
                window.styleMask.insert(.fullSizeContentView)
                if System.liquidGlass, #available(macOS 26, *) {
                    let toolbar = NSToolbar(identifier: "window")
                    toolbar.allowsUserCustomization = false
                    toolbar.allowsDisplayModeCustomization = false
                    window.toolbar = toolbar
                }
                window.toolbar?.showsBaselineSeparator = false
                window.titlebarAppearsTransparent = true
                
                window.titleVisibility = .hidden

                window.isReleasedWhenClosed = false
                installAccountWindowContent(on: window)

                if !System.liquidGlass {
                    window.setTrafficLightsInset(NSPoint(x: 10, y: 6))
                }
            } else {
                window = self.windows.removeFirst()
            }
            
            let context = AccountContext(sharedContext: sharedContext, window: window, account: account, isSupport: true, initialData: initialData)
            let applicationContext = AuthorizedApplicationContext(window: window, context: context, launchSettings: LaunchSettings.defaultSettings, callSession: sharedContext.getCrossAccountCallSession(), groupCallContext: sharedContext.getCrossAccountGroupCall(), inlinePlayerContext: sharedContext.getCrossInlinePlayer(), folders: folders)

            let entry = AccountWindow(application: applicationContext, owner: self)
            if entry.closed {
                entry.dispose()
                self.windows.append(window)
                return
            }

            applicationContext.rootView.frame = window.contentView?.bounds ?? applicationContext.rootView.frame
            window.contentView?.addSubview(applicationContext.rootView, positioned: .below, relativeTo: window.contentView?.subviews.first)
            window.closeInterceptor = { [weak entry] in
                entry?.close()
                return true
            }

            telegramUpdateTheme(theme, window: window, animated: false)
            applicationContext.applyNewTheme()
            self.contexts.append(entry)
            entry.presentWhenReady()
        })
        
    }
    
    private func close(account: Account) {
        guard let index = contexts.firstIndex(where: { $0.context.account.id == account.id }) else { return }
        self.contexts[index].dispose()
        let value = self.contexts.remove(at: index)
        value.context.window.closeInterceptor = nil
        self.windows.append(value.context.window)
        value.context.window.orderOut(nil)
        value.context.window.contentView?.subviews = []
    }
    
    func enumerateApplicationContext(_ f:(AuthorizedApplicationContext)->Void) {
        contexts.forEach { f($0.application) }
    }
    
    deinit {
        contexts.forEach { $0.dispose() }
    }
}
