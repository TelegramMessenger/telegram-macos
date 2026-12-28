import Foundation
import PlatformServices
import SwiftSignalKit
import Postbox
import Strings

public func clearUserDefaultsObject(forKeyPrefix prefix: String) {
    #if canImport(Darwin)
    let domain = CFPreferencesCopyMultiple(nil, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as NSDictionary
    let defaults = UserDefaults.settings
    let lowercase = UInt8(ascii: "a")...UInt8(ascii: "z")
    let literal = !prefix.isEmpty && prefix.utf8.allSatisfy { lowercase.contains($0) || $0 == UInt8(ascii: "_") }
    let keys = domain.keyEnumerator()
    while let item = keys.nextObject() {
        guard let stored = item as? NSString else { continue }
        if literal {
            guard CFStringGetLength(stored) >= prefix.utf8.count else { continue }
            let matches = prefix.utf8.enumerated().allSatisfy { index, byte in
                CFStringGetCharacterAtIndex(stored, index) == UInt16(byte)
            }
            guard matches else { continue }
        }
        let key = stored as String
        if key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }
    #else
    let defaults = UserDefaults.settings
    defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }.forEach(defaults.removeObject)
    #endif
}

public enum SendingType :String {
    case enter = "enter"
    case cmdEnter = "cmdEnter"
}

public enum EntertainmentState : Int32 {
    case emoji = 0
    case stickers = 1
    case gifs = 2
}

public enum RecordingStateSettings : Int32 {
    case voice = 0
    case video = 1
}

public enum ForceTouchAction: Int32 {
    case edit
    case reply
    case forward
    case previewMedia
    case react
}

public enum BotPemissionKey: String {
    case contact = "PermissionInlineBotContact"
}


public class FastSettings {
    private static let kSendingType = "kSendingType"
    private static let kEntertainmentType = "kEntertainmentType"
    private static let kSidebarType = "kSidebarType1"
    private static let kSidebarShownType = "kSidebarShownType2"
    private static let kSidebarAlwaysEnabled = "kSidebarAlwaysEnabled1"
    private static let kDebugWebApp = "kDebugWebApp"
    private static let kRecordingStateType = "kRecordingStateType"
    private static let kInAppSoundsType = "kInAppSoundsType"
    private static let kIsMinimisizeType = "kIsMinimisizeType"
    private static let kAutomaticConvertEmojiesType = "kAutomaticConvertEmojiesType2"
    private static let kSuggestSwapEmoji = "kSuggestSwapEmoji"
    private static let kForceTouchAction = "kForceTouchAction"
    private static let kNeedCollage = "kNeedCollage"
    private static let kArchiveIsHidden = "kArchiveIsHidden"
    private static let kRTFEnable = "kRTFEnable";
    private static let kNeedShowChannelIntro = "kNeedShowChannelIntro"
    
    private static let kPlayingRate = "kPlayingRate2"
    private static let kPlayingMusicRate = "kPlayingMusicRate"
    private static let kPlayingVideoRate = "kPlayingVideoRate"

    private static let kSVCShareMicro = "kSVCShareMicro"


    private static let kVolumeRate = "kVolumeRate"
    private static let kUnmutedAudioVolume = "kUnmutedAudioVolume"
    private static let kStoryVolumeRate = "kStoryVolumeRate"

    private static let kLeftColumnWidth = "kLeftColumnWidth"

    private static let kShowEmptyTips = "kShowEmptyTips"

    
    private static let kConfirmWebApp = "kConfirmWebApp"

    private static let kAnimateInputEmoji = "kAnimateInputEmoji"
    private static let kUseNativeGraphicContext = "kUseNativeGraphicContext"

    
    private static let kPhotoSize = "kPhotoSize"

    
    private static let kStoryMuted = "kStoryMuted"
    
    private static let kHashtagChannel = "kHashtagChannel";
    
    
    private static let kContactsSort = "kContactsSort";
    
    private static let kAgeVerification = "kAgeVerification2";

    private static let kKeyboardShortcuts = "kKeyboardShortcuts"

    public static var keyboardShortcuts: Data? {
        get { UserDefaults.settings.data(forKey: kKeyboardShortcuts) }
        set { UserDefaults.settings.set(newValue, forKey: kKeyboardShortcuts) }
    }
    
    public static var contactsSort: ContactsSort {
        get { (UserDefaults.settings.object(forKey: kContactsSort) as? NSNumber).flatMap { ContactsSort(rawValue: $0.int32Value) } ?? .lastSeen }
        set { UserDefaults.settings.set(newValue.rawValue, forKey: kContactsSort) }
    }


    public static var hasHashtagChannelBadge: Bool {
        get { UserDefaults.settings.bool(forKey: kHashtagChannel) }
        set { UserDefaults.settings.set(newValue, forKey: kHashtagChannel) }
    }
    
    public static var sendingType:SendingType {
        (UserDefaults.settings.object(forKey: kSendingType) as? String).flatMap(SendingType.init(rawValue:)) ?? .enter
    }
    
    
    public static var entertainmentState:EntertainmentState {
        let value = UserDefaults.settings.integer(forKey: kEntertainmentType)
        return Int32(exactly: value).flatMap(EntertainmentState.init(rawValue:)) ?? .emoji
    }
    
    public static func changeEntertainmentState(_ state:EntertainmentState) { save(state.rawValue, kEntertainmentType) }
    
    public static func changeSendingType(_ type:SendingType) { save(type.rawValue, kSendingType) }
    
    public static func checkSendingAbility(for event: PlatformInputEvent) -> Bool { event.isReturn(withCommand: sendingType == .cmdEnter) }
    
    /// What one account chose about a chat: two accounts can be in the same chat. A choice stored before
    /// the account was part of the key goes to the account that asks for it first, and the old key goes.
    private static func chatKey(_ name: String, account: PeerId) -> String {
        let defaults = UserDefaults.settings, key = "\(name)_\(account.toInt64())"
        if let old = defaults.object(forKey: name) {
            if defaults.object(forKey: key) == nil { defaults.set(old, forKey: key) }
            defaults.removeObject(forKey: name)
        }
        return key
    }

    public static func isChannelMessagesMuted(_ peerId: PeerId, account: PeerId) -> Bool { UserDefaults.settings.bool(forKey: chatKey("\(peerId)_m_muted", account: account)) }
    
    public static func toggleChannelMessagesMuted(_ peerId: PeerId, account: PeerId) -> Void { UserDefaults.settings.set(!isChannelMessagesMuted(peerId, account: account), forKey: chatKey("\(peerId)_m_muted", account: account)) }
    
    public static func monoforumState(_ peerId: PeerId, account: PeerId) -> MonoforumUIState {
        let int = UserDefaults.settings.integer(forKey: chatKey("\(peerId)_monoforum_state", account: account))
        return MonoforumUIState(rawValue: int) ?? .vertical
    }
    
    public static func setMonoforumState(_ peerId: PeerId, account: PeerId, state: MonoforumUIState) -> Void { UserDefaults.settings.set(state.rawValue, forKey: chatKey("\(peerId)_monoforum_state", account: account)) }

    
    public static var photoDimension: CGFloat { sendLargePhotos ? 2560 : 1280 }
    
    public static var sendLargePhotos: Bool { UserDefaults.settings.bool(forKey: kPhotoSize) }
    
    public static func sendLargePhotos(_ value: Bool) { UserDefaults.settings.set(value, forKey: kPhotoSize) }

    
    public static func needConfirmPaid(_ peerId: PeerId, price: Int) -> Bool { UserDefaults.settings.bool(forKey: "\(peerId)_confirm_paid_\(price)_4") }
    
    public static func toggleCofirmPaid(_ peerId: PeerId, price: Int) -> Void { UserDefaults.settings.set(!needConfirmPaid(peerId, price: price), forKey: "\(peerId)_confirm_paid_\(price)_4") }
    
    public static func shouldConfirmWebApp(_ peerId: PeerId, accountId: PeerId) -> Bool {
        let value = UserDefaults.settings.object(forKey: "\(peerId)_\(kConfirmWebApp)_\(accountId.toInt64())")
        return value as? Bool ?? true
    }
    
    public static func markWebAppAsConfirmed(_ peerId: PeerId, accountId: PeerId) -> Void { UserDefaults.settings.set(false, forKey: "\(peerId)_\(kConfirmWebApp)_\(accountId.toInt64())") }
    
    public static func botAccessTo(_ captureType: Int, peerId: PeerId, accountId: PeerId) -> Bool {
        return UserDefaults.settings.object(forKey: "wk2_bot_access_\(captureType)_\(accountId.toInt64())_\(peerId.toInt64())") as? Bool ?? false
    }
    
    public static func allowBotAccessToBiometric(peerId: PeerId, accountId: PeerId) {
        FastSettings.setBotAccessToBiometricRequested(peerId: peerId, accountId: accountId)
        save(true, "_biometric_bot_\(peerId.toInt64())_\(accountId.toInt64())")
    }
    public static func setBotAccessToBiometricRequested(peerId: PeerId, accountId: PeerId) { save(true, "_biometric_bot_\(peerId.toInt64())_requested_\(accountId.toInt64())") }
    
    
    public static func allowBotAccessTo(_ captureType: Int, peerId: PeerId, accountId: PeerId) { save(true, "wk2_bot_access_\(captureType)_\(accountId.toInt64())_\(peerId.toInt64())") }

    private static func save(_ value: Any?, _ key: String) {
        UserDefaults.settings.set(value, forKey: key)
        UserDefaults.settings.synchronize()
    }

    private static func playbackRate(_ key: String) -> Double {
        let rate = UserDefaults.settings.double(forKey: key)
        return rate == 0 ? 1 : min(max(rate, 0.2), 2.5)
    }

    public static let interfaceScales = [0] + Array(stride(from: 50, through: 200, by: 5))
    private static let scaleKey = "interfaceScale" + (ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "." + $0 } ?? "")
    private static let scaleChanges = ValuePromise<Int>(interfaceScale, ignoreRepeated: true)
    public static var interfaceScaleSignal: Signal<Int, NoError> { scaleChanges.get() }
    private static var chosenScale: Int? { UserDefaults.settings.object(forKey: scaleKey) as? Int }
    private static let desktopScale = Atomic(value: 100)

    /// The scale of a person who has chosen none: the desktop's "Large Text", in the steps of the app's own scale.
    public static func followDesktopTextScale(_ factor: Double) {
        let percent = factor.isFinite ? Int((min(max(factor, 0.5), 2) * 20).rounded()) * 5 : 100
        _ = desktopScale.swap(percent)
        scaleChanges.set(interfaceScale)
    }

    public static func steppedScale(_ selected: Int, displayed: Int, step: Int) -> Int {
        if step == 0 { return selected == 0 ? 0 : desktopScale.with { $0 } }
        let current = selected == 0 ? displayed : selected
        let manual = [100, 110, 125, 150, 175, 200]
        return (step > 0 ? manual.first { $0 > current } : manual.last { $0 < current }) ?? selected
    }

    public static var interfaceScale: Int {
        get { chosenScale ?? desktopScale.with { $0 } }
        set {
            guard interfaceScales.contains(newValue), newValue != chosenScale else { return }
            UserDefaults.settings.set(newValue, forKey: scaleKey)
            scaleChanges.set(newValue)
        }
    }

    public static var playingRate: Double { playbackRate(kPlayingRate) }
    
    public static func setPlayingRate(_ rate: Double) { UserDefaults.settings.set(rate, forKey: kPlayingRate) }
    
    public static var playingMusicRate: Double { playbackRate(kPlayingMusicRate) }
    
    public static func setPlayingMusicRate(_ rate: Double) { UserDefaults.settings.set(rate, forKey: kPlayingMusicRate) }
    
    public static var playingVideoRate: Double { playbackRate(kPlayingVideoRate) }
    
    public static func setPlayingVideoRate(_ rate: Double) { UserDefaults.settings.set(rate, forKey: kPlayingVideoRate) }
    
    private static func volume(_ key: String, fallback: Float = 0.8, allowMute: Bool = false) -> Float {
        let rate = (UserDefaults.settings.object(forKey: key) as? NSNumber)?.floatValue ?? fallback
        return rate > 0 ? min(rate, 1) : (allowMute ? 0 : fallback)
    }

    public static var volumeRate: Float { volume(kVolumeRate, allowMute: true) }
    public static var volumeStoryRate: Float { volume(kStoryVolumeRate) }
    public static var unmutedAudioVolume: Float { volume(kUnmutedAudioVolume, fallback: 1) }

    @discardableResult public static func setVolumeRate(_ rate: Float, fromAudio: Bool = false) -> Float {
        if fromAudio, rate == 0, volumeRate > 0 { UserDefaults.settings.set(volumeRate, forKey: kUnmutedAudioVolume) }
        UserDefaults.settings.set(rate, forKey: kVolumeRate)
        return min(max(rate, 0), 1)
    }

    public static func setStoryVolumeRate(_ rate: Float) {
        if rate > 0 { UserDefaults.settings.set(rate, forKey: kStoryVolumeRate) }
    }
    
    public static var isMinimisize: Bool {
        get { UserDefaults.settings.bool(forKey: kIsMinimisizeType) }
        set { UserDefaults.settings.set(newValue, forKey: kIsMinimisizeType) }
    }
    public static var accessibilityTreeEnabled: Bool {
        get { UserDefaults.settings.object(forKey: "kAccessibilityTreeEnabled") as? Bool ?? true }
        set { UserDefaults.settings.set(newValue, forKey: "kAccessibilityTreeEnabled") }
    }

    public static var accessibilityServerDisabled: Bool {
        get { UserDefaults.settings.bool(forKey: "kAccessibilityServerDisabled") }
        set { UserDefaults.settings.set(newValue, forKey: "kAccessibilityServerDisabled") }
    }

    public static var accessibilityTreeEffective: Bool { accessibilityTreeEnabled && !accessibilityServerDisabled }

    public static var canViewPeerId: Bool {
        get { UserDefaults.settings.bool(forKey: "kCanViewPeerId") }
        set { UserDefaults.settings.set(newValue, forKey: "kCanViewPeerId") }
    }

    public static var newsSkipReadHistory: Bool {
        get { UserDefaults.settings.bool(forKey: "kNewsSkipReadHistory") }
        set { UserDefaults.settings.set(newValue, forKey: "kNewsSkipReadHistory") }
    }
    
    
    
    private static let migrateSidebarAlwaysEnabled: Void = {
        let defaults = UserDefaults.settings
        guard !defaults.bool(forKey: kSidebarAlwaysEnabled) else {
            return
        }
        if !defaults.bool(forKey: kSidebarType) {
            defaults.set(true, forKey: kSidebarShownType)
        }
        defaults.removeObject(forKey: kSidebarType)
        defaults.set(true, forKey: kSidebarAlwaysEnabled)
    }()

    public static var sidebarShown: Bool {
        _ = migrateSidebarAlwaysEnabled
        return !UserDefaults.settings.bool(forKey: kSidebarShownType)
    }
    
    public static var debugWebApp: Bool { UserDefaults.settings.bool(forKey: kDebugWebApp) }
    
    public static func toggleDebugWebApp() { UserDefaults.settings.set(!debugWebApp, forKey: kDebugWebApp) }
    
    public static var recordingState: RecordingStateSettings {
        let value = UserDefaults.settings.integer(forKey: kRecordingStateType)
        return Int32(exactly: value).flatMap(RecordingStateSettings.init(rawValue:)) ?? .voice
    }
    
    public static var isNeedCollage: Bool {
        get { UserDefaults.settings.object(forKey: kNeedCollage) == nil || UserDefaults.settings.bool(forKey: kNeedCollage) }
        set { save(newValue, kNeedCollage) }
    }
    
    public static var enableRTF: Bool {
        get { !UserDefaults.settings.bool(forKey: kRTFEnable) }
        set { save(!newValue, kRTFEnable) }
    }
    
    public static func updateVCShareMicro(_ value: Bool) { UserDefaults.settings.set(value, forKey: kSVCShareMicro) }
    
    public static var emptyTips: Bool {
        UserDefaults.settings.object(forKey: kShowEmptyTips) as? Bool ?? true
    }
    public static func updateEmptyTips(_ value: Bool) { UserDefaults.settings.set(value, forKey: kShowEmptyTips) }
    
    public static func systemUnsupported(_ _: Int32?) -> Bool { false }
    
    public static func toggleRecordingState() { UserDefaults.settings.set((recordingState == .voice ? RecordingStateSettings.video : RecordingStateSettings.voice).rawValue, forKey: kRecordingStateType) }
    
    public static var needShowChannelIntro: Bool { !UserDefaults.settings.bool(forKey: kNeedShowChannelIntro) }
    
    public static func markChannelIntroHasSeen() { UserDefaults.settings.set(true, forKey: kNeedShowChannelIntro) }
    
    public static var lastAgeVerification: TimeInterval? {
        get { UserDefaults.settings.object(forKey: kAgeVerification) as? TimeInterval }
        set { UserDefaults.settings.set(newValue, forKey: kAgeVerification) }
    }
    
    public static var forceTouchAction: ForceTouchAction {
        guard UserDefaults.settings.object(forKey: kForceTouchAction) != nil else { return .react }
        return Int32(exactly: UserDefaults.settings.integer(forKey: kForceTouchAction)).flatMap(ForceTouchAction.init(rawValue:)) ?? .react
    }
    
    public static func toggleForceTouchAction(_ action: ForceTouchAction) { save(action.rawValue, kForceTouchAction) }
    
    private static func incrementShownCount(_ key: String) -> Int {
        let defaults = UserDefaults.settings
        let value = defaults.integer(forKey: key)
        if value < Int.max {
            defaults.set(value + 1, forKey: key)
        }
        return value
    }

    public static func craftAboutShownCountAndIncrement() -> Int { incrementShownCount("craft_about_shown_count") }

    public static func disableSharingModalShownCountAndIncrement() -> Int { incrementShownCount("disable_sharing_modal_shown_count_v4") }
    
    public static func openInQuickLook(_ ext: String) -> Bool { !UserDefaults.settings.bool(forKey: "open_in_quick_look_\(ext)") }
    public static func toggleSidebarShown(_ enable: Bool) {
        _ = migrateSidebarAlwaysEnabled
        save(!enable, kSidebarShownType)
    }
    
    public static func toggleInAppSouds(_ enable: Bool) { save(!enable, kInAppSoundsType) }
    
    
    public static var inAppSounds: Bool { !UserDefaults.settings.bool(forKey: kInAppSoundsType) }
    
    public static func toggleAutomaticReplaceEmojies(_ enable: Bool) { save(!enable, kAutomaticConvertEmojiesType) }
    
    public static var suggestSwapEmoji: Bool {
        UserDefaults.settings.object(forKey: kSuggestSwapEmoji) as? Bool ?? true
    }
    public static func toggleSwapEmoji(_ value: Bool) -> Void { save(value, kSuggestSwapEmoji) }
    
    public static var isPossibleReplaceEmojies: Bool { !UserDefaults.settings.bool(forKey: kAutomaticConvertEmojiesType) }
    
    public static var archiveStatus: ItemHideStatus {
        get { ItemHideStatus(rawValue: UserDefaults.settings.integer(forKey: kArchiveIsHidden)) ?? .normal }
        set { save(newValue.rawValue, kArchiveIsHidden) }
    }
    
    public static func removePromoTitle(for peerId: PeerId) { save(false, "promo_\(peerId)_1") }
    
    public static func isSecretChatWebPreviewAvailable(for accountId: Int64) -> Bool? {
        return UserDefaults.settings.object(forKey: "IsSecretChatWebPreviewAvailable_\(accountId)") as? Bool
    }
    
    public static func setSecretChatWebPreviewAvailable(for accountId: Int64, value: Bool) -> Void { save(value, "IsSecretChatWebPreviewAvailable_\(accountId)") }
    
    public static var storyIsMuted: Bool {
        get { UserDefaults.settings.object(forKey: kStoryMuted) as? Bool ?? false }
        set { UserDefaults.settings.set(newValue, forKey: kStoryMuted) }
    }
    
    
    private static let kDefaultScreenShareKey = "kDefaultScreenShare"
    private static let kDefaultVideoShare = "kDefaultVideoShare"
    public static func defaultScreenShare() -> String? { UserDefaults.settings.object(forKey: kDefaultScreenShareKey) as? String }
    public static func setDefaultScreenShare(_ uniqueId: String?) -> Void { save(uniqueId, kDefaultScreenShareKey) }
    public static func defaultVideoShare() -> String? { UserDefaults.settings.object(forKey: kDefaultVideoShare) as? String }
    public static func setDefaultVideoShare(_ uniqueId: String?) -> Void { save(uniqueId, kDefaultVideoShare) }
    
    
    
    
    private static func validLeftColumnWidth(_ width: CGFloat) -> CGFloat? {
        let rounded = round(width)
        guard rounded > 0, Int(exactly: rounded) != nil else { return nil }
        return rounded
    }

    public static func updateLeftColumnWidth(_ width: CGFloat) {
        guard let rounded = validLeftColumnWidth(width) else { return }
        let defaults = UserDefaults.settings
        defaults.set(Double(rounded), forKey: kLeftColumnWidth)
        defaults.synchronize()
    }

    public static var leftColumnWidth: CGFloat {
        guard let stored = UserDefaults.settings.object(forKey: kLeftColumnWidth) as? NSNumber else { return 300 }
        return validLeftColumnWidth(CGFloat(stored.doubleValue)) ?? 300
    }
    
    private static func dismissedRequestIds(_ defaults: UserDefaults, key: String) -> [Int64]? {
        guard let stored = defaults.object(forKey: key) as? NSArray else { return nil }
        var ids: [Int64] = []
        ids.reserveCapacity(stored.count)
        for index in 0..<stored.count {
            guard let number = stored.object(at: index) as? NSNumber, let id = Int64(exactly: number) else { return nil }
            ids.append(id)
        }
        return ids
    }

    public static func dismissPendingRequests(_ peerIds: [PeerId], for peerId: PeerId, account: PeerId) {
        let defaults = UserDefaults.settings
        let key = chatKey("pendingRequests2_\(peerId)", account: account)
        let stored = dismissedRequestIds(defaults, key: key)
        var seen = Set<Int64>(minimumCapacity: (stored?.count ?? 0) + peerIds.count)
        var peers = stored?.filter { seen.insert($0).inserted } ?? []
        for peer in peerIds {
            let id = peer.toInt64()
            if seen.insert(id).inserted {
                peers.append(id)
            }
        }
        guard peers != stored else { return }
        defaults.set(peers, forKey: key)
        defaults.synchronize()
    }

    public static func canBeShownPendingRequests(_ peerIds: [PeerId], for peerId: PeerId, account: PeerId) -> Bool {
        guard !peerIds.isEmpty else { return false }
        let key = chatKey("pendingRequests2_\(peerId)", account: account)
        guard let stored = dismissedRequestIds(.standard, key: key), !stored.isEmpty else { return true }
        if peerIds.count <= 3 || stored.count <= 3 {
            return peerIds.contains { !stored.contains($0.toInt64()) }
        }
        let dismissed = Set(stored)
        return peerIds.contains { !dismissed.contains($0.toInt64()) }
    }

    public static var animateInputEmoji: Bool { UserDefaults.settings.bool(forKey: kAnimateInputEmoji) }
    public static func toggleAnimateInputEmoji() { UserDefaults.settings.set(!animateInputEmoji, forKey: kAnimateInputEmoji) }
    public static var useNativeGraphicContext: Bool {
        let value = UserDefaults.settings.object(forKey: kUseNativeGraphicContext) as? Bool
        return value ?? true
    }
    public static func toggleNativeGraphicContext() { UserDefaults.settings.set(!useNativeGraphicContext, forKey: kUseNativeGraphicContext) }
    
    
    public static var premiumPerks: [String] {
        let perks = [PremiumValue.stories.rawValue,
                     PremiumValue.wallpapers.rawValue,
                     PremiumValue.peer_colors.rawValue,
                     PremiumValue.saved_tags.rawValue,
                     PremiumValue.last_seen.rawValue,
                     PremiumValue.message_privacy.rawValue,
                     PremiumValue.business.rawValue,
                     PremiumValue.folder_tags.rawValue,
                     PremiumValue.business_intro.rawValue,
                     PremiumValue.business_bots.rawValue,
                     PremiumValue.business_links.rawValue]
        var remaining = perks
        let count = visitDismissedPerks { name in
            if let position = remaining.firstIndex(of: name) {
                remaining.remove(at: position)
            }
        }
        return count == nil ? perks : remaining
    }

    private static func visitDismissedPerks(_ visit: (String) -> Void) -> Int? {
        guard let stored = UserDefaults.settings.object(forKey: "dismissedPerks") as? NSArray else { return nil }
        for index in 0..<stored.count {
            guard let name = stored.object(at: index) as? NSString else { return nil }
            visit(name as String)
        }
        return stored.count
    }

    public static func dismissPremiumPerk(_ string: String) {
        var unique: [String] = []
        let count = visitDismissedPerks { name in
            if !unique.contains(name) {
                unique.append(name)
            }
        }
        if count == nil {
            unique = [string]
        } else if !unique.contains(string) {
            unique.append(string)
        } else if unique.count == count {
            return
        }
        UserDefaults.settings.set(unique, forKey: "dismissedPerks")
    }

    private static func uuid(for key: String) -> UUID? {
        let defaults = UserDefaults.settings
        if let stored = defaults.string(forKey: key) { return UUID(uuidString: stored) }
        let uuid = UUID()
        defaults.set(uuid.uuidString, forKey: key)
        return uuid
    }

    public static func getUUID(_ id: Int64) -> UUID? { uuid(for: "_uuid_\(id)") }
    public static func defaultUUID() -> UUID? { uuid(for: "_uuid_default") }

    public static func isDefaultAccount(_ id: Int64) -> Bool {
        let defaults = UserDefaults.settings
        if let current = defaults.object(forKey: "_default_account_id") as? NSNumber { return current.int64Value == id }
        defaults.set(id, forKey: "_default_account_id")
        return true
    }

    public static func clear_uuid(_ id: Int64, lastAccount: Bool, remove: (PlatformWebStore, @escaping (Bool) -> Void) -> Void) {
        let defaults = UserDefaults.settings, key = "_uuid_\(id)"
        if let stored = defaults.string(forKey: key), let profile = UUID(uuidString: stored) {
            remove(.profile(profile)) { removed in
                if removed, defaults.string(forKey: key) == stored { defaults.removeObject(forKey: key) }
            }
        }
        if !lastAccount {
            guard #available(macOS 14.0, *), (defaults.object(forKey: "_default_account_id") as? NSNumber)?.int64Value == id else { return }
        }
        remove(.shared) { _ in }
    }
}
