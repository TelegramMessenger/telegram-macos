import Cocoa
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import TelegramContext
import TelegramTheme
import TGUIKit

final class ChatListFolderIconLoomLibrary {
    private final class Owner {
        weak var controller: ViewController?
    }

    let libraries = LoomLibraries([LoomTelegramLibraries.folderIcon])
    let images: ChatListFilterImages
    let size: NSSize
    private let owner = Owner()

    init(context: any AccountContextProtocol, environment: SidebarUIEnvironment, select: @escaping (FolderIcon) -> Void) {
        let images = ChatListFilterImages(account: context.account, environment: environment, fallback: (context as? LoomUIContextProviding)?.loomImages)
        images.use(theme)
        self.images = images
        self.size = NSMakeSize(40 * 5 + 20, ceil(CGFloat(allSidebarFolderIcons.count) / 5) * 40 + 20)
        let icons: Value = .list(allSidebarFolderIcons.enumerated().map { index, icon in
            .record([
                "id": .int(index),
                "image": .string(images.icon(icon)),
                "label": .string(icon.emoticon.emoji ?? L.voiceOver.commonEmoji),
            ])
        })
        libraries.implementSource("folderIcon.icons") { _, _, update in
            update(icons)
            return {}
        }
        let owner = self.owner
        libraries.implementAction("folderIcon.select") { args, _ in
            guard let index = args.first?.asInt, allSidebarFolderIcons.indices.contains(index) else { return }
            select(allSidebarFolderIcons[index])
            owner.controller?.closePopover()
        }
    }

    var meta: [String: Value] {
        ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    }

    func attach(_ controller: ViewController?) {
        guard let screen = controller as? LoomScreenController else { return }
        owner.controller = screen
        screen.bar = .init(height: 0)
        screen._frameRect = NSRect(origin: .zero, size: size)
    }
}
