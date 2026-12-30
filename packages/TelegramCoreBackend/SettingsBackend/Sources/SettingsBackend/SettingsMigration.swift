import Foundation

public enum SettingsMigration {
    public static let scaleKey = "interfaceScale" + (ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "." + $0 } ?? "")
    public static let manualScaleKey = "manual." + scaleKey
    static let launchKeys: Set<String> = [scaleKey, "kRightToLeftInterface", "kSidebarShownType2", "kLeftColumnWidth", "kAccessibilityTreeEnabled", "kAccessibilityServerDisabled", "kIsMinimisizeType", "kKeyboardShortcuts"]
    private static let deviceKeys = launchKeys.union([manualScaleKey,
        "kSendingType", "kEntertainmentType", "kDebugWebApp", "kRecordingStateType", "kInAppSoundsType",
        "kAutomaticConvertEmojiesType2", "kSuggestSwapEmoji", "kForceTouchAction",
        "kNeedCollage", "kRTFEnable", "kNeedShowChannelIntro", "kPlayingRate2",
        "kPlayingMusicRate", "kPlayingVideoRate", "kSVCShareMicro", "kVolumeRate", "kStoryVolumeRate", "kUnmutedAudioVolume",
        "kShowEmptyTips", "kAnimateInputEmoji", "kUseNativeGraphicContext", "kPhotoSize", "kStoryMuted",
        "kHashtagChannel", "kContactsSort", "kCanViewPeerId",
        "kNewsSkipReadHistory", "craft_about_shown_count", "disable_sharing_modal_shown_count_v4",
        "kDefaultScreenShare", "kDefaultVideoShare", "_uuid_default", "_default_account_id", "kVideoQuality"
    ])

    static func window(_ file: URL, legacy: () -> UserDefaults) -> SettingsTable.Fields {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(SettingsTable.Fields.self, from: data) { return saved }
        let defaults = legacy()
        var values: [String: Any] = [:]
        for key in launchKeys.union(["kSidebarAlwaysEnabled1", "kSidebarType1"]) { values[key] = defaults.object(forKey: key) }
        return device(values)
    }

    private static func bytes(_ value: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject([value]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: [value])
    }

    public static func device(_ legacy: [String: Any]) -> SettingsTable.Fields {
        var fields = legacy.filter { deviceKeys.contains($0.key) || $0.key.hasPrefix("open_in_quick_look_") }.compactMapValues(bytes)
        fields["kKeyboardShortcuts"] = (legacy["kKeyboardShortcuts"] as? Data).flatMap { try? JSONEncoder().encode([$0]) }
        if legacy["kSidebarAlwaysEnabled1"] as? Bool != true && legacy["kSidebarType1"] as? Bool != true {
            fields["kSidebarShownType2"] = bytes(true)
        }
        return fields
    }

    public static func account(_ legacy: @autoclosure () -> [String: Any], record: Int64, peer: Int64, records: [Int64?]) -> SettingsTable.Fields {
        guard records.contains(record) else { return [:] }
        var fields: SettingsTable.Fields = [:]
        let source = legacy(), suffix = "_\(peer)"
        func chatKey(_ key: String) -> Bool {
            key.hasSuffix("_m_muted") || key.hasSuffix("_monoforum_state") || (key.hasPrefix("pendingRequests2_") && key.split(separator: "_").count == 2)
        }
        for (key, value) in source {
            if key.hasSuffix(suffix) {
                let name = String(key.dropLast(suffix.count))
                if chatKey(name) { fields[name] = bytes(value); continue }
            }
            let grant = (key.hasPrefix("wk2_bot_access_") && key.split(separator: "_").dropLast().last == Substring(String(peer)))
                || (key.hasPrefix("_biometric_bot_") && key.hasSuffix("_\(peer)"))
                || key.hasSuffix("_kConfirmWebApp_\(peer)")
            guard grant || (records[0] == record && chatKey(key) && source[key + suffix] == nil)
                || key == "kArchiveIsHidden" || key == "dismissedPerks" || (key.hasPrefix("promo_") && key.hasSuffix("_1"))
                || (records.count == 1 && (key == "kAgeVerification2" || (key.contains("_confirm_paid_") && key.hasSuffix("_4"))))
                || key == "IsSecretChatWebPreviewAvailable_\(record)" || key == "_uuid_\(record)" else { continue }
            guard let data = bytes(value), !grant || (try? JSONDecoder().decode([Bool].self, from: data)) != nil else { continue }
            fields[key] = data
        }
        return fields
    }
}
