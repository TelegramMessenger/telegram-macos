import Foundation
import LoomCore
import LoomTelegram
import OnDeviceSpeech
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum SpeechSettingsLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.dataStorage])
        let account = context.account
        let models = SpeechModels.shared
        libraries.implementSource("dataStorage.speech") { _, _, update in
            let premium = account.postbox.peerView(id: account.peerId)
            |> map { view in (view.peers[view.peerId] as? TelegramUser)?.isPremium ?? false }
            |> distinctUntilChanged
            let disposable = (combineLatest(models.settings(account: account), premium) |> deliverOnMainQueue)
                .start(next: { snapshot, isPremium in
                    update(record(snapshot, premium: isPremium))
                })
            return { disposable.dispose() }
        }
        libraries.implementAction("dataStorage.refreshSpeech") { _, _ in
            models.refresh()
        }
        libraries.implementAction("dataStorage.setSpeechAutoDetect") { args, _ in
            guard case let .bool(enabled)? = args.first else { return }
            models.setAutoDetect(enabled)
        }
        libraries.implementAction("dataStorage.setSpeechVoice") { args, _ in
            guard case let .bool(enabled)? = args.first else { return }
            models.setLocalVoiceTranscription(enabled, account: account)
        }
        libraries.implementAction("dataStorage.setSpeechLanguage") { args, _ in
            guard args.count == 2, let language = args[0].asString, case let .bool(enabled) = args[1] else { return }
            models.setLanguage(language, enabled: enabled)
        }
        libraries.implementAction("dataStorage.downloadSpeechModel") { args, _ in
            guard let language = args.first?.asString else { return }
            models.download(language: language)
        }
        libraries.implementAction("dataStorage.deleteSpeechModels") { _, _ in
            models.deleteModels()
        }
        return libraries
    }

    static func record(_ snapshot: SpeechSettingsSnapshot, premium: Bool, locale: Locale = .current) -> Value {
        var rows: [Value] = []
        for status in snapshot.languages {
            let name = locale.localizedString(forLanguageCode: status.language) ?? status.language
            let indicator: String
            if status.downloading {
                indicator = L.dataAndStorage.speechStatusDownloading
            } else if status.updating {
                indicator = L.dataAndStorage.speechStatusUpdateAvailable
            } else if status.installed {
                indicator = L.dataAndStorage.speechStatusDownloaded
            } else {
                indicator = L.dataAndStorage.speechStatusAvailable
            }
            let size = status.bytes.map { String.prettySized(with: $0, round: true) }
            let description = ([indicator] + (size.map { [$0] } ?? [])).joined(separator: " · ")
            let downloadable = !status.installed && !status.downloading
            rows.append(.record([
                "id": .string("speechLanguage.\(status.language)"),
                "language": .string(status.language),
                "name": .string(name),
                "status": .string(description),
                "selected": .bool(status.selected),
                "downloadable": .bool(downloadable),
                "download": .bool(false),
            ]))
            if !snapshot.autoDetect && status.selected && downloadable {
                rows.append(.record([
                    "id": .string("speechDownload.\(status.language)"),
                    "language": .string(status.language),
                    "name": .string(name),
                    "download": .bool(true),
                ]))
            }
        }
        return .record([
            "ready": .bool(true),
            "available": .bool(snapshot.available),
            "autoDetect": .bool(snapshot.autoDetect),
            "voice": .bool(snapshot.voiceOverride ?? !premium),
            "canDeselect": .bool(snapshot.languages.filter(\.selected).count > 1),
            "hasModels": .bool(snapshot.hasModels),
            "rows": .list(rows),
        ])
    }
}
