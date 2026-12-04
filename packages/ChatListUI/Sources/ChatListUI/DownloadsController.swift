import Foundation
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomUI

public func DownloadsController<Context: AccountContextProtocol>(context: Context, searchValue: Signal<String, NoError>) -> ViewController {
    guard let baseEnvironment = (context as? LoomUIContextProviding)?.loomUI else {
        return ViewController()
    }
    let environment = baseEnvironment.derived {
        var context = baseEnvironment.refreshTheme()
        context.theme.nativeFonts["fileRowTitle"] = .medium(13)
        context.theme.nativeFonts["fileRowMetadata"] = .normal(12.5)
        context.theme.nativeFonts["fileRowFinder"] = .normal(13)
        return context
    }
    let screen = DownloadsLoomLibrary.make(context: context, searchValue: searchValue)
    let controller = LoomScreens.make(.bundled(id: "chatlist.downloads", bundle: .module), environment: environment, account: context, title: "", libraries: screen.libraries, images: screen.images) ?? ViewController()
    controller.bar = .init(height: 0)
    return controller
}
