import AppKit
import TGUIKit
import TelegramCore
import TelegramTheme

private let story_privacy_some_users = TelegramThemeHooks.shared.image(.iconPeerStorySomeUsers).precomposed(.white)
private let story_privacy_contacts = TelegramThemeHooks.shared.image(.iconPeerStoryContacts).precomposed(.white)
private let story_privacy_close_friends = TelegramThemeHooks.shared.image(.iconPeerStoryCloseFriends).precomposed(.white)
private let story_pinned = TelegramThemeHooks.shared.image(.iconPeerStoryPinned).precomposed(.white)

final class LegacyStoryPrivacyView: ShadowView {
    private static let icon = TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(.white)
    
    private let imageView = ImageView()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(imageView)
        
        self.isEventLess = true
        self.imageView.isEventLess = true
        
        self.direction = .vertical(false)
        self.shadowBackground = NSColor.black.withAlphaComponent(0.25)
    }
    
    func update(_ privacy: EngineStoryPrivacy, isPinned: Bool, animated: Bool) {
        
        if isPinned {
            self.imageView.image = story_pinned
        } else {
            switch privacy.base {
            case .closeFriends:
                self.imageView.image = story_privacy_close_friends
            case .everyone:
                self.imageView.image = nil
            case .contacts:
                self.imageView.image = story_privacy_contacts
            case .nobody:
                self.imageView.image = story_privacy_some_users
            }
        }
      
        self.imageView.sizeToFit()
        
    }
    
    override func layout() {
        super.layout()
        self.imageView.centerY(x: frame.width - imageView.frame.width - 5)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
