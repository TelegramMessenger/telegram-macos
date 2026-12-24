import Foundation
import LoomCore
import PlatformServices
import Colors
import TelegramTheme

public enum VideoSourceMacMode {
    case video
    case screencast
    
}

public enum DominantVideo {
    public static let streamEndpoint = "unified"
}

public struct GroupCallTheme {
    public static var membersColor: PlatformColor { TelegramThemeHooks.shared.darkAppearance().colors.background }
    public static var blueStatusColor: PlatformColor { TelegramThemeHooks.shared.darkAppearance().colors.accent }

    public static var invite_listener: LoomPixelImage { TelegramThemeHooks.shared.image(.iconVoiceChatInviteListener).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }
    public static var invite_speaker: LoomPixelImage { TelegramThemeHooks.shared.image(.iconVoiceChatInviteSpeaker).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }
    public static var invite_link: LoomPixelImage { TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }

    public static var minSize: NSSize { NSMakeSize(380, 600) }
    public static var minFullScreenSize: NSSize { NSMakeSize(380, 380) }
}
