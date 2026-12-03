import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore

public enum SelectivePrivacySettingsKind {
    case presence
    case groupInvitations
    case voiceCalls
    case profilePhoto
    case forwards
    case phoneNumber
    case voiceMessages
    case bio
    case birthday
    case gifts
    case savedMusic
}

public func selectivePrivacySettingsController(_ context: any AccountContextProtocol, kind: SelectivePrivacySettingsKind, current: SelectivePrivacySettings, callSettings: SelectivePrivacySettings? = nil, phoneDiscoveryEnabled: Bool?, globalSettings: GlobalPrivacySettings? = nil, updated: @escaping (SelectivePrivacySettings, SelectivePrivacySettings?, Bool?, GlobalPrivacySettings?) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (libraries, images) = SelectivePrivacyLoomLibrary.make(context: context, kind: kind, current: current, callSettings: callSettings, phoneDiscoveryEnabled: phoneDiscoveryEnabled, globalSettings: globalSettings, updated: updated)
    return LoomScreens.make(settingsLoomScreen("settings.privacy.selective"), environment: environment, account: context, title: SelectivePrivacyLoomLibrary.title(kind), libraries: libraries, images: images, aboveNativesInScrolls: true, meta: ["analytics": .string(SelectivePrivacyLoomLibrary.analyticsScreen(kind).rawValue)])
}
