import Foundation
import InputDataUI
import TelegramCore

public enum BusinessLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("business.hours", bundle: .module)
        LoomScreenRegistry.register("business.links", bundle: .module) { context, _ in
            BusinessLinksLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("business.timezones", bundle: .module) { _, arguments in
            guard let selected = arguments.native("selected", as: TimeZoneList.Item.self) else {
                return nil
            }
            let timezones = arguments.native("timezones", as: [TimeZoneList.Item].self) ?? []
            return BusinessTimezonesLoomLibrary.make(timezones: timezones, selected: selected)
        }
        LoomScreenRegistry.register("business.linkname", bundle: .module)
        LoomScreenRegistry.register("business.hours.day", bundle: .module)
        LoomScreenRegistry.register("business.quickreplyname", bundle: .module) { _, _ in
            QuickReplyNameLibrary.make()
        }
        LoomScreenRegistry.registerScreen("business.location", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(media: BusinessLocationLoom.media(fallback: nil))
        }
    }
}
