import FeatureNavigation
import InAppSettings
import InputDataUI
import LoomCore
import TelegramContext
import TelegramUtils

private struct LimitSpec {
    let subsource: PremiumLogEventsSource.Subsource
    let locked: (String) -> String
    let def: KeyPath<PremiumLimitConfig, Int>?
    let prem: KeyPath<PremiumLimitConfig, Int>?

    init(_ subsource: PremiumLogEventsSource.Subsource, _ locked: @escaping (String) -> String, _ def: KeyPath<PremiumLimitConfig, Int>? = nil, _ prem: KeyPath<PremiumLimitConfig, Int>? = nil) {
        self.subsource = subsource; self.locked = locked
        self.def = def; self.prem = prem
    }
}

extension PremiumLimitController.LimitType {
    private var spec: LimitSpec {
        switch self {
        case .pin: return .init(.dialog_pinned, L.premium.limitLockedPinInfo, \.dialog_pinned_limit_default, \.dialog_pinned_limit_premium)
        case .pinInArchive: return .init(.dialogs_folder_pinned, L.premium.limitLockedPinInArchiveInfo, \.dialogs_folder_pinned_limit_default, \.dialogs_folder_pinned_limit_premium)
        case .savedGifs: return .init(.saved_gifs, L.premium.limitLockedSavedGifsInfo, \.saved_gifs_limit_default, \.saved_gifs_limit_premium)
        case .publicLink: return .init(.channels_public, { _ in L.premium.limitLockedPublicLinkInfo }, \.channels_public_limit_default, \.channels_public_limit_premium)
        case .folders: return .init(.dialog_filters, L.premium.limitLockedFoldersInfo, \.dialog_filters_limit_default, \.dialog_filters_limit_premium)
        case .faveStickers: return .init(.stickers_faved, L.premium.limitLockedFaveStickersInfo, \.stickers_faved_limit_default, \.stickers_faved_limit_premium)
        case .chatInFolders: return .init(.dialog_filters_chats, L.premium.limitLockedChatInFoldersInfo, \.dialog_filters_chats_limit_default, \.dialog_filters_chats_limit_premium)
        case .pinInFolders: return .init(.dialog_filters_pinned, L.premium.limitLockedPinInFoldersInfo, \.dialog_filters_pinned_limit_default, \.dialog_filters_pinned_limit_premium)
        case .channels: return .init(.channels, L.premium.limitLockedChannelsInfo, \.channels_limit_default, \.channels_limit_premium)
        case .caption: return .init(.caption_length, L.premium.limitLockedCaptionInfo, \.caption_length_limit_default, \.caption_length_limit_premium)
        case .about: return .init(.about, L.premium.limitLockedAboutInfo, \.about_length_limit_default, \.about_length_limit_premium)
        case .accounts: return .init(.accounts, L.premium.limitLockedAccountsInfo)
        case .sharedFolders: return .init(.communities_joined, L.premium.limitLockedSharedFoldersInfo, \.communities_joined_limit_default, \.communities_joined_limit_premium)
        case .sharedInvites: return .init(.community_invites, L.premium.limitLockedSharedFoldersInvitesInfo, \.community_invites_limit_default, \.community_invites_limit_premium)
        case .uploadFile: return .init(.upload_max_fileparts, L.premium.limitLockedFileSizeInfo, \.upload_max_fileparts_default, \.upload_max_fileparts_premium)
        }
    }

    public var eventSource: PremiumLogEventsSource { .double_limits(subsource) }
    var subsource: PremiumLogEventsSource.Subsource { spec.subsource }
    fileprivate func lockedDescription(_ limits: PremiumLimitConfig) -> String { spec.locked(defaultLimit(limits)) }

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

    public func defaultLimit(_ limits: PremiumLimitConfig) -> String {
        let free = rawLimits(limits).free
        if case .uploadFile = self {
            return String.prettySized(with: free, afterDot: 0, round: true)
        }
        return String(free)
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
        "blocked": .bool(context.premiumIsBlocked), "locked": .bool(limits.premium_purchase_blocked), "kind": .string(type.subsource.rawValue),
        "freeLimit": .int(raw.free), "premiumLimit": .int(raw.premium), "suppliedCount": type.suppliedCount.map(Value.int) ?? .null,
        "group": .int(group),
    ]
}

public func showPremiumLimit(context: any AccountContextProtocol, type: PremiumLimitController.LimitType) {
    if context.isPremium {
        LoomAppUI.info(type.lockedDescription(context.premiumLimits), for: context.window)
    } else {
        LoomScreens.open("premium.limit", context: context, native: ["type": type], presentation: .modal)
    }
}
