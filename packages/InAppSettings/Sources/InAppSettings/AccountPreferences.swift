import Foundation
import PlatformServices
import SettingsBackend
import TelegramCore

public struct AccountPreferences {
    let store: SettingsTable
    let record: Int64
    public init(_ record: Int64) { self.init(record, store: DesktopSettingsBackend.account(record)) }
    init(_ record: Int64, store: SettingsTable) { self.record = record; self.store = store }

    public var lastAgeVerification: TimeInterval? {
        get { store.value("kAgeVerification2").flatMap { $0 >= 0 && $0 + 86400 < Double(Int.max) ? $0 : nil } }
        nonmutating set { store.set(newValue, for: "kAgeVerification2") }
    }
    public var archiveStatus: ItemHideStatus {
        get { store.value("kArchiveIsHidden").flatMap(ItemHideStatus.init(rawValue:)) ?? .normal }
        nonmutating set { store.set(newValue.rawValue, for: "kArchiveIsHidden") }
    }
    public var premiumPerks: [String] {
        let perks: [PremiumValue] = [.stories, .wallpapers, .peer_colors, .saved_tags, .last_seen, .message_privacy, .business, .folder_tags, .business_intro, .business_bots, .business_links]
        let dismissed = Set(store.value("dismissedPerks", as: [String].self) ?? [])
        return perks.map(\.rawValue).filter { !dismissed.contains($0) }
    }
    public func dismissPremiumPerk(_ perk: String) {
        dismiss([perk], for: "dismissedPerks")
    }

    public func isChannelMessagesMuted(_ peer: EnginePeer.Id) -> Bool { store.value("\(peer)_m_muted") ?? false }
    public func toggleChannelMessagesMuted(_ peer: EnginePeer.Id) { store.update("\(peer)_m_muted") { !($0 ?? false) } }
    public func monoforumState(_ peer: EnginePeer.Id) -> MonoforumUIState { store.value("\(peer)_monoforum_state").flatMap(MonoforumUIState.init(rawValue:)) ?? .vertical }
    public func setMonoforumState(_ peer: EnginePeer.Id, state: MonoforumUIState) { store.set(state.rawValue, for: "\(peer)_monoforum_state") }
    public func needConfirmPaid(_ peer: EnginePeer.Id, price: Int) -> Bool { store.value("\(peer)_confirm_paid_\(price)_4") ?? false }
    public func togglePaidConfirmation(_ peer: EnginePeer.Id, price: Int) { store.update("\(peer)_confirm_paid_\(price)_4") { !($0 ?? false) } }
    public func shouldConfirmWebApp(_ peer: EnginePeer.Id, accountId: EnginePeer.Id) -> Bool { store.value("\(peer)_kConfirmWebApp_\(accountId.toInt64())") ?? true }
    public func markWebAppAsConfirmed(_ peer: EnginePeer.Id, accountId: EnginePeer.Id) { store.set(false, for: "\(peer)_kConfirmWebApp_\(accountId.toInt64())") }
    public func botAccessTo(_ kind: Int, peerId: EnginePeer.Id, accountId: EnginePeer.Id) -> Bool { store.value("wk2_bot_access_\(kind)_\(accountId.toInt64())_\(peerId.toInt64())") ?? false }
    public func allowBotAccessTo(_ kind: Int, peerId: EnginePeer.Id, accountId: EnginePeer.Id) { store.set(true, for: "wk2_bot_access_\(kind)_\(accountId.toInt64())_\(peerId.toInt64())") }
    public func allowBotAccessToBiometric(peerId: EnginePeer.Id, accountId: EnginePeer.Id) {
        store.set(true, for: "_biometric_bot_\(peerId.toInt64())_requested_\(accountId.toInt64())")
        store.set(true, for: "_biometric_bot_\(peerId.toInt64())_\(accountId.toInt64())")
    }
    public func removePromoTitle(for peer: EnginePeer.Id) { store.set(false, for: "promo_\(peer)_1") }
    public var secretChatWebPreviewAvailable: Bool? {
        get { store.value("IsSecretChatWebPreviewAvailable_\(record)") }
        nonmutating set { store.set(newValue, for: "IsSecretChatWebPreviewAvailable_\(record)") }
    }

    public func dismissPendingRequests(_ peers: [EnginePeer.Id], for group: EnginePeer.Id) {
        dismiss(peers.map { $0.toInt64() }, for: "pendingRequests2_\(group)")
    }
    private func dismiss<T: Hashable & Codable>(_ values: [T], for key: String) {
        store.update(key) { stored in
            var seen = Set<T>()
            return ((stored ?? []) + values).filter { seen.insert($0).inserted }
        }
    }
    public func canBeShownPendingRequests(_ peers: [EnginePeer.Id], for group: EnginePeer.Id) -> Bool {
        guard !peers.isEmpty else { return false }
        let dismissed = Set(store.value("pendingRequests2_\(group)", as: [Int64].self) ?? [])
        return peers.contains { !dismissed.contains($0.toInt64()) }
    }

    public func webProfile() -> UUID? { DeviceSettings.uuid(store, key: "_uuid_\(record)") }
    public func clearWebProfile(lastAccount: Bool, remove: (PlatformWebStore, @escaping (Bool) -> Void) -> Void) {
        let key = "_uuid_\(record)"
        if let stored: String = store.value(key), let profile = UUID(uuidString: stored) {
            remove(.profile(profile)) { removed in
                if removed { store.update(key) { $0 == stored ? nil : $0 } }
            }
        }
        if !lastAccount {
            guard #available(macOS 14.0, *), DeviceSettings.store.value("_default_account_id") == record else { return }
        }
        remove(.shared) { _ in }
    }
}
