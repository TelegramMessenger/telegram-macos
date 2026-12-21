import Foundation

public enum AppTooltip {
    case voiceRecording
    case videoRecording
    case pauseRecording
    private var localizedString: String {
        switch self {
        case .voiceRecording:
            return L.app.tooltipVoiceRecord
        case .pauseRecording:
            return L.app.tooltipPauseRecording
        case .videoRecording:
            return L.app.tooltipVideoRecord
        }
    }

    private var key: String {
        switch self {
        case .voiceRecording: return "app_tooltip_voice_recording_1"
        case .pauseRecording: return "app_tooltip_pause_recording_1"
        case .videoRecording: return "app_tooltip_video_recording_1"
        }
    }

    fileprivate func show(limit: Int? = nil, callback: (String) -> Void) {
        let defaults = UserDefaults.standard
        let key = self.key
        let shownCount = defaults.integer(forKey: key)
        if let limit, shownCount >= limit {
            return
        }
        defaults.set(shownCount + 1, forKey: key)
        defaults.synchronize()
        callback(localizedString)
    }
}

public func getAppTooltipLimited(for value: AppTooltip, callback: (String) -> Void) {
    value.show(limit: 4, callback: callback)
}

public func getAppTooltip(for value: AppTooltip, callback: (String) -> Void) {
    value.show(callback: callback)
}
