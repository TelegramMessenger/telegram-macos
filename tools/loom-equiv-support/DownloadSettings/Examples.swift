import LoomCore
import LoomTelegram
@testable import DownloadSettingsFixture

func downloadSettingsExamples() -> [ScreenExample] {
    let limits: [(String, Int32?, Bool)] = [
        ("photo-without-limit", nil, false),
        ("video-without-limit", nil, true),
        ("zero-limit", 0, true),
        ("negative-limit", -1_048_577, true),
        ("just-below-preload", 5_242_879, true),
        ("fractional-limit", 5_767_168, true),
        ("sub-megabyte-limit", 1_075, true),
        ("maximum-limit", Int32.max, true),
        ("file-with-limit", 314_572_800, false),
    ] + [1, 5, 10, 50, 100, 300, 500, 2000].map { ("video-step-\($0)", Int32($0 * 1_048_576), true) }
    let loading = ScreenExample(name: "loading", makeLibrary: { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.autoDownload])
        libraries.implementSource("autoDownload.state") { _, _, _ in {} }
        return libraries
    })
    return [loading] + limits.enumerated().map { index, fixture in
        let (name, limit, isVideo) = fixture
        let category = AutomaticMediaDownloadCategoryPeers(privateChats: index % 2 == 0, groupChats: index % 3 == 0,
                                                           channels: index % 3 != 0, fileSize: limit)
        let events: [String: [Value]] = limit == nil ? [:] : ["select": [.string("size"), .int(index % 8)]]
        return ScreenExample(name: name, events: events, makeLibrary: { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.autoDownload])
            libraries.implementSource("autoDownload.state") { _, _, update in
                update(DownloadSettingsLoomLibrary.record(category, isVideo: isVideo, preload: index % 2 != 0))
                return {}
            }
            return libraries
        })
    }
}
