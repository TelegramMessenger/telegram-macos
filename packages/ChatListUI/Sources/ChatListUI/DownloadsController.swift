import LoomAppKit
import SwiftSignalKit
import TelegramContext
import InputDataUI
import TelegramMediaImages

func DownloadsController<Context: AccountContextProtocol>(context: Context, searchValue: Signal<String, NoError>) -> LoomScreenController? {
    guard let baseEnvironment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let environment = baseEnvironment.derived {
        var context = baseEnvironment.refreshTheme()
        context.theme.nativeFonts["fileRowTitle"] = .medium(13)
        context.theme.nativeFonts["fileRowMetadata"] = .normal(12.5)
        context.theme.nativeFonts["fileRowFinder"] = .normal(13)
        return context
    }
    let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    guard let controller = LoomScreens.make(.bundled(id: "chatlist.downloads", bundle: .module), environment: environment, account: context, images: images) as? LoomScreenController else { return nil }
    let resources = controller.hostObject("downloads") { DownloadResources(context, searchValue, images) }
    controller.onPublish = { [weak controller] value in
        guard let controller, let args = value.asList, args.count == 2 else { return }
        resources.present(args[0].text, id: args[1].text, screen: controller)
    }
    controller.barHeight = 0
    return controller
}
