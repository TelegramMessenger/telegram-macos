import Foundation
import LoomCore
import LoomTelegramAPI

final class ClientSheet {
    struct Style {
        var title = ""
        var width = 340
        var button = ""
        var closes = true
        var isDark = false
    }

    private unowned let app: ClientApp
    private lazy var badges = ClientBadges(app)
    private var shown: (screen: Screen, style: Style, done: (Value) -> Void)?
    private var record = Value.null

    init(_ app: ClientApp) { self.app = app }

    func show(_ id: String, _ state: [String: Value], _ style: Style, backend: any LoomAppDataBackend, draw: @escaping (String, Canvas, CGRect, Screen?) -> Bool = { _, _, _, _ in false }, _ done: @escaping (Value) -> Void = { _ in }) {
        close()
        app.appearance.staysDark = style.isDark
        do {
            let made = try app.screen(id, state: state, backend: { _ in backend }) { [weak self] libraries in
                libraries.implementAction("ui.done") { arguments, call in self?.finish(arguments.first ?? .null, from: call) }
                libraries.implementAction("ui.publish") { arguments, call in self?.current(call)?.done(arguments.first ?? .null) }
            }
            badges.attach(made)
            made.draw { [weak made, badges] in badges.draw($0, $1, $2) || draw($0, $1, $2, made) }
            made.settled = { [weak self] in
                self?.present()
                return false
            }
            shown = (made, style, done)
            _ = made.send("appear")
            made.frame(CGSize(width: style.width, height: 900), scale: Screen.scale, time: 0)
            app.place(made, "sheet")
        } catch {
            Log.warn("\(error)")
        }
    }

    func close() {
        guard let screen = shown?.screen else { return }
        (shown, record) = (nil, .null)
        app.appearance.staysDark = false
        _ = screen.send("willDisappear")
        app.place(nil, "sheet")
        app.show(["sheet": .null])
    }

    func handle(_ name: String, _ arguments: [Value]) -> Bool {
        guard arguments.first == "sheet" else { return false }
        switch name {
        case "modalClosed": if shown?.screen.send("close") == false { close() }
        case "modalPrimary": _ = shown?.screen.send("primary")
        default: return false
        }
        return true
    }

    private func current(_ call: LoomCall) -> (screen: Screen, style: Style, done: (Value) -> Void)? {
        guard let shown, shown.screen === call.origin as? Screen else { return nil }
        return shown
    }

    private func finish(_ value: Value, from call: LoomCall) {
        guard let done = current(call)?.done else { return }
        close()
        done(value)
    }

    private func present() {
        guard let (screen, style, _) = shown else { return }
        var pages = screen.root.kind.isScroll ? [screen.root] : []
        screen.root.forEachDescendant { if $0.kind.isScroll { pages.append($0) } }
        let made: Value = [
            "title": .string(style.title), "button": .string(style.button), "closes": .bool(style.closes), "loading": .bool(screen.value("button").fields?["loading"]?.isTruthy == true),
            "width": .double(screen.value("width").asDouble ?? Double(style.width)), "content": .double(Double(pages.first?.contentSize.height ?? screen.root.frame.height)),
        ]
        guard record != made else { return }
        record = made
        app.show(["sheet": made])
    }
}
