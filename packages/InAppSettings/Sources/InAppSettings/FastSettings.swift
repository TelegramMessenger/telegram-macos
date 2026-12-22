import Foundation
import SwiftSignalKit
import Postbox
import Strings

public func clearUserDefaultsObject(forKeyPrefix prefix: String) {
    let defaults = UserDefaults.standard
    for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
        defaults.removeObject(forKey: key)
    }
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

public struct BotMediaCaptureType: RawRepresentable, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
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
        get { UserDefaults.standard.data(forKey: kKeyboardShortcuts) }
        set { UserDefaults.standard.set(newValue, forKey: kKeyboardShortcuts) }
    }
    
    public static var contactsSort: ContactsSort {
        get {
            if let value = UserDefaults.standard.value(forKey: kContactsSort) as? Int32 {
                return .init(rawValue: value) ?? .lastSeen
            } else {
                return .lastSeen
            }
        }
        set {
            UserDefaults.standard.setValue(newValue.rawValue, forKey: kContactsSort)
        }
    }


    public static var hasHashtagChannelBadge: Bool {
        get {
            return UserDefaults.standard.bool(forKey: kHashtagChannel)
        }
        set {
            UserDefaults.standard.setValue(newValue, forKey: kHashtagChannel)
        }
    }
    
    public static var sendingType:SendingType {
        let type = UserDefaults.standard.value(forKey: kSendingType) as? String
        if let type = type {
            return SendingType(rawValue: type) ?? .enter
        }
        return .enter
    }
    
    
    public static var entertainmentState:EntertainmentState {
        let value = UserDefaults.standard.integer(forKey: kEntertainmentType)
        return Int32(exactly: value).flatMap(EntertainmentState.init(rawValue:)) ?? .emoji
    }
    
    public static func changeEntertainmentState(_ state:EntertainmentState) {
        UserDefaults.standard.set(state.rawValue, forKey: kEntertainmentType)
        UserDefaults.standard.synchronize()
    }
    
    public static func changeSendingType(_ type:SendingType) {
        UserDefaults.standard.set(type.rawValue, forKey: kSendingType)
        UserDefaults.standard.synchronize()
    }
    
    public static func checkSendingAbility(keyCode: UInt16, modifierFlags: UInt, isKeyEvent: Bool = true) -> Bool {
        guard isKeyEvent, keyCode == 0x24 || keyCode == 0x4C else {
            return false
        }
        if sendingType == .cmdEnter {
            return (modifierFlags & 0x100000) != 0
        }
        let masked = modifierFlags & 0xFFFF0000
        return masked == 0 || masked == 65536 || masked == 2097152
    }
    
    public static func isChannelMessagesMuted(_ peerId: PeerId) -> Bool {
        return UserDefaults.standard.bool(forKey: "\(peerId)_m_muted")
    }
    
    public static func toggleChannelMessagesMuted(_ peerId: PeerId) -> Void {
        UserDefaults.standard.set(!isChannelMessagesMuted(peerId), forKey: "\(peerId)_m_muted")
    }
    
    public static func monoforumState(_ peerId: PeerId) -> MonoforumUIState {
        let int = UserDefaults.standard.integer(forKey: "\(peerId)_monoforum_state")
        return MonoforumUIState(rawValue: int) ?? .vertical
    }
    
    public static func setMonoforumState(_ peerId: PeerId, state: MonoforumUIState) -> Void {
        UserDefaults.standard.set(state.rawValue, forKey: "\(peerId)_monoforum_state")
    }

    
    public static var photoDimension: CGFloat {
        if let largePhotos = UserDefaults.standard.value(forKey: kPhotoSize) as? Bool {
            return largePhotos ? 2560 : 1280
        } else {
            return 1280
        }
    }
    
    public static var sendLargePhotos: Bool {
        return UserDefaults.standard.bool(forKey: kPhotoSize)
    }
    
    public static func sendLargePhotos(_ value: Bool) {
        UserDefaults.standard.setValue(value, forKey: kPhotoSize)
    }

    
    public static func needConfirmPaid(_ peerId: PeerId, price: Int) -> Bool {
        return UserDefaults.standard.bool(forKey: "\(peerId)_confirm_paid_\(price)_4")
    }
    
    public static func toggleCofirmPaid(_ peerId: PeerId, price: Int) -> Void {
        UserDefaults.standard.set(!needConfirmPaid(peerId, price: price), forKey: "\(peerId)_confirm_paid_\(price)_4")
    }
    
    public static func shouldConfirmWebApp(_ peerId: PeerId) -> Bool {
        let value = UserDefaults.standard.value(forKey: "\(peerId)_\(kConfirmWebApp)")
        return value as? Bool ?? true
    }
    
    public static func markWebAppAsConfirmed(_ peerId: PeerId) -> Void {
        UserDefaults.standard.set(false, forKey: "\(peerId)_\(kConfirmWebApp)")
    }
    
    public static func botAccessTo(_ type: BotMediaCaptureType, peerId: PeerId) -> Bool {
        let value = UserDefaults.standard.value(forKey: "wk2_bot_access_\(type.rawValue)_\(peerId.toInt64())") as? Bool
        
        if let value = value {
            return value
        } else {
            return false
        }
    }
    
    public static func allowBotAccessToBiometric(peerId: PeerId, accountId: PeerId) {
        FastSettings.setBotAccessToBiometricRequested(peerId: peerId, accountId: accountId)
        UserDefaults.standard.setValue(true, forKey: "_biometric_bot_\(peerId.toInt64())_\(accountId.toInt64())")
        UserDefaults.standard.synchronize()
    }
    public static func setBotAccessToBiometricRequested(peerId: PeerId, accountId: PeerId) {
        UserDefaults.standard.setValue(true, forKey: "_biometric_bot_\(peerId.toInt64())_requested_\(accountId.toInt64())")
        UserDefaults.standard.synchronize()
    }
    
    
    public static func allowBotAccessTo(_ type: BotMediaCaptureType, peerId: PeerId) {
        UserDefaults.standard.setValue(true, forKey: "wk2_bot_access_\(type.rawValue)_\(peerId.toInt64())")
        UserDefaults.standard.synchronize()
    }

    private static func playbackRate(_ key: String) -> Double {
        let rate = UserDefaults.standard.double(forKey: key)
        return rate == 0 ? 1 : min(max(rate, 0.2), 2.5)
    }

    public static let interfaceScales = [0] + Array(stride(from: 50, through: 200, by: 5))
    private static let scaleKey = "interfaceScale" + (ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "." + $0 } ?? "")
    private static let scaleChanges = ValuePromise<Int>(interfaceScale, ignoreRepeated: true)
    public static var interfaceScaleSignal: Signal<Int, NoError> { scaleChanges.get() }

    public static func steppedScale(_ selected: Int, displayed: Int, step: Int) -> Int {
        if step == 0 { return selected == 0 ? 0 : 100 }
        let current = selected == 0 ? displayed : selected
        let manual = [100, 110, 125, 150, 175, 200]
        return (step > 0 ? manual.first { $0 > current } : manual.last { $0 < current }) ?? selected
    }

    public static var interfaceScale: Int {
        get { UserDefaults.standard.object(forKey: scaleKey) as? Int ?? 100 }
        set {
            guard interfaceScales.contains(newValue), newValue != interfaceScale else { return }
            UserDefaults.standard.set(newValue, forKey: scaleKey)
            scaleChanges.set(newValue)
        }
    }

    public static var playingRate: Double { playbackRate(kPlayingRate) }
    
    public static func setPlayingRate(_ rate: Double) {
        UserDefaults.standard.set(rate, forKey: kPlayingRate)
    }
    
    public static var playingMusicRate: Double { playbackRate(kPlayingMusicRate) }
    
    public static func setPlayingMusicRate(_ rate: Double) {
        UserDefaults.standard.set(rate, forKey: kPlayingMusicRate)
    }
    
    public static var playingVideoRate: Double { playbackRate(kPlayingVideoRate) }
    
    public static func setPlayingVideoRate(_ rate: Double) {
        UserDefaults.standard.set(rate, forKey: kPlayingVideoRate)
    }
    
    private static func volume(_ key: String) -> Float {
        guard UserDefaults.standard.object(forKey: key) != nil else { return 0.8 }
        return min(max(UserDefaults.standard.float(forKey: key), 0), 1)
    }

    public static var volumeRate: Float { volume(kVolumeRate) }
    public static var volumeStoryRate: Float { volume(kStoryVolumeRate) }

    public static func setStoryVolumeRate(_ rate: Float) {
        UserDefaults.standard.set(rate, forKey: kStoryVolumeRate)
    }
    
    public static func setVolumeRate(_ rate: Float) {
        UserDefaults.standard.set(rate, forKey: kVolumeRate)
    }
    
    public static var isMinimisize: Bool {
        get {
            return UserDefaults.standard.bool(forKey: kIsMinimisizeType)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: kIsMinimisizeType)
        }
    }
    public static var accessibilityTreeEnabled: Bool {
        get {
            return UserDefaults.standard.object(forKey: "kAccessibilityTreeEnabled") as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "kAccessibilityTreeEnabled")
        }
    }

    public static var accessibilityServerDisabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "kAccessibilityServerDisabled")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "kAccessibilityServerDisabled")
        }
    }

    public static var accessibilityTreeEffective: Bool {
        return accessibilityTreeEnabled && !accessibilityServerDisabled
    }

    public static var canViewPeerId: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "kCanViewPeerId")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "kCanViewPeerId")
        }
    }

    public static var newsSkipReadHistory: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "kNewsSkipReadHistory")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "kNewsSkipReadHistory")
        }
    }
    
    
    
    private static let migrateSidebarAlwaysEnabled: Void = {
        let defaults = UserDefaults.standard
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
        return !UserDefaults.standard.bool(forKey: kSidebarShownType)
    }
    
    public static var debugWebApp: Bool {
        return UserDefaults.standard.bool(forKey: kDebugWebApp)
    }
    
    public static func toggleDebugWebApp() {
        UserDefaults.standard.set(!debugWebApp, forKey: kDebugWebApp)
        
    }
    
    public static var recordingState: RecordingStateSettings {
        let value = UserDefaults.standard.integer(forKey: kRecordingStateType)
        return Int32(exactly: value).flatMap(RecordingStateSettings.init(rawValue:)) ?? .voice
    }
    
    public static var isNeedCollage: Bool {
        get {
            if UserDefaults.standard.value(forKey: kNeedCollage) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: kNeedCollage)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: kNeedCollage)
            UserDefaults.standard.synchronize()
        }
    }
    
    public static var enableRTF: Bool {
        set {
            UserDefaults.standard.set(!newValue, forKey: kRTFEnable)
            UserDefaults.standard.synchronize()
        }
        get {
             return !UserDefaults.standard.bool(forKey: kRTFEnable)
        }
    }
    
    public static func updateVCShareMicro(_ value: Bool) {
        UserDefaults.standard.setValue(value, forKey: kSVCShareMicro)
    }
    
    public static var emptyTips: Bool {
        if let value = UserDefaults.standard.value(forKey: kShowEmptyTips) as? Bool {
            return value
        }
        return true
    }
    public static func updateEmptyTips(_ value: Bool) {
        UserDefaults.standard.setValue(value, forKey: kShowEmptyTips)
    }
    
    public static func systemUnsupported(_ _: Int32?) -> Bool {
        return false
    }
    
    public static func toggleRecordingState() {
        UserDefaults.standard.set((recordingState == .voice ? RecordingStateSettings.video : RecordingStateSettings.voice).rawValue, forKey: kRecordingStateType)
    }
    
    public static var needShowChannelIntro: Bool {
        return !UserDefaults.standard.bool(forKey: kNeedShowChannelIntro)
    }
    
    public static func markChannelIntroHasSeen() {
        UserDefaults.standard.set(true, forKey: kNeedShowChannelIntro)
    }
    
    public static var lastAgeVerification: TimeInterval? {
        get {
            return UserDefaults.standard.value(forKey: kAgeVerification) as? TimeInterval
        }
        set {
            UserDefaults.standard.set(newValue, forKey: kAgeVerification)
        }
    }
    
    public static var forceTouchAction: ForceTouchAction {
        if UserDefaults.standard.value(forKey: kForceTouchAction) != nil {
            let value = UserDefaults.standard.integer(forKey: kForceTouchAction)
            return Int32(exactly: value).flatMap(ForceTouchAction.init(rawValue:)) ?? .react
        } else {
            return .react
        }
    }
    
    public static func toggleForceTouchAction(_ action: ForceTouchAction) {
        UserDefaults.standard.set(action.rawValue, forKey: kForceTouchAction)
        UserDefaults.standard.synchronize()
    }
    
    private static func incrementShownCount(_ key: String) -> Int {
        let defaults = UserDefaults.standard
        let value = defaults.integer(forKey: key)
        if value < Int.max {
            defaults.set(value + 1, forKey: key)
        }
        return value
    }

    public static func craftAboutShownCountAndIncrement() -> Int {
        return incrementShownCount("craft_about_shown_count")
    }

    public static func disableSharingModalShownCountAndIncrement() -> Int {
        return incrementShownCount("disable_sharing_modal_shown_count_v4")
    }
    
    public static func openInQuickLook(_ ext: String) -> Bool {
        return !UserDefaults.standard.bool(forKey: "open_in_quick_look_\(ext)")
    }
    public static func toggleSidebarShown(_ enable: Bool) {
        _ = migrateSidebarAlwaysEnabled
        UserDefaults.standard.set(!enable, forKey: kSidebarShownType)
        UserDefaults.standard.synchronize()
    }
    
    public static func toggleInAppSouds(_ enable: Bool) {
        UserDefaults.standard.set(!enable, forKey: kInAppSoundsType)
        UserDefaults.standard.synchronize()
    }
    
    
    public static var inAppSounds: Bool {
        return !UserDefaults.standard.bool(forKey: kInAppSoundsType)
    }
    
    public static func toggleAutomaticReplaceEmojies(_ enable: Bool) {
        UserDefaults.standard.set(!enable, forKey: kAutomaticConvertEmojiesType)
        UserDefaults.standard.synchronize()
    }
    
    public static var suggestSwapEmoji: Bool {
        if let value = UserDefaults.standard.value(forKey: kSuggestSwapEmoji) as? Bool {
            return value
        }
        return true
    }
    public static func toggleSwapEmoji(_ value: Bool) -> Void {
        UserDefaults.standard.setValue(value, forKey: kSuggestSwapEmoji)
        UserDefaults.standard.synchronize()
    }
    
    public static var isPossibleReplaceEmojies: Bool {
        return !UserDefaults.standard.bool(forKey: kAutomaticConvertEmojiesType)
    }
    
    public static var archiveStatus: ItemHideStatus {
        get {
            let value = UserDefaults.standard.integer(forKey: kArchiveIsHidden)
            return ItemHideStatus(rawValue: value) ?? .normal
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: kArchiveIsHidden)
            UserDefaults.standard.synchronize()
        }
    }
    
    public static func removePromoTitle(for peerId: PeerId) {
        UserDefaults.standard.set(false, forKey: "promo_\(peerId)_1")
        UserDefaults.standard.synchronize()
    }
    
    public static func isSecretChatWebPreviewAvailable(for accountId: Int64) -> Bool? {
        return UserDefaults.standard.value(forKey: "IsSecretChatWebPreviewAvailable_\(accountId)") as? Bool
    }
    
    public static func setSecretChatWebPreviewAvailable(for accountId: Int64, value: Bool) -> Void {
        UserDefaults.standard.set(value, forKey: "IsSecretChatWebPreviewAvailable_\(accountId)")
        UserDefaults.standard.synchronize()
    }
    
    public static var storyIsMuted: Bool {
        get {
            return UserDefaults.standard.value(forKey: kStoryMuted) as? Bool ?? false
        }
        set {
            UserDefaults.standard.set(newValue, forKey: kStoryMuted)
        }
    }
    
    
    private static let kDefaultScreenShareKey = "kDefaultScreenShare"
    private static let kDefaultVideoShare = "kDefaultVideoShare"
    public static func defaultScreenShare() -> String? {
        return UserDefaults.standard.value(forKey: kDefaultScreenShareKey) as? String
    }
    public static func setDefaultScreenShare(_ uniqueId: String?) -> Void {
        if let uniqueId = uniqueId {
            UserDefaults.standard.set(uniqueId, forKey: kDefaultScreenShareKey)
        } else {
            UserDefaults.standard.removeObject(forKey: kDefaultScreenShareKey)
        }
        UserDefaults.standard.synchronize()
    }
    public static func defaultVideoShare() -> String? {
        return UserDefaults.standard.value(forKey: kDefaultVideoShare) as? String
    }
    public static func setDefaultVideoShare(_ uniqueId: String?) -> Void {
        if let uniqueId = uniqueId {
            UserDefaults.standard.set(uniqueId, forKey: kDefaultVideoShare)
        } else {
            UserDefaults.standard.removeObject(forKey: kDefaultVideoShare)
        }
        UserDefaults.standard.synchronize()
    }
    
    
    
    
    private static func validLeftColumnWidth(_ width: CGFloat) -> CGFloat? {
        let rounded = round(width)
        guard rounded > 0, Int(exactly: rounded) != nil else { return nil }
        return rounded
    }

    public static func updateLeftColumnWidth(_ width: CGFloat) {
        guard let rounded = validLeftColumnWidth(width) else { return }
        let defaults = UserDefaults.standard
        defaults.set(rounded, forKey: kLeftColumnWidth)
        defaults.synchronize()
    }

    public static var leftColumnWidth: CGFloat {
        guard let stored = UserDefaults.standard.object(forKey: kLeftColumnWidth) as? NSNumber else { return 300 }
        return validLeftColumnWidth(CGFloat(stored.doubleValue)) ?? 300
    }
    
    private static func dismissedRequestIds(_ defaults: UserDefaults, key: String) -> [Int64]? {
        guard let stored = defaults.array(forKey: key) else { return nil }
        var ids: [Int64] = []
        ids.reserveCapacity(stored.count)
        for item in stored {
            let id: Int64?
            if let value = item as? Int64 {
                id = value
            } else if let value = item as? Int {
                id = Int64(exactly: value)
            } else if let number = item as? NSNumber {
                id = Int64(exactly: number)
            } else {
                id = nil
            }
            guard let id else { return nil }
            ids.append(id)
        }
        return ids
    }

    public static func dismissPendingRequests(_ peerIds: [PeerId], for peerId: PeerId) {
        let defaults = UserDefaults.standard
        let key = "pendingRequests2_\(peerId)"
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

    public static func canBeShownPendingRequests(_ peerIds: [PeerId], for peerId: PeerId) -> Bool {
        guard !peerIds.isEmpty else { return false }
        let key = "pendingRequests2_\(peerId)"
        guard let stored = dismissedRequestIds(.standard, key: key), !stored.isEmpty else { return true }
        if peerIds.count <= 3 || stored.count <= 3 {
            return peerIds.contains { !stored.contains($0.toInt64()) }
        }
        let dismissed = Set(stored)
        return peerIds.contains { !dismissed.contains($0.toInt64()) }
    }

    public static var animateInputEmoji: Bool {
        return UserDefaults.standard.bool(forKey: kAnimateInputEmoji)
    }
    public static func toggleAnimateInputEmoji() {
        return UserDefaults.standard.set(!animateInputEmoji, forKey: kAnimateInputEmoji)
    }
    public static var useNativeGraphicContext: Bool {
        let value = UserDefaults.standard.value(forKey: kUseNativeGraphicContext) as? Bool
        return value ?? true
    }
    public static func toggleNativeGraphicContext() {
        return UserDefaults.standard.set(!useNativeGraphicContext, forKey: kUseNativeGraphicContext)
    }
    
    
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
        guard let stored = UserDefaults.standard.array(forKey: "dismissedPerks") else { return nil }
        for item in stored {
            let name: String?
            if let value = item as? String {
                name = value
            } else if let value = item as? NSString {
                name = value as String
            } else {
                name = nil
            }
            guard let name else { return nil }
            visit(name)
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
        UserDefaults.standard.set(unique, forKey: "dismissedPerks")
    }

    public static func getUUID(_ id: Int64) -> UUID? {
        let stored = UserDefaults.standard.string(forKey: "_uuid_\(id)")
        if let stored = stored {
            return .init(uuidString: stored)
        } else {
            let uuid: UUID = UUID()
            UserDefaults.standard.setValue(uuid.uuidString, forKey: "_uuid_\(id)")
            return uuid
        }
    }
    
    public static func defaultUUID() -> UUID? {
        let stored = UserDefaults.standard.string(forKey: "_uuid_default")
        if let stored = stored {
            return .init(uuidString: stored)
        } else {
            let uuid: UUID = UUID()
            UserDefaults.standard.setValue(uuid.uuidString, forKey: "_uuid_default")
            return uuid
        }
    }
    
    public static func isDefaultAccount(_ id: Int64) -> Bool {
        let accountId = UserDefaults.standard.value(forKey: "_default_account_id")
        
        if let accountId = accountId as? Int64 {
            return accountId == id
        } else {
            UserDefaults.standard.setValue(id, forKey: "_default_account_id")
            return true
        }

    }
    
    public static func clear_uuid(_ id: Int64) {
        if #available(macOS 14.0, *) {
            _ = FastSettings.getUUID(id)
        }
    }
}

public extension String {
    var fixedFileName: String {
        var string = self.replacingOccurrences(of: "/", with: "_")

        var range = string.nsstring.range(of: ".")
        while range.location == 0 {
            string = string.nsstring.replacingCharacters(in: range, with: "_")
            range = string.nsstring.range(of: ".")
        }
        return string
    }
}


