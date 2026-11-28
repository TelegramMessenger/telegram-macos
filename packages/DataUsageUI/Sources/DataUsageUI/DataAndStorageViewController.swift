import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import InAppSettings
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AlertsUI
import LocalAnimations
import AvatarUI
import FoundationUtils
import TelegramIconsTheme
import ProxyUtils
import FilePanels
import GraphCore
import AppAnalytics
import OnDeviceSpeech


public enum DataAndStorageEntryTag : ItemListItemTag {
    case automaticDownloadReset
    case autoplayGifs
    case autoplayVideos
    
    public func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? DataAndStorageEntryTag, self == other {
            return true
        } else {
            return false
        }
    }
    public var stableId: Int32 {
        switch self {
        case .automaticDownloadReset:
            return 10
        case .autoplayGifs:
            return 13
        case .autoplayVideos:
            return 14
        }
    }
}


public func autodownloadDataSizeString(_ size: Int64) -> String {
    if size >= 1024 * 1024 * 1024 {
        let remainder = (size % (1024 * 1024 * 1024)) / (1024 * 1024 * 102)
        if remainder != 0 {
            return "\(size / (1024 * 1024 * 1024)),\(remainder) GB"
        } else {
            return "\(size / (1024 * 1024 * 1024)) GB"
        }
    } else if size >= 1024 * 1024 {
        let remainder = (size % (1024 * 1024)) / (1024 * 102)
        if size < 10 * 1024 * 1024 {
            return "\(size / (1024 * 1024)),\(remainder) MB"
        } else {
            return "\(size / (1024 * 1024)) MB"
        }
    } else if size >= 1024 {
        return "\(size / 1024) KB"
    } else {
        return "\(size) B"
    }
}


private struct AutomaticDownloadPeers {
    public let privateChats: Bool
    public let groups: Bool
    public let channels: Bool
    public let size: Int32?
    
    public init(category: AutomaticMediaDownloadCategoryPeers) {
        self.privateChats = category.privateChats
        self.groups = category.groupChats
        self.channels = category.channels
        self.size = category.fileSize
    }
}


private func stringForAutomaticDownloadPeers(peers: AutomaticDownloadPeers, category: AutomaticDownloadCategory) -> String {
    var size: String?
    if var peersSize = peers.size, category == .video || category == .file {
        if peersSize == Int32.max {
            peersSize = 1536 * 1024 * 1024
        }
        size = autodownloadDataSizeString(Int64(peersSize))
    }
    
    if peers.privateChats && peers.groups && peers.channels {
        if let size = size {
            return strings().autoDownloadSettingsUpToForAll(size)
        } else {
            return strings().autoDownloadSettingsOnForAll
        }
    } else {
        var types: [String] = []
        if peers.privateChats {
            types.append(strings().autoDownloadSettingsTypePrivateChats)
        }
        if peers.groups {
            types.append(strings().autoDownloadSettingsTypeGroupChats)
        }
        if peers.channels {
            types.append(strings().autoDownloadSettingsTypeChannels)
        }
        
        if types.isEmpty {
            return strings().autoDownloadSettingsOffForAll
        }
        
        var string: String = ""
        for i in 0 ..< types.count {
            if !string.isEmpty {
                if i == types.count - 1 {
                    string.append(strings().autoDownloadSettingsLastDelimeter)
                } else {
                    string.append(strings().autoDownloadSettingsDelimeter)
                }
            }
            string.append(types[i])
        }
        
        if let size = size {
            return strings().autoDownloadSettingsUpToFor(size, string)
        } else {
            return strings().autoDownloadSettingsOnFor(string)
        }
    }
}


public enum AutomaticDownloadCategory {
    case photo
    case video
    case file
}

private final class DataAndStorageControllerArguments {
    public let openStorageUsage: () -> Void
    public let openNetworkUsage: () -> Void
    public let openCategorySettings: (AutomaticMediaDownloadCategoryPeers, String) -> Void
    public let toggleAutomaticDownload:(Bool) -> Void
    public let resetDownloadSettings:()->Void
    public let selectDownloadFolder: ()->Void
    public let toggleAutoplayGifs:(Bool) -> Void
    public let toggleAutoplayVideos:(Bool) -> Void
    public let toggleAutoplaySoundOnHover:(Bool) -> Void
    public let openProxySettings:()->Void
    public let toggleSensitiveContent:(Bool)->Void
    public let openExportTelegramData:()->Void
    public let speech: SpeechSettingsActions
    public init(openStorageUsage: @escaping () -> Void, openNetworkUsage: @escaping () -> Void, openCategorySettings: @escaping(AutomaticMediaDownloadCategoryPeers, String) -> Void, toggleAutomaticDownload:@escaping(Bool) -> Void, resetDownloadSettings:@escaping()->Void, selectDownloadFolder: @escaping() -> Void, toggleAutoplayGifs: @escaping(Bool) -> Void, toggleAutoplayVideos:@escaping(Bool) -> Void, toggleAutoplaySoundOnHover:@escaping(Bool) -> Void, openProxySettings: @escaping()->Void, toggleSensitiveContent:@escaping(Bool)->Void, openExportTelegramData:@escaping()->Void, speech: SpeechSettingsActions) {
        self.openStorageUsage = openStorageUsage
        self.openNetworkUsage = openNetworkUsage
        self.openCategorySettings = openCategorySettings
        self.toggleAutomaticDownload = toggleAutomaticDownload
        self.resetDownloadSettings = resetDownloadSettings
        self.selectDownloadFolder = selectDownloadFolder
        self.toggleAutoplayGifs = toggleAutoplayGifs
        self.toggleAutoplayVideos = toggleAutoplayVideos
        self.toggleAutoplaySoundOnHover = toggleAutoplaySoundOnHover
        self.openProxySettings = openProxySettings
        self.toggleSensitiveContent = toggleSensitiveContent
        self.openExportTelegramData = openExportTelegramData
        self.speech = speech
    }
}

private struct SpeechSettingsActions {
    let setVoice: (Bool) -> Void
    let delete: () -> Void
}

private enum SpeechSettingsRow: Equatable {
    case header
    case autoDetect(Bool)
    case voice(Bool)
    case language(SpeechLanguageStatus, autoDetect: Bool, canDeselect: Bool)
    case download(SpeechLanguageStatus)
    case sharedModelInfo
    case delete

    var stableId: Int32 {
        switch self {
        case .header: return 30
        case .autoDetect: return 31
        case .voice: return 32
        case let .language(status, _, _): return 80_000 + Self.languageID(status.language) * 2
        case let .download(status): return 80_001 + Self.languageID(status.language) * 2
        case .sharedModelInfo: return 33
        case .delete: return 34
        }
    }

    private static func languageID(_ language: String) -> Int32 {
        return language.utf8.reduce(Int32.zero) { $0 * 27 + Int32($1) - 96 }
    }

    func item(_ size: NSSize, _ viewType: GeneralViewType, actions: SpeechSettingsActions) -> TableRowItem {
        let models = SpeechModels.shared
        switch self {
        case .header:
            let title = "On-Device Speech" //TODOLANG
            return GeneralTextRowItem(size, stableId: stableId, text: title, viewType: viewType)
        case let .autoDetect(value):
            let title = "Detect Language Automatically" //TODOLANG
            return GeneralInteractedRowItem(size, stableId: stableId, name: title, type: .switchable(value), viewType: viewType, action: {
                models.setAutoDetect(!value)
            })
        case let .voice(value):
            let title = "Transcribe Voice Messages Locally" //TODOLANG
            return GeneralInteractedRowItem(size, stableId: stableId, name: title, type: .switchable(value), viewType: viewType, action: {
                actions.setVoice(!value)
            })
        case let .language(status, autoDetect, canDeselect):
            let name = Locale.current.localizedString(forLanguageCode: status.language) ?? status.language
            let sizeText = status.bytes.map { String.prettySized(with: $0, round: true) }
            let indicator: String
            if status.downloading {
                indicator = "Downloading…" //TODOLANG
            } else if status.updating {
                indicator = "Update available" //TODOLANG
            } else if status.installed {
                indicator = "Downloaded" //TODOLANG
            } else {
                indicator = "Available to download" //TODOLANG
            }
            let context = ([indicator] + (sizeText.map { [$0] } ?? [])).joined(separator: " · ")
            if autoDetect {
                return GeneralInteractedRowItem(size, stableId: stableId, name: name, type: .context(context), viewType: viewType, action: {
                    if !status.installed && !status.downloading { models.download(language: status.language) }
                })
            }
            let selected = GeneralInteractedRowItem(size, stableId: stableId, name: name + " · " + context,
                                                    type: .switchable(status.selected), viewType: viewType, action: {
                if !status.selected || canDeselect {
                    models.setLanguage(status.language, enabled: !status.selected)
                }
            })
            return selected
        case let .download(status):
            let title = "Download" //TODOLANG
            let name = Locale.current.localizedString(forLanguageCode: status.language) ?? status.language
            return GeneralInteractedRowItem(size, stableId: stableId, name: title + " " + name, type: .none, viewType: viewType, action: {
                models.download(language: status.language)
            })
        case .sharedModelInfo:
            let text = "One model can cover several languages." //TODOLANG
            return GeneralTextRowItem(size, stableId: stableId, text: text, viewType: viewType)
        case .delete:
            let title = "Delete All Speech Models" //TODOLANG
            return GeneralInteractedRowItem(size, stableId: stableId, name: title, nameStyle: ControlStyle(font: .normal(.text), foregroundColor: theme.colors.redUI), type: .none, viewType: viewType, action: actions.delete)
        }
    }
}

private enum DataAndStorageEntry: TableItemListNodeEntry {

    case storageUsage(Int32, String, Int64?, viewType: GeneralViewType)
    case networkUsage(Int32, String, Int64?, viewType: GeneralViewType)
    case automaticMediaDownloadHeader(Int32, String, viewType: GeneralViewType)
    case automaticDownloadMedia(Int32, Bool, viewType: GeneralViewType)
    case photos(Int32, AutomaticMediaDownloadCategoryPeers, Bool, viewType: GeneralViewType)
    case videos(Int32, AutomaticMediaDownloadCategoryPeers, Bool, Int32?, viewType: GeneralViewType)
    case files(Int32, AutomaticMediaDownloadCategoryPeers, Bool, Int32?, viewType: GeneralViewType)
    case voice(Int32, AutomaticMediaDownloadCategoryPeers, Bool, viewType: GeneralViewType)
    case instantVideo(Int32, AutomaticMediaDownloadCategoryPeers, Bool, viewType: GeneralViewType)
    case gifs(Int32, AutomaticMediaDownloadCategoryPeers, Bool, viewType: GeneralViewType)
    
    case autoplayHeader(Int32, viewType: GeneralViewType)
    case autoplayGifs(Int32, Bool, viewType: GeneralViewType)
    case autoplayVideos(Int32, Bool, viewType: GeneralViewType)
    case soundOnHover(Int32, Bool, viewType: GeneralViewType)
    case soundOnHoverDesc(Int32, viewType: GeneralViewType)
    case resetDownloadSettings(Int32, Bool, viewType: GeneralViewType)
    case downloadFolder(Int32, String, viewType: GeneralViewType)
    case sensitiveContent(Int32, Bool, viewType: GeneralViewType)
    case sensitiveContentInfo(Int32, viewType: GeneralViewType)
    case proxyHeader(Int32)
    case proxySettings(Int32, String, viewType: GeneralViewType)
    case exportData(Int32, viewType: GeneralViewType)
    case exportDataInfo(Int32, viewType: GeneralViewType)
    case speech(Int32, Int32, SpeechSettingsRow, viewType: GeneralViewType)
    case sectionId(Int32)
    
    public var stableId: Int32 {
        switch self {
        case .storageUsage:
            return 0
        case .networkUsage:
            return 1
        case .automaticMediaDownloadHeader:
            return 2
        case .automaticDownloadMedia:
            return 3
        case .photos:
            return 4
        case .videos:
            return 5
        case .files:
            return 6
        case .voice:
            return 7
        case .instantVideo:
            return 8
        case .gifs:
            return 9
        case .resetDownloadSettings:
            return 10
        case .downloadFolder:
            return 11
        case .autoplayHeader:
            return 12
        case .autoplayGifs:
            return 13
        case .autoplayVideos:
            return 14
        case .soundOnHover:
            return 15
        case .soundOnHoverDesc:
            return 16
        case .sensitiveContent:
            return 17
        case .sensitiveContentInfo:
            return 18
        case .proxyHeader:
            return 19
        case .proxySettings:
            return 20
        case .exportData:
            return 21
        case .exportDataInfo:
            return 22
        case let .speech(_, _, row, _):
            return row.stableId
        case let .sectionId(sectionId):
            return (sectionId + 1) * 1000 - sectionId
        }
    }

    public var index:Int32 {
        switch self {
        case .storageUsage(let sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case .networkUsage(let sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case .automaticMediaDownloadHeader(let sectionId, _, _):
            return (sectionId * 1000) + stableId
        case .automaticDownloadMedia(let sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .photos(sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case let .videos(sectionId, _, _, _, _):
            return (sectionId * 1000) + stableId
        case let .files(sectionId, _, _, _, _):
            return (sectionId * 1000) + stableId
        case let .voice(sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case let .instantVideo(sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case let .gifs(sectionId, _, _, _):
            return (sectionId * 1000) + stableId
        case let .resetDownloadSettings(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .autoplayHeader(sectionId, _):
            return (sectionId * 1000) + stableId
        case let .autoplayGifs(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .autoplayVideos(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .soundOnHover(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .soundOnHoverDesc(sectionId, _):
            return (sectionId * 1000) + stableId
        case let .downloadFolder(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .sensitiveContent(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .sensitiveContentInfo(sectionId, _):
            return (sectionId * 1000) + stableId
        case let .proxyHeader(sectionId):
            return (sectionId * 1000) + stableId
        case let .proxySettings(sectionId, _, _):
            return (sectionId * 1000) + stableId
        case let .exportData(sectionId, _):
            return (sectionId * 1000) + stableId
        case let .exportDataInfo(sectionId, _):
            return (sectionId * 1000) + stableId
        case let .speech(sectionId, index, _, _):
            return (sectionId * 1000) + index
        case let .sectionId(sectionId):
            return (sectionId + 1) * 1000 - sectionId
        }
    }

    public static func <(lhs: DataAndStorageEntry, rhs: DataAndStorageEntry) -> Bool {
        return lhs.index < rhs.index
    }
    
    public func item(_ arguments: DataAndStorageControllerArguments, initialSize: NSSize) -> TableRowItem {
        switch self {
        case let .storageUsage(_, text, totalCount, viewType):
            let next: GeneralInteractedType
            if let totalCount = totalCount, totalCount > 1 * 1024 * 1024 {
                next = .nextContext(String.prettySized(with: totalCount, round: true))
            } else {
                next = .next
            }
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: text, icon: TelegramThemeHooks.shared.image(.iconStorageUsage).precomposed(flipVertical: true), type: next, viewType: viewType, action: {
                arguments.openStorageUsage()
            })
        case let .networkUsage(_, text, totalCount, viewType):
            let next: GeneralInteractedType
            if let totalCount = totalCount, totalCount > 1 * 1024 * 1024 {
                next = .nextContext(String.prettySized(with: totalCount, round: true))
            } else {
                next = .next
            }
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: text, icon: TelegramThemeHooks.shared.image(.iconNetworkUsage).precomposed(flipVertical: true), type: next, viewType: viewType, action: {
                arguments.openNetworkUsage()
            })
        case let .automaticMediaDownloadHeader(_, text, viewType):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: text, viewType: viewType)
        case let .automaticDownloadMedia(_ , value, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownload, type: .switchable(value), viewType: viewType, action: {
                arguments.toggleAutomaticDownload(!value)
            })
        case let .photos(_, category, enabled, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadPhoto, description: stringForAutomaticDownloadPeers(peers: AutomaticDownloadPeers(category: category), category: .photo), type: .next, viewType: viewType, action: {
               arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadPhoto)
            }, enabled: enabled)
        case let .videos(_, category, enabled, _, viewType):
            
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadVideo, description: stringForAutomaticDownloadPeers(peers: AutomaticDownloadPeers(category: category), category: .video), type: .next, viewType: viewType, action: {
                arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadVideo)
            }, enabled: enabled)
        case let .files(_, category, enabled, _, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadFiles, description: stringForAutomaticDownloadPeers(peers: AutomaticDownloadPeers(category: category), category: .file), type: .next, viewType: viewType, action: {
                arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadFiles)
            }, enabled: enabled)
        case let .voice(_, category, enabled, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadVoice, type: .next, viewType: viewType, action: {
                arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadVoice)
            }, enabled: enabled)
        case let .instantVideo(_, category, enabled, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadInstantVideo, type: .next, viewType: viewType, action: {
                arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadInstantVideo)
            }, enabled: enabled)
        case let .gifs(_, category, enabled, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadGIFs, type: .next, viewType: viewType, action: {
                arguments.openCategorySettings(category, strings().dataAndStorageAutomaticDownloadGIFs)
            }, enabled: enabled)
        case let .resetDownloadSettings(_, enabled, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutomaticDownloadReset, nameStyle: ControlStyle(font: .normal(.title), foregroundColor: theme.colors.accent), type: .none, viewType: viewType, action: {
                arguments.resetDownloadSettings()
            }, enabled: enabled)
        case let .downloadFolder(_, path, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageDownloadFolder, type: .nextContext(path), viewType: viewType, action: {
                arguments.selectDownloadFolder()
            })
        case let .autoplayHeader(_, viewType):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: strings().dataAndStorageAutoplayHeader, viewType: viewType)
        case let .autoplayGifs(_, value, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutoplayGIFs, type: .switchable(value), viewType: viewType, action: {
                arguments.toggleAutoplayGifs(!value)
            })
        case let .autoplayVideos(_, value, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutoplayVideos, type: .switchable(value), viewType: viewType, action: {
                arguments.toggleAutoplayVideos(!value)
            })
        case let .soundOnHover(_, value, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageAutoplaySoundOnHover, type: .switchable(value), viewType: viewType, action: {
                arguments.toggleAutoplaySoundOnHover(!value)
            })
        case let .soundOnHoverDesc(_, viewType):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: strings().dataAndStorageAutoplaySoundOnHoverDesc, viewType: viewType)
        case let .sensitiveContent(_, value, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().dataAndStorageSensitiveContent, type: .switchable(value), viewType: viewType, action: {
                arguments.toggleSensitiveContent(!value)
            }, autoswitch: false)
        case let .sensitiveContentInfo(_, viewType):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: strings().dataAndStorageSensitiveContentInfo, viewType: viewType)
        case .proxyHeader:
            return GeneralTextRowItem(initialSize, stableId: stableId, text: strings().privacySettingsProxyHeader, viewType: .textTopItem)
        case let .proxySettings(_, text, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: strings().privacySettingsUseProxy, type: .nextContext(text), viewType: viewType, action: {
                arguments.openProxySettings()
            })
        case let .exportData(_, viewType):
            return GeneralInteractedRowItem(initialSize, stableId: stableId, name: FeatureNavigationHooks.shared.fullExportRowTitle(), type: .next, viewType: viewType, action: {
                arguments.openExportTelegramData()
            })
        case let .speech(_, _, row, viewType):
            return row.item(initialSize, viewType, actions: arguments.speech)
        case let .exportDataInfo(_, viewType):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: FeatureNavigationHooks.shared.fullExportRowInfo(), viewType: viewType)
        default:
            return GeneralRowItem(initialSize, height: 20, stableId: stableId, viewType: .separator)
        }
    }
}

private struct State: Equatable {
    public var storageUsage: AllStorageUsageStats?
    public var networkUsage: NetworkUsageStats?
    
}

private struct DataAndStorageData: Equatable {
    public let automaticMediaDownloadSettings: AutomaticMediaDownloadSettings
    public let voiceCallSettings: VoiceCallSettings
    
    public init(automaticMediaDownloadSettings: AutomaticMediaDownloadSettings, voiceCallSettings: VoiceCallSettings) {
        self.automaticMediaDownloadSettings = automaticMediaDownloadSettings
        self.voiceCallSettings = voiceCallSettings
    }
    
    public static func ==(lhs: DataAndStorageData, rhs: DataAndStorageData) -> Bool {
        return lhs.automaticMediaDownloadSettings == rhs.automaticMediaDownloadSettings && lhs.voiceCallSettings == rhs.voiceCallSettings
    }
}


private func entries(state: State, data: DataAndStorageData, proxy: ProxySettings, autoplayMedia: AutoplayMediaPreferences, contentSettingsConfiguration: ContentSettingsConfiguration?, speech: SpeechSettingsSnapshot, premium: Bool) -> [DataAndStorageEntry] {
    var entries: [DataAndStorageEntry] = []
    
    var sectionId:Int32 = 1
    entries.append(.sectionId(sectionId))
    sectionId += 1
    
    entries.append(.storageUsage(sectionId, strings().dataAndStorageStorageUsage, state.storageUsage?.totalStats.totalCount, viewType: .firstItem))
    entries.append(.networkUsage(sectionId, strings().dataAndStorageNetworkUsage, state.networkUsage?.totalCount, viewType: .lastItem))
    
    entries.append(.sectionId(sectionId))
    sectionId += 1


    entries.append(.automaticMediaDownloadHeader(sectionId, strings().dataAndStorageAutomaticDownloadHeader, viewType: .textTopItem))
    entries.append(.automaticDownloadMedia(sectionId, data.automaticMediaDownloadSettings.automaticDownload, viewType: .firstItem))
    entries.append(.photos(sectionId, data.automaticMediaDownloadSettings.categories.photo, data.automaticMediaDownloadSettings.automaticDownload, viewType: .innerItem))
    entries.append(.videos(sectionId, data.automaticMediaDownloadSettings.categories.video, data.automaticMediaDownloadSettings.automaticDownload, data.automaticMediaDownloadSettings.categories.video.fileSize, viewType: .innerItem))
    entries.append(.files(sectionId, data.automaticMediaDownloadSettings.categories.files, data.automaticMediaDownloadSettings.automaticDownload, data.automaticMediaDownloadSettings.categories.files.fileSize, viewType: .innerItem))
    entries.append(.resetDownloadSettings(sectionId, data.automaticMediaDownloadSettings != AutomaticMediaDownloadSettings.defaultSettings, viewType: .lastItem))
    
    entries.append(.sectionId(sectionId))
    sectionId += 1
    
    entries.append(.downloadFolder(sectionId, data.automaticMediaDownloadSettings.downloadFolder, viewType: .singleItem))

    
    entries.append(.sectionId(sectionId))
    sectionId += 1
    
    
    entries.append(.autoplayHeader(sectionId, viewType: .textTopItem))
    entries.append(.autoplayGifs(sectionId, autoplayMedia.gifs, viewType: .firstItem))
    entries.append(.autoplayVideos(sectionId, autoplayMedia.videos, viewType: .lastItem))

    
    entries.append(.sectionId(sectionId))
    sectionId += 1
    
    
    entries.append(.proxyHeader(sectionId))
    let text: String
    if let active = proxy.activeServer, proxy.enabled {
        switch active.connection {
        case .socks5:
            text = strings().proxySettingsSocks5
        case .mtp:
            text = strings().proxySettingsMTP
        case .web:
            text = strings().proxySettingsWEB
        }
    } else {
        text = strings().proxySettingsDisabled
    }
    entries.append(.proxySettings(sectionId, text, viewType: .singleItem))
    
    
    
    if let contentSettingsConfiguration = contentSettingsConfiguration, contentSettingsConfiguration.canAdjustSensitiveContent {
        entries.append(.sectionId(sectionId))
        sectionId += 1
        entries.append(.sensitiveContent(sectionId, contentSettingsConfiguration.sensitiveContentEnabled, viewType: .singleItem))
        entries.append(.sensitiveContentInfo(sectionId, viewType: .textBottomItem))
    }

    entries.append(.sectionId(sectionId))
    sectionId += 1

    entries.append(.exportData(sectionId, viewType: .singleItem))
    entries.append(.exportDataInfo(sectionId, viewType: .textBottomItem))

    entries.append(.sectionId(sectionId))
    sectionId += 1

    if speech.available {
        entries.append(.speech(sectionId, 0, .header, viewType: .textTopItem))
        entries.append(.speech(sectionId, 1, .autoDetect(speech.autoDetect), viewType: .firstItem))
        entries.append(.speech(sectionId, 2, .voice(speech.voiceOverride ?? !premium), viewType: .lastItem))
        entries.append(.sectionId(sectionId))
        sectionId += 1
        let allowDeselect = speech.languages.filter { $0.selected }.count > 1
        var rows: [SpeechSettingsRow] = []
        for status in speech.languages {
            rows.append(.language(status, autoDetect: speech.autoDetect, canDeselect: allowDeselect))
            if !speech.autoDetect && status.selected && !status.installed && !status.downloading {
                rows.append(.download(status))
            }
        }
        for (index, row) in rows.enumerated() {
            let type: GeneralViewType = rows.count == 1 ? .singleItem : index == 0 ? .firstItem : index == rows.count - 1 ? .lastItem : .innerItem
            entries.append(.speech(sectionId, Int32(index), row, viewType: type))
        }
        entries.append(.speech(sectionId, Int32(rows.count), .sharedModelInfo, viewType: .textBottomItem))
        entries.append(.sectionId(sectionId))
        sectionId += 1
        if speech.hasModels {
            entries.append(.speech(sectionId, 0, .delete, viewType: .singleItem))
            entries.append(.sectionId(sectionId))
        }
    }

    return entries
}


private func prepareTransition(left:[AppearanceWrapperEntry<DataAndStorageEntry>], right: [AppearanceWrapperEntry<DataAndStorageEntry>], initialSize: NSSize, arguments: DataAndStorageControllerArguments) -> TableUpdateTransition {
    let (removed, inserted, updated) = proccessEntriesWithoutReverse(left, right: right) { entry -> TableRowItem in
        return entry.entry.item(arguments, initialSize: initialSize)
    }
    return TableUpdateTransition(deleted: removed, inserted: inserted, updated: updated, animated: true)
}

open class DataAndStorageViewController<Context: AccountContextProtocol>: TableViewController<Context> {

    open override var defaultBarTitle: String {
        return strings().telegramDataAndStorageViewController
    }

    private let disposable = MetaDisposable()
    private var focusOnItemTag: DataAndStorageEntryTag?
    private let actionsDisposable = DisposableSet()
    public init(_ context: Context, focusOnItemTag: DataAndStorageEntryTag? = nil) {
        self.focusOnItemTag = focusOnItemTag
        super.init(context)
    }
    
    private let statePromise = ValuePromise(State(), ignoreRepeated: true)
    private let stateValue = Atomic(value: State())
    private func updateState(_ f:(State) -> State) {
        statePromise.set(stateValue.modify(f))
    }
    
    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        SpeechModels.shared.refresh()
        let signal = combineLatest(context.engine.resources.collectStorageUsageStats(), accountNetworkUsageStats(account: context.account, reset: [])) |> deliverOnMainQueue
        
        actionsDisposable.add(signal.start(next: { [weak self] storageUsage, networkUsage in
            self?.updateState { current in
                var current = current
                current.networkUsage = networkUsage
                current.storageUsage = storageUsage
                return current
            }
        }))

    }
    
    private var enableSensitiveContent:(()->Void)? = nil
    @objc private func enableExternalSensitiveContent() {
        enableSensitiveContent?()
    }
    
    
    open override func viewDidLoad() {
        super.viewDidLoad()
        
        

        
        let context = self.context
        let initialSize = self.atomicSize
        
        
        let updateSensitiveContentDisposable = MetaDisposable()
        actionsDisposable.add(updateSensitiveContentDisposable)
        
        let pushControllerImpl:(ViewController)->Void = { [weak self] controller in
            self?.navigationController?.push(controller)
        }
        
        let previous:Atomic<[AppearanceWrapperEntry<DataAndStorageEntry>]> = Atomic(value: [])
        let actionsDisposable = self.actionsDisposable
        
        
        let updatedContentSettingsConfiguration = contentSettingsConfiguration(network: context.account.network)
          |> map(Optional.init)
          let contentSettingsConfiguration = Promise<ContentSettingsConfiguration?>()
          contentSettingsConfiguration.set(.single(nil)
          |> then(updatedContentSettingsConfiguration))
        
        
        let updateSensitiveContent:(Bool)->Void = { [contentSettingsConfiguration] value in
            let _ = (contentSettingsConfiguration.get()
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak contentSettingsConfiguration] settings in
                if var settings = settings {
                    settings.sensitiveContentEnabled = value
                    contentSettingsConfiguration?.set(.single(settings))
                }
            })
            updateSensitiveContentDisposable.set(updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: value).start())
            
            context.contentConfig.sensitiveContentEnabled = true

        }
        
        enableSensitiveContent = {
            updateSensitiveContent(true)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(enableExternalSensitiveContent), name: NSNotification.Name("external_age_verify"), object: nil)

        
        let dataAndStorageDataPromise = Promise<DataAndStorageData>()
        dataAndStorageDataPromise.set(combineLatest(context.account.postbox.preferencesView(keys: [ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]), voiceCallSettings(context.sharedContext.accountManager))
            |> map { view, voiceCallSettings  -> DataAndStorageData in
                let automaticMediaDownloadSettings: AutomaticMediaDownloadSettings = view.values[ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]?.get(AutomaticMediaDownloadSettings.self) ?? AutomaticMediaDownloadSettings.defaultSettings
                
                return DataAndStorageData(automaticMediaDownloadSettings: automaticMediaDownloadSettings, voiceCallSettings: voiceCallSettings)
            })
        
        let arguments = DataAndStorageControllerArguments(openStorageUsage: {
            pushControllerImpl(DataUsageHooks.shared.makeStorageUsageController(context))
        }, openNetworkUsage: {
            pushControllerImpl(networkUsageStatsController(context: context))
        }, openCategorySettings: { category, title in
            pushControllerImpl(DownloadSettingsViewController(context, category, title, updateCategory: { category in
                _ = updateMediaDownloadSettingsInteractively(postbox: context.account.postbox, { current -> AutomaticMediaDownloadSettings in
                    switch title {
                    case strings().dataAndStorageAutomaticDownloadPhoto:
                        return current.withUpdatedCategories(current.categories.withUpdatedPhoto(category))
                    case strings().dataAndStorageAutomaticDownloadVideo:
                        return current.withUpdatedCategories(current.categories.withUpdatedVideo(category))
                    case strings().dataAndStorageAutomaticDownloadFiles:
                        return current.withUpdatedCategories(current.categories.withUpdatedFiles(category))
                    case strings().dataAndStorageAutomaticDownloadVoice:
                        return current.withUpdatedCategories(current.categories.withUpdatedVoice(category))
                    case strings().dataAndStorageAutomaticDownloadInstantVideo:
                        return current.withUpdatedCategories(current.categories.withUpdatedInstantVideo(category))
                    case strings().dataAndStorageAutomaticDownloadGIFs:
                        return current.withUpdatedCategories(current.categories.withUpdatedGif(category))
                    default:
                        return current
                    }
                }).start()
            }))
        }, toggleAutomaticDownload: { enabled in
            _ = updateMediaDownloadSettingsInteractively(postbox: context.account.postbox, { current -> AutomaticMediaDownloadSettings in
                return current.withUpdatedAutomaticDownload(enabled)
            }).start()
        }, resetDownloadSettings: {
            _ = (verifyAlertSignal(for: context.window, header: appName, information: strings().dataAndStorageConfirmResetSettings, ok: strings().modalOK, cancel: strings().modalCancel) |> filter { $0 == .basic } |> mapToSignal { _ -> Signal<Void, NoError> in
                return updateMediaDownloadSettingsInteractively(postbox: context.account.postbox, { _ -> AutomaticMediaDownloadSettings in
                    return AutomaticMediaDownloadSettings.defaultSettings
                })
            }).start()
        }, selectDownloadFolder: {
            selectFolder(for: context.window, completion: { newPath in
                _ = updateMediaDownloadSettingsInteractively(postbox: context.account.postbox, { current -> AutomaticMediaDownloadSettings in
                    return current.withUpdatedDownloadFolder(newPath)
                }).start()
            })
            
        }, toggleAutoplayGifs: { enable in
            _ = updateAutoplayMediaSettingsInteractively(postbox: context.account.postbox, {
                return $0.withUpdatedAutoplayGifs(enable)
            }).start()
            Analytics.shared.send(AnalyticsEvents.settingsChange(.dataAutoplayGifs(enable ? .enabled : .disabled)))
        }, toggleAutoplayVideos: { enable in
            _ = updateAutoplayMediaSettingsInteractively(postbox: context.account.postbox, {
                return $0.withUpdatedAutoplayVideos(enable)
            }).start()
            Analytics.shared.send(AnalyticsEvents.settingsChange(.dataAutoplayVideos(enable ? .enabled : .disabled)))
        }, toggleAutoplaySoundOnHover: { enable in
            _ = updateAutoplayMediaSettingsInteractively(postbox: context.account.postbox, {
                return $0.withUpdatedAutoplaySoundOnHover(enable)
            }).start()
        }, openProxySettings: {
            if let controller = FeatureNavigationHooks.shared.makeProxyListController(context, { servers in
                var message: String = ""
                for server in servers {
                    message += server.link + "\n\n"
                }
                message = message.trimmed
                
                DataUsageHooks.shared.shareLink(context, message)
            }, { controller in
                pushControllerImpl(controller)
            }) {
                pushControllerImpl(controller)
            }
        }, toggleSensitiveContent: { value in
            
            if value {
                
                let lastAgeVerification = FastSettings.lastAgeVerification
                
                if let lastAgeVerification, lastAgeVerification + .day > Date().timeIntervalSince1970 {
                    showModalText(
                        for: context.window,
                        text: strings().dataAndStorageVerifyAgainError(stringForMediumDate(timestamp: Int32(lastAgeVerification + .day)))
                    )
                } else {
                    let need_verification = context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)
                    
                    if need_verification {
                        if let controller = FeatureNavigationHooks.shared.makeVerifyAgeController(context) { showModal(with: controller, for: context.window) }
                    } else {
                        verifyAlert(for: context.window, header: strings().dataAndStorageSensitiveContentConfirmHeader, information: strings().dataAndStorageSensitiveContentConfirmText, ok: strings().dataAndStorageSensitiveContentConfirmOk, successHandler: { _ in
                            updateSensitiveContent(true)
                        })
                    }
                }
                
                
            } else {
                updateSensitiveContent(value)
            }
        }, openExportTelegramData: {
            FeatureNavigationHooks.shared.showFullExportModal(context)
        }, speech: SpeechSettingsActions(setVoice: { value in
            SpeechModels.shared.setLocalVoiceTranscription(value, account: context.account)
        }, delete: {
            let title = "Delete All Speech Models" //TODOLANG
            verifyAlert(for: context.window, header: title, isDestructive: true, successHandler: { _ in
                SpeechModels.shared.deleteModels()
            })
        }))

        let proxy:Signal<ProxySettings, NoError> = proxySettings(accountManager: context.sharedContext.accountManager)

        
     
        
        
        let speechSettings = combineLatest(
            SpeechModels.shared.settings(account: context.account),
            context.account.postbox.peerView(id: context.account.peerId) |> map { view in
                (view.peers[view.peerId] as? TelegramUser)?.isPremium ?? false
            } |> distinctUntilChanged
        )
        let signal = combineLatest(queue: .mainQueue(), statePromise.get(), dataAndStorageDataPromise.get(), appearanceSignal, proxy, autoplayMediaSettings(postbox: context.account.postbox), contentSettingsConfiguration.get(), speechSettings)
        |> map { state, dataAndStorageData, appearance, proxy, autoplayMediaSettings, contentSettingsConfiguration, speech -> TableUpdateTransition in
            let entries = entries(state: state, data: dataAndStorageData, proxy: proxy, autoplayMedia: autoplayMediaSettings, contentSettingsConfiguration: contentSettingsConfiguration, speech: speech.0, premium: speech.1).map { AppearanceWrapperEntry(entry: $0, appearance: appearance) }
            return prepareTransition(left: previous.swap(entries), right: entries, initialSize: initialSize.modify({$0}), arguments: arguments)
        } |> beforeNext { [weak self] _ in
            self?.readyOnce()
        } |> afterDisposed {
            actionsDisposable.dispose()
        } |> deliverOnMainQueue
        
        
        
        self.disposable.set(signal.start(next: { [weak self] transition in
            self?.genericView.merge(with: transition)
            self?.readyOnce()
            if let focusOnItemTag = self?.focusOnItemTag {
                self?.genericView.scroll(to: .center(id: focusOnItemTag.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), inset: NSEdgeInsets())
                self?.focusOnItemTag = nil
            }
        }))
        
    }
    
    deinit {
        disposable.dispose()
        NotificationCenter.default.removeObserver(self)
    }
    
    open override func getRightBarViewOnce() -> BarView {
        return BarView(20, controller: self)
    }

}
