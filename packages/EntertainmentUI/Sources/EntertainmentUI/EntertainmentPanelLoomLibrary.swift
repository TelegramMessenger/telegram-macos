import Cocoa
import InAppSettings
import LoomCore
import LoomTelegram
import SwiftSignalKit

enum EntertainmentPanelLoomLibrary {
    struct Actions {
        let show: (EntertainmentState) -> Void
        let closePremium: () -> Void
        let premiumBoarding: () -> Void
        let scrollUp: (EntertainmentState) -> Void
        let selected: (Int) -> Void
        let paging: (Double, Bool) -> Void
    }

    struct ShellSettings {
        let floating: Bool
        let liquidGlass: Bool
        let blurEnabled: Bool
        let liteBlur: Bool

        var value: Value {
            .record([
                "floating": .bool(floating),
                "liquidGlass": .bool(liquidGlass),
                "blurEnabled": .bool(blurEnabled),
                "liteBlur": .bool(liteBlur),
            ])
        }
    }

    static let pagePrefix = "entertainment.page:"

    static func initialState(index: Int) -> [String: Value] {
        ["page": .int(index)]
    }

    static func id(_ state: EntertainmentState) -> String {
        switch state {
        case .emoji:
            return "emoji"
        case .stickers:
            return "stickers"
        case .gifs:
            return "gifs"
        }
    }

    static func state(_ id: String?) -> EntertainmentState? {
        switch id {
        case "emoji":
            return .emoji
        case "stickers":
            return .stickers
        case "gifs":
            return .gifs
        default:
            return nil
        }
    }

    static func record(tabs: [EntertainmentState], edge: Bool, backing: NSColor, overrideDark: Bool?, dark: Bool) -> Value {
        .record([
            "tabs": .list(tabs.map { .string(id($0)) }),
            "edge": .bool(edge),
            "backing": backingRGB(backing),
            "overrideDark": overrideDark.map(Value.bool) ?? .null,
            "dark": .bool(dark),
        ])
    }

    static func make(state: Signal<Value, NoError>, shell: Signal<Value, NoError>, premium: Signal<Value, NoError>, actions: Actions) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("entertainmentPanel.state") { _, _, update in
            let disposable = (state |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("entertainmentPanel.shell") { _, _, update in
            let disposable = (shell |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("entertainmentPanel.premium") { _, _, update in
            let disposable = (premium |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("entertainmentPanel.closePremium") { _, _ in
            actions.closePremium()
        }
        libraries.implementAction("entertainmentPanel.premiumBoarding") { _, _ in
            actions.premiumBoarding()
        }
        libraries.implementAction("entertainmentPanel.show") { args, _ in
            guard let tab = self.state(args.first?.asString) else { return }
            actions.show(tab)
        }
        libraries.implementAction("entertainmentPanel.scrollUp") { args, _ in
            guard let tab = self.state(args.first?.asString) else { return }
            actions.scrollUp(tab)
        }
        libraries.implementAction("entertainmentPanel.selected") { args, _ in
            guard let index = args.first?.asInt else { return }
            actions.selected(index)
        }
        libraries.implementAction("entertainmentPanel.paging") { args, _ in
            guard let position = args.first?.asDouble else { return }
            actions.paging(position, args.count > 1 && args[1].isTruthy)
        }
        return libraries
    }

    private static func backingRGB(_ color: NSColor) -> Value {
        guard let rgb = color.usingColorSpace(.sRGB) else { return .null }
        return .record([
            "red": .double(Double(rgb.redComponent)),
            "green": .double(Double(rgb.greenComponent)),
            "blue": .double(Double(rgb.blueComponent)),
        ])
    }
}
