import Cocoa
import LoomAppKit
import TelegramTheme

public enum VideoSourceMacMode {
    case video
    case screencast
    
}

public enum DominantVideo {
    public static let streamEndpoint = "unified"
}

public struct GroupCallTheme {
    public static var membersColor: NSColor { TelegramThemeHooks.shared.darkAppearance().colors.background }
    public static var blueStatusColor: NSColor { TelegramThemeHooks.shared.darkAppearance().colors.accent }

    public static var invite_listener: CGImage { TelegramThemeHooks.shared.image(.iconVoiceChatInviteListener).precomposed(GroupCallTheme.blueStatusColor, flipVertical: true) }
    public static var invite_speaker: CGImage { TelegramThemeHooks.shared.image(.iconVoiceChatInviteSpeaker).precomposed(GroupCallTheme.blueStatusColor, flipVertical: true) }
    public static var invite_link: CGImage { TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(GroupCallTheme.blueStatusColor, flipVertical: true) }

    public static var minSize: NSSize { NSMakeSize(380, 600) }
    public static var minFullScreenSize: NSSize { NSMakeSize(380, 380) }
}
