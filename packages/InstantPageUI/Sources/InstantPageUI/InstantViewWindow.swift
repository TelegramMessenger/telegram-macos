import Cocoa
import InputDataUI
import InAppSettings
import KeyboardKey
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

private let instantViewArticleWidth: CGFloat = 720
private let instantViewHeaderHeight: CGFloat = 50
private var activeInstantView: InstantViewWindowPresentation?

private func instantViewWindow() -> InstantViewWindowPresentation? {
    activeInstantView
}

public func showInstantPage(_ page: InstantPageArticle) {
    if let presentation = instantViewWindow() {
        presentation.offer(page)
    } else {
        InstantViewWindowPresentation.show(page)
    }
}

public func showInstantPage(_ context: any AccountContextProtocol, url: String, webPage: TelegramMediaWebpage, message: String?, anchor: String? = nil) {
    showInstantPage(InstantPageArticle(context: context, url: url, webPage: webPage, message: message, anchor: anchor))
}

public func closeInstantView() {
    instantViewWindow()?.dismiss()
}

public func instantPagePerformFindAction(in window: NSWindow, action: NSTextFinder.Action) -> Bool {
    guard let presentation = instantViewWindow(), presentation.window === window else { return false }
    return presentation.stack.currentArticle?.performPageFind(action) ?? false
}

final class InstantViewWindowPresentation {
    let stack: InstantPageStack
    fileprivate var window: Window?
    private var screen: LoomScreenController?
    private let readiness = MetaDisposable()
    private let appearance = MetaDisposable()
    private var closeObserver: NSObjectProtocol?

    private init(stack: InstantPageStack, window: Window) {
        self.window = window
        self.stack = stack
    }

    static func show(_ page: InstantPageArticle) {
        guard let environment = (page.context as? LoomUIContextProviding)?.loomUI,
              let screen = NSScreen.main ?? page.context.window.screen,
              let controller = InstantPageViewController(page.context, url: page.url, webPage: page.webPage, message: page.message, anchor: page.initialAnchor, article: page) else { return }
        let scale = screen.backingScaleFactor
        let height = screen.frame.height * 0.7
        let frame = NSRect(
            x: screen.frame.minX + floorToScreenPixels(scale, (screen.frame.width - instantViewArticleWidth) / 2),
            y: screen.frame.minY + floorToScreenPixels(scale, (screen.frame.height - height) / 2),
            width: instantViewArticleWidth,
            height: height
        )
        let window = Window(
            contentRect: frame,
            styleMask: [.closable, .resizable, .miniaturizable, .fullSizeContentView, .titled, .unifiedTitleAndToolbar, .texturedBackground],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.name = "Telegram.InstantViewWindow"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 500, height: 600)

        let stack = InstantPageStack(root: page, controller: controller, values: [
            "spaceScroll": .bool(FastSettings.instantViewScrollBySpace),
            "fullScreen": .bool(window.isFullScreen)
        ])
        stack.window = window
        stack.pageSize = NSSize(width: min(frame.width, instantViewArticleWidth), height: max(0, frame.height - instantViewHeaderHeight))
        let presentation = InstantViewWindowPresentation(stack: stack, window: window)
        guard let screen = LoomScreens.controller(
            "instantPage.instantView",
            environment: environment,
            account: page.context,
            native: ["presentation": presentation],
            onResult: { [weak presentation] _ in
                presentation?.close()
            }
        ) as? LoomScreenController else { return }
        presentation.attach(screen, to: window)
    }

    func offer(_ page: InstantPageArticle) {
        stack.offer(page) { id in
            _ = self.screen?.handle("openPage", [.string(id)])
        }
    }

    func dismiss() {
        if screen?.handle("dismiss") != true {
            close()
        }
    }

    private func attach(_ screen: LoomScreenController, to window: Window) {
        self.screen = screen
        let bounds = window.contentView?.bounds ?? .zero
        screen._frameRect = bounds
        stack.pageSizeProvider = { [weak window] in
            let bounds = window?.contentView?.bounds ?? .zero
            return NSSize(width: min(bounds.width, instantViewArticleWidth), height: max(0, bounds.height - instantViewHeaderHeight))
        }
        window.contentView = screen.view
        stack.attach(screen, window: window)
        activeInstantView = self
        window.initSaver()

        stack.start(observing: window)
        appearance.set(appearanceSignal.start(next: { [weak window] appearance in
            window?.appearance = appearance.presentation.appearance
            window?.backgroundColor = appearance.presentation.colors.grayBackground
        }))

        window.closeInterceptor = { [weak screen] in screen?.handle("closeWindow") ?? false }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            self?.releaseWindow()
        }
        routeKeyboard(from: window, to: screen)
        stack.viewWillAppear(true)
        stack.viewDidAppear(true)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)

        readiness.set((stack.rootReady |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak window] _ in
            window?.makeKeyAndOrderFront(nil)
        }))
    }

    private func routeKeyboard(from window: Window, to screen: LoomScreenController) {
        for key in [KeyboardKey.F, .G] {
            window.set(handler: { [weak self] event in
                let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
                let action: NSTextFinder.Action
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "f" where modifiers == [.command]: action = .showFindInterface
                case "g" where modifiers == [.command]: action = .nextMatch
                case "g" where modifiers == [.command, .shift]: action = .previousMatch
                default: return .invokeNext
                }
                return self?.stack.currentArticle?.performPageFind(action) == true ? .invoked : .invokeNext
            }, with: screen, for: key, priority: .modal)
        }
        let keys: [(KeyboardKey, NSEvent.ModifierFlags?, HandlerPriority, String)] = [
            (.Escape, nil, .low, "escape"),
            (.Space, nil, .low, "space"),
            (.Space, [.shift], .medium, "shiftSpace")
        ]
        for (key, modifiers, priority, name) in keys {
            window.set(handler: { [weak screen, weak self] _ in
                if name == "escape", self?.stack.currentArticle?.dismissPageFind() == true { return .invoked }
                if self?.stack.currentArticle?.isEditingFindText == true { return .invokeNext }
                return screen?.handle("key", [.string(name)]) == true ? .invoked : .rejected
            }, with: screen, for: key, priority: priority, modifierFlags: modifiers)
        }
    }

    private func close() {
        _ = stack.currentArticle?.dismissPageFind()
        guard let window else { return }
        readiness.dispose()
        if let screen {
            window.removeAllHandlers(for: screen)
            screen.viewWillDisappear(false)
        }
        stack.viewWillDisappear(false)
        window.closeInterceptor = nil
        closeAllModals(window: window)
        window.close()
        stack.viewDidDisappear(false)
        screen?.viewDidDisappear(false)
        releaseWindow()
    }

    private func releaseWindow() {
        guard let observer = closeObserver else { return }
        closeObserver = nil
        NotificationCenter.default.removeObserver(observer)
        readiness.dispose()
        stack.stop()
        window?.closeInterceptor = nil
        DispatchQueue.main.async { [self] in
            if activeInstantView === self {
                activeInstantView = nil
            }
        }
    }

    deinit {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
        readiness.dispose()
        appearance.dispose()
    }
}
