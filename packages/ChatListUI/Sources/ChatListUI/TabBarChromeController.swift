import InputDataUI
import TelegramContext
import TGUIKit

func makeMainTabBarCapsule(context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, model: MainTabBarModel, menus: MainTabBarMenus? = nil) -> ViewController? {
    LoomScreens.make(.bundled(id: "main.tabbar", bundle: .module), environment: environment, account: context,
                     libraries: TabBarLoomLibrary.make(model: model, menus: menus), layers: model.layers, images: model.images)
}
