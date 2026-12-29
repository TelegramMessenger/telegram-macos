import TelegramCore



public struct VideoMessageConfig : Equatable {
    public static var defaultValue: VideoMessageConfig {
        return VideoMessageConfig(videoBitrate: 1000, audioBitrate: 64, diameter: 384, fileSizeLimit: 12 * 1024 * 1024)
    }
    
    public let videoBitrate: Int
    public let audioBitrate: Int
    public let diameter: Int
    public let fileSizeLimit: Int
    
    public static func with(appConfiguration: AppConfiguration) -> VideoMessageConfig {
        if let data = appConfiguration.data, let video = data["round_video_encoding"] as? [String:Any] {
            let d = VideoMessageConfig.defaultValue
            func value(_ key: String, _ usual: Int) -> Int { Int(video[key] as? Double ?? Double(usual)) }
            return .init(videoBitrate: value("video_bitrate", d.videoBitrate), audioBitrate: value("audio_bitrate", d.audioBitrate),
                         diameter: value("diameter", d.diameter), fileSizeLimit: value("max_size", d.fileSizeLimit))
        } else {
            return .defaultValue
        }
    }

}
