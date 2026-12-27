import Postbox
import SwiftSignalKit
import TelegramCore
import Strings

public struct PushToTalkValue : Equatable, Codable {
    public struct ModifierFlag : Equatable, Codable {
        public let keyCode: UInt16
        public let flag: UInt
        public init(keyCode: UInt16, flag: UInt) {
            self.keyCode = keyCode
            self.flag = flag
        }
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)
            try container.encode(Int32(self.keyCode), forKey: "kc")
            try container.encode(Int64(bitPattern: UInt64(flag)), forKey: "f")
        }
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)
            self.keyCode = UInt16(try container.decode(Int32.self, forKey: "kc"))
            self.flag = UInt(bitPattern: Int(try container.decode(Int64.self, forKey: "f")))
        }
    }
    
    public var keyCodes: [UInt16]
    public var modifierFlags: [ModifierFlag]
    public var string: String
    public var otherMouse: [Int]
    public init(keyCodes: [UInt16], otherMouse: [Int], modifierFlags: [ModifierFlag], string: String) {
        self.keyCodes = keyCodes
        self.modifierFlags = modifierFlags
        self.string = string
        self.otherMouse = otherMouse
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.modifierFlags, forKey: "mf")
        try container.encode(self.keyCodes.map { Int32($0) }, forKey: "kc")
        try container.encode(string, forKey: "s")
        try container.encode(self.otherMouse.map { Int64($0) }, forKey: "om")
    }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.keyCodes = try container.decode([Int32].self, forKey: "kc").map { UInt16($0) }
        self.modifierFlags = try container.decode([ModifierFlag].self, forKey: "mf")
        self.string = try container.decode(String.self, forKey: "s")
        self.otherMouse = try container.decode([Int64].self, forKey: "om").map { Int($0) }
    }
}

public enum VoiceChatInputMode : Int32 {
    case none = 0
    case always = 1
    case pushToTalk = 2
}

public struct VoiceCallSettings: Codable, SettingsRecord, Equatable {
    public enum Tooltip : Int32 { case camera = 0 }
    
    public var audioInputDeviceId: String?
    public var cameraInputDeviceId: String?
    public var audioOutputDeviceId: String?
    public var mode = VoiceChatInputMode.none
    public var pushToTalk: PushToTalkValue?
    public var pushToTalkSoundEffects = false
    public var noiseSuppression = true
    public var tooltips = [Tooltip.camera]
    public static let defaultSettings = VoiceCallSettings()
}

extension VoiceCallSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.audioInputDeviceId = try container.decodeIfPresent(String.self, forKey: "ai")
        self.cameraInputDeviceId = try container.decodeIfPresent(String.self, forKey: "ci")
        self.audioOutputDeviceId = try container.decodeIfPresent(String.self, forKey: "ao")
        self.pushToTalk = try container.decodeIfPresent(PushToTalkValue.self, forKey: "ptt4")
        self.mode = VoiceChatInputMode(rawValue: try container.decodeIfPresent(Int32.self, forKey: "m2") ?? 0) ?? .none
        self.pushToTalkSoundEffects = try container.decodeIfPresent(Bool.self, forKey: "se") ?? false
        self.noiseSuppression = try container.decodeIfPresent(Bool.self, forKey: "ns") ?? false
        self.tooltips = try container.decode([Int32].self, forKey: "tt").compactMap { Tooltip(rawValue: $0) }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        for (value, key) in [(audioInputDeviceId, "ai"), (cameraInputDeviceId, "ci"), (audioOutputDeviceId, "ao")] as [(String?, StringCodingKey)] {
            if let value { try container.encode(value, forKey: key) } else { try container.encodeNil(forKey: key) }
        }
        if let pushToTalk { try container.encode(pushToTalk, forKey: "ptt4") } else { try container.encodeNil(forKey: "ptt4") }
        try container.encode(self.mode.rawValue, forKey: "m2")
        try container.encode(pushToTalkSoundEffects, forKey: "se")
        try container.encode(noiseSuppression, forKey: "ns")
        try container.encode(self.tooltips.map { $0.rawValue }, forKey: "tt")
    }
}

public func updateVoiceCallSettingsSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (VoiceCallSettings) -> VoiceCallSettings) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.voiceCallSettings, default: .defaultSettings, f)
}

public func voiceCallSettings(_ accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<VoiceCallSettings, NoError>  {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.voiceCallSettings, default: VoiceCallSettings.defaultSettings)
}
