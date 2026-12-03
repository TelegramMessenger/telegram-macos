import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import LoomCore
import LoomTelegram

func localizationPreviewPercent(_ info: LocalizationInfo) -> Int {
    guard info.totalStringCount > 0 else {
        return 0
    }
    return Int(Float(info.translatedStringCount) / Float(info.totalStringCount) * 100.0)
}

public enum LocalizationPreviewLoomLibrary {
    public static func state(info: LocalizationInfo) -> [String: Value] {
        [
            "code": .string(info.languageCode),
            "name": .string(info.title),
            "official": .bool(info.isOfficial),
            "percent": .string("\(localizationPreviewPercent(info))"),
        ]
    }

    static func make(context: any AccountContextProtocol, info: LocalizationInfo) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("language.apply") { args, _ in
            _ = showModalProgress(signal: context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: args[0].text), for: context.window).start()
        }
        libraries.implementAction("language.openPlatform") { args, _ in
            guard args[0].text == info.languageCode else {
                return
            }
            LinkHooks.shared.openExternalLink(info.platformUrl, false)
        }
        return libraries
    }
}
