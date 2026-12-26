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
    public static var membersColor: PlatformColor { darkAppearance.colors.background }
    public static var blueStatusColor: PlatformColor { darkAppearance.colors.accent }

    public static var invite_listener: LoomPixelImage { themeImage(.iconVoiceChatInviteListener).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }
    public static var invite_speaker: LoomPixelImage { themeImage(.iconVoiceChatInviteSpeaker).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }
    public static var invite_link: LoomPixelImage { themeImage(.iconInviteViaLink).precomposed(GroupCallTheme.blueStatusColor.cgColor, flipVertical: true) }

    public static var minSize: CGSize { CGSize(width: 380, height: 600) }
    public static var minFullScreenSize: CGSize { CGSize(width: 380, height: 380) }
}
