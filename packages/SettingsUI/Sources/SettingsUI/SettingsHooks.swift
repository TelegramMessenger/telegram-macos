import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramCore

func settingsProfile(_ controller: LoomScreenHost) -> SettingsPeerInfoController? {
    let binding: AnyObject? = (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    return binding as? SettingsPeerInfoController
}

public protocol SettingsPeerInfoController: AnyObject {
    var peerId: EnginePeer.Id { get }
}

public enum SettingsHooks {
    public static func install() {
        AppActions.register(.featurePeerColors) { settingsPeerColorsLabelValue(peer: $1, context: $0) }
        AppActions.register(.featurePickAccountAvatar) { ProfileMedia.pickAccountAvatar(context: $0, call: $1.call, kind: $1.kind, videoTitle: $1.videoTitle) }
    }
}
