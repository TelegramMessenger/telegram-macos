import FeatureNavigation
import InAppSettings
import InputDataUI
import LoomCore
import TelegramContext

extension PremiumLimitController.LimitType {
    private var spec: (subsource: PremiumLogEventsSource.Subsource, def: KeyPath<PremiumLimitConfig, Int>?, prem: KeyPath<PremiumLimitConfig, Int>?) {
        switch self {
        case .pin: return (.dialog_pinned, \.dialog_pinned_limit_default, \.dialog_pinned_limit_premium)
        case .pinInArchive: return (.dialogs_folder_pinned, \.dialogs_folder_pinned_limit_default, \.dialogs_folder_pinned_limit_premium)
        case .savedGifs: return (.saved_gifs, \.saved_gifs_limit_default, \.saved_gifs_limit_premium)
        case .publicLink: return (.channels_public, \.channels_public_limit_default, \.channels_public_limit_premium)
        case .folders: return (.dialog_filters, \.dialog_filters_limit_default, \.dialog_filters_limit_premium)
        case .faveStickers: return (.stickers_faved, \.stickers_faved_limit_default, \.stickers_faved_limit_premium)
        case .chatInFolders: return (.dialog_filters_chats, \.dialog_filters_chats_limit_default, \.dialog_filters_chats_limit_premium)
        case .pinInFolders: return (.dialog_filters_pinned, \.dialog_filters_pinned_limit_default, \.dialog_filters_pinned_limit_premium)
        case .channels: return (.channels, \.channels_limit_default, \.channels_limit_premium)
        case .caption: return (.caption_length, \.caption_length_limit_default, \.caption_length_limit_premium)
        case .about: return (.about, \.about_length_limit_default, \.about_length_limit_premium)
        case .accounts: return (.accounts, nil, nil)
        case .sharedFolders: return (.communities_joined, \.communities_joined_limit_default, \.communities_joined_limit_premium)
        case .sharedInvites: return (.community_invites, \.community_invites_limit_default, \.community_invites_limit_premium)
        case .uploadFile: return (.upload_max_fileparts, \.upload_max_fileparts_default, \.upload_max_fileparts_premium)
        }
    }

    public var eventSource: PremiumLogEventsSource { .double_limits(subsource) }
    var subsource: PremiumLogEventsSource.Subsource { spec.subsource }

    func rawLimits(_ limits: PremiumLimitConfig) -> (free: Int, premium: Int) {
        if case .accounts = self { return (normalAccountsLimit, normalAccountsLimit + 1) }
        return (limits[keyPath: spec.def!], limits[keyPath: spec.prem!])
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
