#if DEBUG || LOOM_BENCH
import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import InlineStickerLayer

public enum ChatListFolderMenuBench {
    public static func item(_ title: String, entities: [MessageTextEntity] = [], enableAnimations: Bool = true, checked: Bool, enabled: Bool, nativeCaption: Bool, context: any AccountContextProtocol) -> ContextMenuItem {
        let attr = NSMutableAttributedString()
        attr.append(string: title, color: theme.colors.text, font: .normal(.text))
        InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities, isPremium: true, playPolicy: enableAnimations ? nil : .framesCount(1))
        let custom: (() -> NSView?)? = nativeCaption ? { ChatListRowLoomMenu.folderCaption(attr, context: context) } : nil
        let item = ChatListFolderMenuItem(title, handler: {}, state: checked ? .on : nil, attributedTitle: attr, customTextView: custom)
        item.isEnabled = enabled
        return item
    }
}
#endif
