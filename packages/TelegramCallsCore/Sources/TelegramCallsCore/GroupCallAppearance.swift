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
    public static var minSize: CGSize { CGSize(width: 380, height: 600) }
    public static var minFullScreenSize: CGSize { CGSize(width: 380, height: 380) }
}
