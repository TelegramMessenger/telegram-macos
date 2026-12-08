enum VideoAttribute {
    case Video(Double, Int, Int, Int, Int, Int)
}

struct TelegramMediaFile {
    var attributes: [VideoAttribute]
}

struct EngineStoryItem {
    struct Media {
        let duration: Double?
        func _asMedia() -> Any? {
            duration.map { TelegramMediaFile(attributes: [.Video($0, 0, 0, 0, 0, 0)]) }
        }
    }

    struct Views {
        let seenCount: Int
    }

    let media: Media
    let views: Views?
    let timestamp = 1_735_689_540
}

func stringForFullDate(timestamp: Int) -> String { "December 31, 2024 at 23:59" }
