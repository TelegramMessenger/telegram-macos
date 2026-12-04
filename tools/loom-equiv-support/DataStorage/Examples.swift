import LoomCore
import LoomTelegram
@testable import DataStorageFixture

func datastorageExamples() -> [ScreenExample] {
    func peers(_ mask: Int, _ size: Int32?) -> AutomaticMediaDownloadCategoryPeers {
        .init(privateChats: mask & 1 != 0, groupChats: mask & 2 != 0, channels: mask & 4 != 0, fileSize: size)
    }
    let languages = [
        SpeechLanguageStatus(language: "en", modelLanguages: [], bytes: nil, selected: true, installed: false, downloading: false, updating: false),
        SpeechLanguageStatus(language: "pl", modelLanguages: [], bytes: 0, selected: true, installed: true, downloading: false, updating: false),
        SpeechLanguageStatus(language: "de", modelLanguages: [], bytes: 12_345_678, selected: false, installed: true, downloading: false, updating: true),
        SpeechLanguageStatus(language: "fr", modelLanguages: [], bytes: nil, selected: false, installed: true, downloading: true, updating: true),
    ]
    let connections: [ProxySettings.Server.Connection?] = [nil, .socks5, .mtp, .web]
    var examples = [ScreenExample(name: "loading", functions: ["dataStorage.state": ["ready": false], "dataStorage.speech": ["ready": false]])]
    for mask in 0..<8 {
        let categories = AutomaticMediaDownloadCategories(photo: peers(mask, 10_000_000), video: peers(mask, .max), files: peers(7 - mask, mask.isMultiple(of: 2) ? nil : 1_500_000))
        let auto = mask.isMultiple(of: 2)
        let settings = AutomaticMediaDownloadSettings(categories: categories, automaticDownload: auto)
        let proxy = ProxySettings(activeServer: connections[mask % 4].map { .init(connection: $0) }, enabled: mask != 1)
        let speech = SpeechSettingsSnapshot(available: mask < 4, autoDetect: auto, voiceOverride: nil, languages: languages, hasModels: true)
        examples.append(ScreenExample(name: "settings-\(mask)") { observations in
            let libraries = LoomLibraries([LoomTelegramLibraries.dataStorage])
            libraries.implementSource("dataStorage.state") { _, _, update in
                update(DataAndStorageLoomLibrary.record(storage: 1_000, network: 2_000_000, settings: settings, autoplay: .init(), proxy: proxy, content: nil))
                return {}
            }
            libraries.implementSource("dataStorage.speech") { _, _, update in
                update(SpeechSettingsLoomLibrary.record(speech, premium: auto, locale: observations.environment.loomLocale))
                return {}
            }
            return libraries
        })
    }
    return examples
}
