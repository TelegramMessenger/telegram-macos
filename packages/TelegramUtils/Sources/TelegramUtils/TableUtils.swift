import Cocoa

import TGUIKit
import TelegramCore
#if SHARE
import TelegramThemeShare
#else
import TelegramTheme
#endif


public protocol ItemListItemTag {
    func isEqual(to other: ItemListItemTag) -> Bool
}

