import Cocoa
import InputDataUI
import TGUIKit

public enum ChatListLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("contacts.add", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(
                libraries: ContactsLoomLibrary.make(context: context)
            )
        }
        LoomScreenRegistry.register("main.update", bundle: .module, makeLibraries: { _, arguments in
            guard let update = arguments.native("update", as: MainUpdateContext.self) else {
                return nil
            }
            return MainShellLoomLibrary.make(update: update)
        })
        LoomScreenRegistry.registerScreen("chatlist.folders", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let folders = arguments.native("folders", as: ChatListLoomFoldersView.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: ChatListChromeLoomLibrary.make(folders: folders),
                images: ChatListRowLoomMenu.emojiImages(context: context),
                configure: { controller in
                    (controller as? LoomScreenController)?.isEmbeddedPage = true
                }
            )
        }
    }
}
