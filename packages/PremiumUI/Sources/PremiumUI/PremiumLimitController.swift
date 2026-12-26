import FeatureNavigation
import InAppSettings
import InputDataUI
import LoomCore
import TelegramContext

extension PremiumLimitController.LimitType {
    private var spec: (subsource: PremiumLogEventsSource.Subsource, limit: PremiumLimit?) {
        switch self {
        case .pin: return (.dialog_pinned, .pinnedChats)
        case .pinInArchive: return (.dialogs_folder_pinned, .archivedPinnedChats)
        case .savedGifs: return (.saved_gifs, .savedGifs)
        case .publicLink: return (.channels_public, .publicLinks)
        case .folders: return (.dialog_filters, .folders)
        case .faveStickers: return (.stickers_faved, .favoriteStickers)
        case .chatInFolders: return (.dialog_filters_chats, .folderChats)
        case .pinInFolders: return (.dialog_filters_pinned, .folderChats)
        case .channels: return (.channels, .channels)
        case .caption: return (.caption_length, .captionLength)
        case .about: return (.about, .aboutLength)
        case .accounts: return (.accounts, nil)
        case .sharedFolders: return (.communities_joined, .sharedFolders)
        case .sharedInvites: return (.community_invites, .folderLinks)
        case .uploadFile: return (.upload_max_fileparts, .uploadBytes)
        }
    }

    public var eventSource: PremiumLogEventsSource { .double_limits(subsource) }
    var subsource: PremiumLogEventsSource.Subsource { spec.subsource }

    func rawLimits(_ limits: PremiumLimitConfig) -> (free: Int, premium: Int) {
        guard let limit = spec.limit else { return (normalAccountsLimit, normalAccountsLimit + 1) }
        return (limits.value(limit, premium: false), limits.value(limit, premium: true))
    }

    var suppliedCount: Int? {
        switch self {
        case let .caption(count), let .about(count), let .accounts(count): return count
        case let .uploadFile(count): return count
        default: return nil
        }
    }
}

public enum PremiumLimitController {
    public typealias LimitType = PremiumLimitKind
}

func premiumLimitState(_ type: PremiumLimitController.LimitType, context: any AccountContextProtocol) -> Value {
    let group: Int
    if case let .pinInFolders(id) = type { group = Int(id.rawValue) } else { group = 0 }
    let limits = context.premiumLimits
    let raw = type.rawLimits(limits)
    return [
        "premium": .bool(context.isPremium), "blocked": .bool(context.premiumIsBlocked), "locked": .bool(limits.premium_purchase_blocked), "kind": .string(type.subsource.rawValue),
        "freeLimit": .int(raw.free), "premiumLimit": .int(raw.premium), "suppliedCount": type.suppliedCount.map(Value.int) ?? .null,
        "group": .int(group),
    ]
}

func premiumLimitNotice(_ limit: Value) -> String? {
    LoomMenuHost.evaluate("premium.limit", bundle: .module, handler: "describe", arguments: [limit])?.asString
}

public func showPremiumLimit(context: any AccountContextProtocol, type: PremiumLimitController.LimitType) {
    if context.isPremium {
        guard let notice = premiumLimitNotice(premiumLimitState(type, context: context)) else { return }
        LoomAppUI.info(notice, for: context.hostWindow)
    } else {
        LoomScreens.open("premium.limit", context: context, state: ["limit": premiumLimitState(type, context: context)], presentation: .modal)
    }
}
