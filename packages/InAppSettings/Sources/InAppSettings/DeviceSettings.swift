import Foundation
import PlatformServices
@_exported import SettingsBackend

public func clearUserDefaultsObject(forKeyPrefix prefix: String) {
    let defaults = UserDefaults.settings
    #if canImport(Darwin)
    let keys = CFPreferencesCopyKeyList(kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
    #else
    let keys = defaults.dictionaryRepresentation().keys
    #endif
    for key in keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
}

public enum SendingType: String { case enter, cmdEnter }
public enum EntertainmentState: Int32 { case emoji, stickers, gifs }
public enum RecordingStateSettings: Int32 { case voice, video }
public enum ForceTouchAction: Int32 { case edit, reply, forward, previewMedia, react }

@propertyWrapper public struct DeviceFlag {
    let key: String
    let initial: Bool
    let inverted: Bool
    init(_ key: String, default initial: Bool = false, inverted: Bool = false) {
        self.key = key; self.initial = initial; self.inverted = inverted
    }
    public var wrappedValue: Bool {
        get { (DeviceSettings.store.value(key) ?? initial) != inverted }
        nonmutating set { DeviceSettings.store.set(newValue != inverted, for: key) }
    }
}

public enum DeviceSettings {
    static var store = DesktopSettingsBackend.device
    @DeviceFlag("kHashtagChannel") public static var hasHashtagChannelBadge: Bool
    @DeviceFlag("kStoryMuted") public static var storyIsMuted: Bool
    @DeviceFlag("kIsMinimisizeType") public static var isMinimisize: Bool
    @DeviceFlag("kAccessibilityTreeEnabled", default: true) public static var accessibilityTreeEnabled: Bool
    @DeviceFlag("kAccessibilityServerDisabled") public static var accessibilityServerDisabled: Bool
    @DeviceFlag("kCanViewPeerId") public static var canViewPeerId: Bool
    @DeviceFlag("kNewsSkipReadHistory") public static var newsSkipReadHistory: Bool
    @DeviceFlag("kNeedCollage", default: true) public static var isNeedCollage: Bool
    @DeviceFlag("kRTFEnable", inverted: true) public static var enableRTF: Bool
    public static var inAppSounds: Bool { !(store.value("kInAppSoundsType") ?? false) }
    public static func toggleInAppSouds(_ value: Bool) { store.set(!value, for: "kInAppSoundsType") }
    public static var isPossibleReplaceEmojies: Bool { !(store.value("kAutomaticConvertEmojiesType2") ?? false) }
    public static func toggleAutomaticReplaceEmojies(_ value: Bool) { store.set(!value, for: "kAutomaticConvertEmojiesType2") }
    public static var sidebarShown: Bool { !(store.value("kSidebarShownType2") ?? false) }
    public static func toggleSidebarShown(_ value: Bool) { store.set(!value, for: "kSidebarShownType2") }
    public static var suggestSwapEmoji: Bool { (store.value("kSuggestSwapEmoji") ?? true) }
    public static func toggleSwapEmoji(_ value: Bool) { store.set(value, for: "kSuggestSwapEmoji") }
    public static var sendLargePhotos: Bool { (store.value("kPhotoSize") ?? false) }
    public static func sendLargePhotos(_ value: Bool) { store.set(value, for: "kPhotoSize") }
    public static var emptyTips: Bool { (store.value("kShowEmptyTips") ?? true) }
    public static func updateEmptyTips(_ value: Bool) { store.set(value, for: "kShowEmptyTips") }
    public static var animateInputEmoji: Bool { store.value("kAnimateInputEmoji") ?? false }
    public static func toggleAnimateInputEmoji() { store.update("kAnimateInputEmoji") { !($0 ?? false) } }
    public static var debugWebApp: Bool { store.value("kDebugWebApp") ?? false }
    public static func toggleDebugWebApp() { store.update("kDebugWebApp") { !($0 ?? false) } }
    public static var useNativeGraphicContext: Bool { store.value("kUseNativeGraphicContext") ?? true }
    public static func toggleNativeGraphicContext() { store.update("kUseNativeGraphicContext") { !($0 ?? true) } }
    public static var keyboardShortcuts: Data? {
        get { store.value("kKeyboardShortcuts") }
        set { store.set(newValue, for: "kKeyboardShortcuts") }
    }
    public static var contactsSort: ContactsSort {
        get { store.value("kContactsSort").flatMap(ContactsSort.init(rawValue:)) ?? .lastSeen }
        set { store.set(newValue.rawValue, for: "kContactsSort") }
    }
    public static var sendingType: SendingType { store.value("kSendingType").flatMap(SendingType.init(rawValue:)) ?? .enter }
    public static func changeSendingType(_ value: SendingType) { store.set(value.rawValue, for: "kSendingType") }
    public static var entertainmentState: EntertainmentState { store.value("kEntertainmentType").flatMap(EntertainmentState.init(rawValue:)) ?? .emoji }
    public static func changeEntertainmentState(_ value: EntertainmentState) { store.set(value.rawValue, for: "kEntertainmentType") }
    public static var forceTouchAction: ForceTouchAction { store.value("kForceTouchAction").flatMap(ForceTouchAction.init(rawValue:)) ?? .react }
    public static func toggleForceTouchAction(_ value: ForceTouchAction) { store.set(value.rawValue, for: "kForceTouchAction") }

    public static var recordingState: RecordingStateSettings { store.value("kRecordingStateType").flatMap(RecordingStateSettings.init(rawValue:)) ?? .voice }
    public static func toggleRecordingState() { store.update("kRecordingStateType") { ($0 ?? 0) == 1 ? 0 : 1 } }
    public static var accessibilityTreeEffective: Bool { accessibilityTreeEnabled && !accessibilityServerDisabled }
    public static var photoDimension: CGFloat { sendLargePhotos ? 2560 : 1280 }
    public static func updateVCShareMicro(_ value: Bool) { store.set(value, for: "kSVCShareMicro") }
    public static var needShowChannelIntro: Bool { !(store.value("kNeedShowChannelIntro") ?? false) }
    public static func markChannelIntroHasSeen() { store.set(true, for: "kNeedShowChannelIntro") }

    private static func playbackRate(_ key: String) -> Double {
        guard let rate: Double = store.value(key), rate != 0 else { return 1 }
        return min(max(rate, 0.2), 2.5)
    }
    public static var playingRate: Double { playbackRate("kPlayingRate2") }
    public static func setPlayingRate(_ value: Double) { store.set(value, for: "kPlayingRate2") }
    public static var playingMusicRate: Double { playbackRate("kPlayingMusicRate") }
    public static func setPlayingMusicRate(_ value: Double) { store.set(value, for: "kPlayingMusicRate") }
    public static var playingVideoRate: Double { playbackRate("kPlayingVideoRate") }
    public static func setPlayingVideoRate(_ value: Double) { store.set(value, for: "kPlayingVideoRate") }

    private static func volume(_ key: String, fallback: Float = 0.8, allowMute: Bool = false) -> Float {
        let rate: Float = store.value(key) ?? fallback
        return rate > 0 ? min(rate, 1) : (allowMute ? 0 : fallback)
    }
    public static var volumeRate: Float { volume("kVolumeRate", allowMute: true) }
    public static var volumeStoryRate: Float { volume("kStoryVolumeRate") }
    public static var unmutedAudioVolume: Float { volume("kUnmutedAudioVolume", fallback: 1) }
    @discardableResult public static func setVolumeRate(_ rate: Float, fromAudio: Bool = false) -> Float {
        if fromAudio && rate == 0 && volumeRate > 0 { store.set(volumeRate, for: "kUnmutedAudioVolume") }
        store.set(rate, for: "kVolumeRate")
        return min(max(rate, 0), 1)
    }
    public static func setStoryVolumeRate(_ value: Float) { if value > 0 { store.set(value, for: "kStoryVolumeRate") } }
    public static var videoQualityValue: Int {
        get { store.value("kVideoQuality") ?? 0 }
        set { store.set(newValue, for: "kVideoQuality") }
    }
    public static func defaultScreenShare() -> String? { store.value("kDefaultScreenShare") }
    public static func setDefaultScreenShare(_ value: String?) { store.set(value, for: "kDefaultScreenShare") }
    public static func defaultVideoShare() -> String? { store.value("kDefaultVideoShare") }
    public static func setDefaultVideoShare(_ value: String?) { store.set(value, for: "kDefaultVideoShare") }
    public static func openInQuickLook(_ ext: String) -> Bool { !(store.value("open_in_quick_look_\(ext)") ?? false) }

    private static func increment(_ key: String) -> Int {
        store.update(key) { value in value == Int.max ? value : (value ?? 0) + 1 } ?? 0
    }
    public static func craftAboutShownCountAndIncrement() -> Int { increment("craft_about_shown_count") }
    public static func disableSharingModalShownCountAndIncrement() -> Int { increment("disable_sharing_modal_shown_count_v4") }
    private static func roundedWidth(_ value: Double) -> CGFloat? {
        let rounded = value.rounded()
        return rounded > 0 && Int(exactly: rounded) != nil ? CGFloat(rounded) : nil
    }
    public static var leftColumnWidth: CGFloat { store.value("kLeftColumnWidth").flatMap(roundedWidth) ?? 300 }
    public static func updateLeftColumnWidth(_ width: CGFloat) {
        if let rounded = roundedWidth(Double(width)) { store.set(Double(rounded), for: "kLeftColumnWidth") }
    }
    static func uuid(_ store: SettingsTable, key: String) -> UUID? {
        if let current: String = store.value(key) { return UUID(uuidString: current) }
        store.update(key) { $0 ?? UUID().uuidString }
        return store.value(key).flatMap(UUID.init(uuidString:))
    }
    public static func defaultUUID() -> UUID? { uuid(store, key: "_uuid_default") }
    public static func isDefaultAccount(_ id: Int64) -> Bool {
        if let current: Int64 = store.value("_default_account_id") { return current == id }
        return (store.update("_default_account_id") { $0 ?? id } ?? id) == id
    }
}
