import TelegramCore
import Postbox
import ColorPalette

public extension Peer {
    var namePeerColor: PeerNameColor? {
        guard case let .preset(color)? = nameColor else { return nil }
        return color
    }

    func hasBannedRights(_ flags: TelegramChatBannedRightsFlags) -> Bool {
        switch self {
        case let channel as TelegramChannel: return channel.hasBannedPermission(flags) != nil
        case let group as TelegramGroup: return group.hasBannedPermission(flags)
        default: return false
        }
    }
}

public extension PeerNameColors {
    func get(_ color: PeerNameColor, dark: Bool = false) -> Colors {
        if dark, let colors = darkColors[color.rawValue] {
            return colors
        }
        return colors[color.rawValue] ?? PeerNameColors.defaultSingleColors[5]!
    }
}
