import Foundation
import LoomCore

extension ClientMain {
    func installTabs() throws -> Screen {
        let bar = try app.screen("main.tabbar", background: "#00000000") { _ in }
        bar.emitted = { [weak app, weak bar] name, arguments in
            guard let app, let bar, app.screens["tabs"] === bar else { return false }
            switch name {
            case "tabOrderResult":
                app.show(["mainTabOrder": arguments.first ?? []])
                return true
            case "selectTabKey", "selectTab", "repeatTab", "play":
                guard let window = app.window else { return false }
                if name != "play", window.value("finding").isTruthy { window.unfocus() }
                return window.send(name, arguments)
            default:
                return false
            }
        }
        bar.resized = { [weak app, weak bar] size in
            guard let app, let bar, app.screens["tabs"] === bar else { return }
            app.window?.send("syncMainTabs")
            bar.send("layout", [.double(Double(size.width)), .double(Double(size.height)), false, .int(bar.count("tabs"))])
        }
        app.place(bar, "tabs")
        availableTabs(news: app.sample)
        return bar
    }

    func availableTabs(news: Bool) {
        app.show(["hasNews": .bool(news)])
        app.screens["tabs"]?.send("tabOrderInitial", [["contacts", "news", "chats", "settings"], .bool(news), true])
    }

    func updateTabs(_ arguments: [Value]) {
        app.screens["tabs"]?.send("tabs", arguments + [false, false, .double(Screen.scale), .string(Locale.current.decimalSeparator ?? "."), false])
    }

    func scrollToTop(_ key: String) {
        guard let screen = app.screens[key] else { return }
        var list: Element?
        if key == "news" {
            let id = "feed\(screen.value("feedPage").asInt ?? 0)"
            screen.root.forEachDescendant { if $0.style.id == id { list = $0 } }
        } else {
            list = screen.scroller
        }
        list?.scrollOffset.y = 0
        list?.sticksToBottom = false
    }
}
