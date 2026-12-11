import InputDataUI
import TelegramContext
import TGUIKit

func makeMainTabBarCapsule(context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, model: MainTabBarModel, menus: MainTabBarMenus? = nil, source: LoomScreenSource = .bundled(id: "main.tabbar", bundle: .module)) -> ViewController? {
    LoomScreens.make(source, environment: environment, account: context,
                     libraries: TabBarLoomLibrary.make(model: model, menus: menus), layers: model.layers, images: model.images)
}
