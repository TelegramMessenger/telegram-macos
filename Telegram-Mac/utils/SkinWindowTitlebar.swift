import InputDataUI
import TelegramTheme
import LoomAppKit
import SwiftSignalKit
import AppKit

final class SkinWindowTitlebar {
    private let window: Window?
    private let unreadCount: Signal<Int32, NoError>
    private let appearance = MetaDisposable()
    private let unreadDisposable = MetaDisposable()
    private var observesUnread = false
    private var unread: Int32 = 0
    private var usesSkinBackground = false

    init(window: PlatformWindow, unreadCount: Signal<Int32, NoError>) {
        self.window = window as? Window
        self.unreadCount = unreadCount
        NotificationCenter.default.addObserver(self, selector: #selector(skinChanged), name: LoomSkinHost.changed, object: nil)
        appearance.set(appearanceSignal.start(next: { [weak self] _ in self?.apply() }))
        skinChanged()
    }

    @objc private func skinChanged() {
        let wanted = LoomSkinHost.titlebar?.unread == true
        if wanted != observesUnread {
            observesUnread = wanted
            unread = 0
            unreadDisposable.set(wanted ? (unreadCount |> deliverOnMainQueue).start(next: { [weak self] count in
                guard let self, self.unread != count else { return }
                self.unread = count
                self.apply()
            }) : nil)
        }
        apply()
    }

    private func apply() {
        window?.showsFilledTitlebar = LoomSkinHost.titlebar != nil
        if let bar = LoomSkinHost.titlebar {
            usesSkinBackground = true
            window?.backgroundColor = (theme.colors.isDark ? bar.night : bar.day).flatMap(NSColor.init(cgColor:)) ?? theme.colors.background.nsColor
            window?.title = bar.unread && unread > 0 ? "\(bar.text) (\(unread))" : bar.text
        } else if usesSkinBackground {
            usesSkinBackground = false
            window?.backgroundColor = theme.colors.grayBackground.nsColor
            window?.title = ""
        }
    }

    func cleanup() {
        NotificationCenter.default.removeObserver(self)
        appearance.dispose()
        unreadDisposable.dispose()
    }

    deinit {
        cleanup()
    }
}
