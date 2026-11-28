import AppKit
import SwiftUI

enum HostedPages {
    @MainActor
    static func view(_ section: Section) -> NSView? {
        let page: AnyView
        switch section {
        #if DEBUG
        case .hudLab:
            page = AnyView(HUDLabView())
        #endif
        default:
            return nil
        }
        let view = NSHostingView(rootView: page.frame(maxWidth: .infinity, maxHeight: .infinity))
        view.sizingOptions = []
        return view
    }

    @MainActor
    static func desktop(_ controller: HarnessController) -> NSView {
        let view = NSHostingView(rootView: DesktopView(controller: controller).frame(maxWidth: .infinity, maxHeight: .infinity))
        view.sizingOptions = []
        return view
    }

    @MainActor
    static func onboarding() -> NSWindow {
        let controller = NSHostingController(rootView: DictationOnboardingView(dictation: DictationController.shared, store: DictationSettingsStore.shared))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled]
        return window
    }
}

@MainActor
final class DesktopWindowHost: NSObject, NSWindowDelegate {
    private static let shared = DesktopWindowHost()
    private let window: NSWindow

    static func show(from view: NSView? = nil) {
        let host = shared
        let shot = host.window.isVisible ? nil : view.flatMap { SettingsWindowMorph.snapshot(of: $0) }
        HarnessController.shared.desktopDetached = true
        DispatchQueue.main.async {
            if host.window.contentViewController == nil {
                let frame = host.window.frame
                let hosting = NSHostingController(rootView: DesktopWindow(controller: HarnessController.shared))
                hosting.sizingOptions = []
                host.window.contentViewController = hosting
                host.window.setFrame(frame, display: false)
            }
            let present = {
                host.window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            if let (image, source) = shot, SettingsWindowMorph.zoom(image, from: source, to: host.window.frame, shown: present) {
                return
            }
            present()
        }
    }

    private override init() {
        window = NSWindow(contentRect: NSMakeRect(0, 0, 1280, 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = L10n.tr("hostedPages.agent.desktop") //TODOLANG
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Teleharness.desktop")
    }

    func windowWillClose(_ notification: Notification) {
        HarnessController.shared.desktopDetached = false
        window.contentViewController = nil
    }
}
