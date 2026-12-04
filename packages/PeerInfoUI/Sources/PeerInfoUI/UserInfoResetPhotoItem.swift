import Foundation
import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext

final class UserInfoResetPhotoItem : PeerInfoRowItem {
    fileprivate let image: TelegramMediaImage?
    private let _user: TelegramUser
    let name: NSAttributedString
    let context: any AccountContextProtocol
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, string: String, style: ControlStyle = blueActionButton, user: TelegramUser, image: TelegramMediaImage?, viewType: PeerInfoViewType, customTheme: PeerInfoRowTheme? = nil, action: @escaping()->Void) {
        self.image = image
        self._user = user
        self.context = context
        self.name = .initialize(string: string, color: style.foregroundColor, font: style.font)
        super.init(initialSize, height: 42, stableId: stableId, viewType: viewType, action: action, customTheme: customTheme)
    }
    
    var user: TelegramUser {
        return _user.withUpdatedPhoto(image?.representations ?? [])
    }
    
    var nameWidth: CGFloat {
        width - viewType.innerInset.left - viewType.innerInset.right - 24 - viewType.innerInset.left
    }

    public override var accessibilityLabel: String? {
        let text = TGUIKitAccessibility.spokenText(name)
        return text.isEmpty ? nil : text
    }
    
    public override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }
    
    public override var accessibilityIncludesChildren: Bool {
        return false
    }
    
    public override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
    
}
