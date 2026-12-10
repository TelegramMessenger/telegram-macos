import Foundation

public enum AppTooltip {
    case voiceRecording
    case videoRecording
    case pauseRecording
    case mediaPreview_archive
    case mediaPreview_collage
    case mediaPreview_media
    case mediaPreview_file
    fileprivate var localizedString: String {
        switch self {
        case .voiceRecording:
            return L.app.tooltipVoiceRecord
        case .pauseRecording:
            return L.app.tooltipPauseRecording
        case .videoRecording:
            return L.app.tooltipVideoRecord
        case .mediaPreview_archive:
            return L.previewSender.archiveTooltip
        case .mediaPreview_collage:
            return L.previewSender.collageTooltip
        case .mediaPreview_media:
            return L.previewSender.mediaTooltip
        case .mediaPreview_file:
            return L.previewSender.fileTooltip
        }
    }
    
    private var version:Int {
        return 1
    }
    
    fileprivate var key: String {
        switch self {
        case .voiceRecording:
            return "app_tooltip_voice_recording_" + "\(version)"
        case .pauseRecording:
            return "app_tooltip_pause_recording_" + "\(version)"
        case .videoRecording:
            return "app_tooltip_video_recording_" + "\(version)"
        case .mediaPreview_archive:
             return "app_tooltip_mediaPreview_archive_" + "\(version)"
        case .mediaPreview_collage:
             return "app_tooltip_mediaPreview_collage_" + "\(version)"
        case .mediaPreview_media:
             return "app_tooltip_mediaPreview_media_" + "\(version)"
        case .mediaPreview_file:
             return "app_tooltip_mediaPreview_file_" + "\(version)"
        }
    }
    
    fileprivate var showCount: Int {
        return 4
    }
    
}

public func getAppTooltipLimited(for value: AppTooltip, callback: (String) -> Void) {
    guard UserDefaults.standard.integer(forKey: value.key) < value.showCount else {
        return
    }
    getAppTooltip(for: value, callback: callback)
}

public func getAppTooltip(for value: AppTooltip, callback: (String) -> Void) {
    let shownCount: Int = UserDefaults.standard.integer(forKey: value.key)
    UserDefaults.standard.set(shownCount + 1, forKey: value.key)
    UserDefaults.standard.synchronize()
    callback(value.localizedString)
}
