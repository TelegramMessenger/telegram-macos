import LoomCore
import LoomTelegram

public struct WidgetHiddenSpaceCard {
    public let explain: () -> Void
    public let hideChats: () -> Void
    public let leave: () -> Void

    public init(explain: @escaping () -> Void, hideChats: @escaping () -> Void, leave: @escaping () -> Void) {
        self.explain = explain
        self.hideChats = hideChats
        self.leave = leave
    }
}

enum WidgetHiddenSpaceLoomLibrary {
    static func make(card: WidgetHiddenSpaceCard) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("widgetHiddenSpace.explain") { _, _ in
            card.explain()
        }
        libraries.implementAction("widgetHiddenSpace.hideChats") { _, _ in
            card.hideChats()
        }
        libraries.implementAction("widgetHiddenSpace.leave") { _, _ in
            card.leave()
        }
        return libraries
    }
}
