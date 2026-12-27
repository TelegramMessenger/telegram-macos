import InputDataUI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public protocol MainShell: AnyObject {
    var navigation: LoomNavigationHost { get }
    var settings: LoomScreenHost { get }
    var searchField: PlatformHost? { get }
    func closeForum()
    func focusSearch(animated: Bool, text: String?)
    func makeDownloadSearch()
    func showCalls()
    func showChatList()
    func showPreferences()
    func showComposeMenu()
    func selectChatFilter(_ id: Int32?)
    func newsChannelNavigationGuard() -> (() -> Bool)?
}

public protocol AccountPrivacyStore: AnyObject {
    var privacySettings: Signal<AccountPrivacySettings?, NoError> { get }
    func refreshPrivacy()
    func updatePrivacySettings(_ mutate: @escaping (inout AccountPrivacySettings) -> Void)
}

public extension AccountContextProtocol {
    func openPage<Page>(_: Page.Type = Page.self) -> Page? { (bindings.rootNavigation().controller as? LoomScreenController)?.pageSession as? Page }
    var mainShell: (any MainShell)? { ((bindings.mainController() as? LoomScreenController)?.hostObject("main.shell") as Weak<AnyObject>?)?.value as? any MainShell }
    var mainNavigation: LoomNavigationHost { mainShell?.navigation ?? bindings.rootNavigation() }
    var privacyStore: (any AccountPrivacyStore)? { ((mainShell?.settings as? LoomScreenController)?.hostObject("settings.root") as AnyObject?) as? any AccountPrivacyStore }
    var privacy: Signal<AccountPrivacySettings?, NoError> { privacyStore?.privacySettings ?? .single(nil) }
}
