import Foundation
@_exported import SpeechRoutingCore
import ApiCredentials
import PlatformServices
import Postbox
@preconcurrency import SwiftSignalKit
import TelegramCore
import InAppSettings
import Localization
#if canImport(libphonenumber)
import libphonenumber
#endif
import SpeechNative

public enum SpeechModelState: Equatable {
    case notDownloaded
    case downloading(Double)
    case paused(Double)
    case downloaded
    case updateAvailable
}

public struct SpeechLanguageStatus: Equatable {
    public let language: String
    public let modelLanguages: [String]
    public let bytes: Int64
    public let state: SpeechModelState
    public let modelDownloading: Bool
    public let downloadGivenUp: Bool
    public let variants: [String]
}

public struct SpeechSettingsSnapshot: Equatable {
    public let available: Bool
    public let autoDetect: Bool
    public let enabledLanguages: [String]
    public let variants: [String: String]
    public let liveText: Bool
    public let localTranscriptionPremium: Bool?
    public let localTranscriptionFree: Bool?
    public let languages: [SpeechLanguageStatus]
    public let hasDownloads: Bool
}

private struct SpeechModelEntry: Codable {
    let document: TelegramMediaFile
    let languages: [String]
    let version: Int32
    var listing: [String]? = nil
    var codes: [String]? = nil

    var listedLanguages: [String] { listing ?? languages }

    var key: String { languages.joined(separator: ",") }
    var id: Int64 { document.fileId.id }
}

private struct SpeechCatalog: Codable {
    let version: UInt32
    let appBuild: String
    let lastSuccess: Date
    let entries: [SpeechModelEntry]
}

private struct SpeechPreferences: Codable {
    var autoDetect = true
    var languages: [String] = []
    var remembered: String?
    var autoInstallPaused = false
    var videoCaptions = false
    var liveText = true
    var localTranscriptionPremium: Bool?
    var localTranscriptionFree: Bool?
    var variants: [String: String] = [:]
    var legacyVoiceOverrides: [String: Bool] = [:]

    private enum CodingKeys: String, CodingKey {
        case autoDetect, languages, remembered, autoInstallPaused, videoCaptions, liveText, localTranscriptionPremium, localTranscriptionFree, variants
        case legacyVoiceOverrides = "voiceOverrides"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoDetect = try container.decodeIfPresent(Bool.self, forKey: .autoDetect) ?? true
        languages = try container.decodeIfPresent([String].self, forKey: .languages) ?? []
        remembered = try container.decodeIfPresent(String.self, forKey: .remembered)
        autoInstallPaused = try container.decodeIfPresent(Bool.self, forKey: .autoInstallPaused) ?? false
        videoCaptions = try container.decodeIfPresent(Bool.self, forKey: .videoCaptions) ?? false
        liveText = try container.decodeIfPresent(Bool.self, forKey: .liveText) ?? true
        localTranscriptionPremium = try container.decodeIfPresent(Bool.self, forKey: .localTranscriptionPremium)
        localTranscriptionFree = try container.decodeIfPresent(Bool.self, forKey: .localTranscriptionFree)
        variants = try container.decodeIfPresent([String: String].self, forKey: .variants) ?? [:]
        legacyVoiceOverrides = try container.decodeIfPresent([String: Bool].self, forKey: .legacyVoiceOverrides) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(autoDetect, forKey: .autoDetect)
        try container.encode(languages, forKey: .languages)
        try container.encodeIfPresent(remembered, forKey: .remembered)
        try container.encode(autoInstallPaused, forKey: .autoInstallPaused)
        try container.encode(videoCaptions, forKey: .videoCaptions)
        try container.encode(liveText, forKey: .liveText)
        try container.encodeIfPresent(localTranscriptionPremium, forKey: .localTranscriptionPremium)
        try container.encodeIfPresent(localTranscriptionFree, forKey: .localTranscriptionFree)
        try container.encode(variants, forKey: .variants)
        if !legacyVoiceOverrides.isEmpty {
            try container.encode(legacyVoiceOverrides, forKey: .legacyVoiceOverrides)
        }
    }

    var detectsAutomatically: Bool { autoDetect || languages.isEmpty }

    var storesOnDeviceTranscription: Bool { localTranscriptionPremium == true || localTranscriptionFree == true }

    func localTranscription(isPremium: Bool) -> Bool {
        return isPremium ? (localTranscriptionPremium ?? false) : (localTranscriptionFree ?? true)
    }

    mutating func migrateLegacyVoiceOverrides(preferenceKey: String) -> Bool {
        guard !legacyVoiceOverrides.isEmpty else { return false }
        if localTranscriptionPremium == nil, localTranscriptionFree == nil,
           let value = legacyVoiceOverrides[preferenceKey] ?? legacyVoiceOverrides.sorted(by: { $0.key < $1.key }).first?.value {
            localTranscriptionPremium = value
            localTranscriptionFree = value
        }
        legacyVoiceOverrides.removeAll()
        return true
    }
}

private struct SpeechPausedDownload {
    let language: String
    let progress: Double
    let entryID: Int64
}

private enum SpeechAsset: Sendable {
    case recognizer(SpeechRecognizer)
    case languageID(SpeechLanguageModel)
    case vad
}

private enum SpeechModelKeys {
    static let lid = "tinylid"
    static let vad = "silero-vad"
}

private final class SpeechDownload: @unchecked Sendable {
    let entry: SpeechModelEntry
    let isUpdate: Bool
    var explicit: Bool
    var language: String?
    var downloadedBytes: Int64 = 0
    var publishedProgress = 0.0
    var unpacking = false
    let disposable = MetaDisposable()

    init(entry: SpeechModelEntry, isUpdate: Bool, explicit: Bool, language: String?) {
        self.entry = entry
        self.isUpdate = isUpdate
        self.explicit = explicit
        self.language = language
    }
}

public final class SpeechModels: @unchecked Sendable {
    public static let shared = SpeechModels(directory: storageDirectory(profile: ApiEnvironment.isolatedTestProfile))

    static func storageDirectory(profile: String?) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Telegram", isDirectory: true)
        let profileSupport = profile.map { support.appendingPathComponent("debug-\($0)", isDirectory: true) } ?? support
        return profileSupport.appendingPathComponent("OnDeviceSpeech", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "Telegram.Speech.Models", qos: .utility)
    private let files = DispatchQueue(label: "Telegram.Speech.ModelFiles", qos: .userInitiated)
    private let prediction = DispatchQueue(label: "Telegram.Speech.LanguageID", qos: .userInitiated)
    private let publishQueue = DispatchQueue(label: "Telegram.Speech.Notifications")
    private let signalQueue = Queue(name: "Telegram.Speech.SignalTimeout")
    private let revision = ValuePromise(0, ignoreRepeated: true)
    private let preparationRevision = ValuePromise(0, ignoreRepeated: true)
    private var preparationRevisionValue = 0
    private let accountDisposable = MetaDisposable()
    private let preferenceDisposable = MetaDisposable()
    private let request = MetaDisposable()
    private let fileManager = FileManager.default
    private let directory: URL
    private let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    private let libraryVersion = tinyasr_version()
    private var account: Account?
    private var catalog: SpeechCatalog?
    private var entries: [String: SpeechModelEntry] = [:]
    private var listing: [SpeechModelEntry] = []
    private var installed: [String: Int64] = [:]
    private var preferences: SpeechPreferences
    private var resident: [String: SpeechAsset] = [:]
    private var residentOrder: [String] = []
    private var failed: Set<String> = []
    private var pending: [(key: String, explicit: Bool, language: String?)] = []
    private var active: SpeechDownload?
    private var paused: [String: SpeechPausedDownload] = [:]
    private var waiters: [String: [UUID: (SpeechAsset?) -> Void]] = [:]
    private var reading: [String: UUID] = [:]
    private var lastRequestUptime: TimeInterval?
    private var lastRequestDate: Date?
    private var refreshID: UUID?
    private var refreshRequested = false
    private var downloadEnabled = false
    private var connected = false
    private var wifi = false
    private var monitor: PlatformObservation?
    private var revisionValue = 0
    private var keyboardLanguages: () -> [String] = { [] }

    init(directory: URL) {
        self.directory = directory
        lastRequestDate = Self.read(Date.self, from: directory.appendingPathComponent("last-request.json"))
        if lastRequestDate.map({ $0 > Date() }) == true { lastRequestDate = Date() }
        preferences = Self.read(SpeechPreferences.self, from: directory.appendingPathComponent("preferences.json")) ?? SpeechPreferences()
        if let stored = Self.read(SpeechCatalog.self, from: directory.appendingPathComponent("catalog.json")),
           stored.version == libraryVersion {
            refreshRequested = stored.entries.contains { Self.isRecognizer($0.key) && $0.codes == nil }
            catalog = stored
            setEntries(stored.entries)
        }
        installed = Self.read([String: Int64].self, from: directory.appendingPathComponent("installed.json")) ?? [:]
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let paths = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let retained = Set(installed.map { key, id in "\(key)-\(id).model" })
            for path in paths where path.pathExtension == "stage" ||
                (path.pathExtension == "model" && !retained.contains(path.lastPathComponent)) {
                try? fileManager.removeItem(at: path)
            }
        }
    }

    public func bind(accounts: Signal<Account?, NoError>, keyboardLanguages: @escaping () -> [String]) {
        guard #available(macOS 10.15, *) else { return }
        queue.async { [self] in
            self.keyboardLanguages = keyboardLanguages
            guard self.monitor == nil else { return }
            self.monitor = Platform.current.network.observePath(on: self.queue) { [weak self] path in
                guard let self = self else { return }
                self.connected = path.isConnected
                self.wifi = path.isConnected && !path.isMetered
                self.recheckDownloads()
                self.refreshIfNeeded()
            }
            self.scheduleRefresh()
        }
        accountDisposable.set(accounts.start(next: { [weak self] account in
            self?.queue.async { [weak self] in self?.setAccount(account) }
        }))
    }

    public var changes: Signal<Void, NoError> { revision.get() |> map { _ in () } }
    public var availability: Signal<Bool, NoError> { changes |> map { self.isAvailable } |> distinctUntilChanged }
    public var isAvailable: Bool { queue.sync { available } }
    public var hasCaptionLanguageModel: Bool { queue.sync { resident[SpeechModelKeys.lid] != nil || installedURL(SpeechModelKeys.lid) != nil } }
    public var autoDetect: Bool { queue.sync { preferences.detectsAutomatically } }
    public var transcribesWhileRecording: Bool { queue.sync { preferences.liveText } }
    public var lastDictationLanguage: String? { queue.sync { preferences.remembered } }

    public func localVoiceTranscription(isPremium: Bool) -> Bool {
        return queue.sync { preferences.localTranscription(isPremium: isPremium) }
    }

    public func settings() -> Signal<SpeechSettingsSnapshot, NoError> {
        return changes |> map { self.snapshot() } |> distinctUntilChanged
    }

    public func refresh() {
        queue.async {
            self.refreshRequested = true
            self.refreshIfNeeded()
        }
    }

    public func setSelection(autoDetect: Bool, languages: [String]) {
        queue.async {
            let wasDetectingAutomatically = self.preferences.detectsAutomatically
            self.preferences.autoDetect = autoDetect
            self.preferences.languages = Self.unique(languages)
            if self.preferences.detectsAutomatically != wasDetectingAutomatically {
                self.preferences.autoInstallPaused = false
            }
            self.savePreferences()
            self.enqueueBackgroundModels()
        }
    }

    public func setVariant(language: String, code: String) {
        queue.async {
            self.preferences.variants[language] = code
            self.savePreferences()
        }
    }

    public var videoCaptions: Bool { queue.sync { preferences.videoCaptions } }

    public func setVideoCaptions(_ enabled: Bool) {
        queue.async {
            self.preferences.videoCaptions = enabled
            self.savePreferences()
        }
    }

    public func setTranscribesWhileRecording(_ value: Bool) {
        queue.async {
            self.preferences.liveText = value
            self.savePreferences()
        }
    }

    public func download(language: String) {
        queue.async {
            self.requestLanguageDownload(language)
            self.savePreferences()
        }
    }

    public func pause(language: String) {
        queue.async {
            guard let key = self.routing.starting(candidates: [language], fallback: false)?.key,
                  self.waiters[key] == nil else { return }
            if let job = self.active, job.entry.key == key {
                guard !job.unpacking else { return }
                self.paused[key] = SpeechPausedDownload(language: language, progress: self.downloadProgress(job), entryID: job.entry.id)
                self.cancelActive()
                self.startNext()
            } else if let index = self.pending.firstIndex(where: { $0.key == key }), let entry = self.entries[key] {
                self.pending.remove(at: index)
                self.paused[key] = SpeechPausedDownload(language: language, progress: 0, entryID: entry.id)
            }
            self.publish()
        }
    }

    public func setLocalTranscription(onDevice: Bool, isPremium: Bool) {
        queue.async {
            if isPremium {
                self.preferences.localTranscriptionPremium = onDevice
            } else {
                self.preferences.localTranscriptionFree = onDevice
            }
            self.savePreferences()
        }
    }

    public func rememberDictationLanguage(_ language: String) {
        queue.async {
            guard self.preferences.detectsAutomatically, self.preferences.remembered != language else { return }
            self.preferences.remembered = language
            self.savePreferences()
        }
    }

    public func deleteModels() {
        queue.async {
            self.preferences.autoInstallPaused = true
            self.savePreferences()
            let previousPaths = self.installed.map { self.modelURL($0.key, $0.value) }
            self.installed.removeAll()
            self.resident.removeAll()
            self.residentOrder.removeAll()
            self.pending.removeAll()
            self.paused.removeAll()
            self.failed.removeAll()
            self.reading.removeAll()
            self.cancelActive()
            for key in Array(self.waiters.keys) { self.complete(key, asset: nil) }
            try? self.write(self.installed, name: "installed.json")
            for path in previousPaths { try? self.fileManager.removeItem(at: path) }
            self.publish()
        }
    }

    @available(macOS 10.15, *)
    public func startingRoute(account: Account, peerId: PeerId?, preferRemembered: Bool = false, allowFallback: Bool = false) async -> SpeechRoute? {
        guard isAvailable else { return nil }
        if !autoDetect {
            return queue.sync { routing.starting(candidates: preferences.languages, fallback: allowFallback) }
        }
        async let chat = first(Self.chatLanguages(account, peerId), fallback: [], seconds: 1.5)
        async let phone = first(account.postbox.transaction { ($0.getPeer(account.peerId) as? TelegramUser)?.phone }, fallback: nil, seconds: 1.5)
        let keyboards: [String] = await withCheckedContinuation { continuation in
            let keyboardLanguages = queue.sync { self.keyboardLanguages }
            DispatchQueue.main.async { continuation.resume(returning: keyboardLanguages()) }
        }
        let hints = await chat
        let phoneLanguages = Self.phoneLanguages(await phone)
        return queue.sync {
            guard available else { return nil }
            if !preferences.detectsAutomatically {
                return routing.starting(candidates: preferences.languages, fallback: allowFallback)
            }
            let remembered = preferRemembered ? preferences.remembered.map { [$0] } ?? [] : []
            return routing.starting(
                candidates: remembered + hints + [appCurrentLanguage.primaryLanguage.languageCode] + keyboards + Locale.preferredLanguages + phoneLanguages,
                fallback: true
            )
        }
    }

    @available(macOS 10.15, *)
    @MainActor func startingCaptions() -> SpeechRoute? {
        let keyboards = queue.sync { keyboardLanguages }()
        let languages = keyboards + [appCurrentLanguage.primaryLanguage.languageCode] + Locale.preferredLanguages
        return queue.sync {
            guard available else { return nil }
            guard preferences.detectsAutomatically else { return routing.starting(candidates: preferences.languages, fallback: false) }
            return routing.startingCaptions([preferences.remembered].compactMap { $0 } + languages)
        }
    }

    public func callCaptionCodes(_ languages: [String], in codes: [String]) -> [String] {
        let variants = queue.sync { preferences.variants }
        return SpeechLanguageCodes.resolve(languages, in: codes, variants: variants)
    }

    public func callCaptionRoute(language: String) -> SpeechRoute? {
        return queue.sync { available ? routing.captionRoute(language: language) : nil }
    }

    @available(macOS 10.15, *)
    public func callCaptionFiles(for route: SpeechRoute, explicit: Bool = true) async -> SpeechModelFiles? {
        guard !Task.isCancelled else { return nil }
        if let files = queue.sync(execute: { callCaptionFiles(key: route.key) }) {
            return files
        }
        guard await asset(route.key, explicit: explicit, wait: true, seconds: 300) != nil,
              !Task.isCancelled else { return nil }
        return queue.sync { callCaptionFiles(key: route.key) }
    }

    public func callCaptionDownloadProgress(for route: SpeechRoute) -> Signal<Double?, NoError> {
        return combineLatest(changes, preparationRevision.get())
        |> map { _ in
            self.queue.sync {
                guard let active = self.active, !active.unpacking, !active.isUpdate,
                      active.entry.key == route.key || active.entry.key == SpeechModelKeys.vad else { return nil }
                let vad = SpeechModelKeys.vad
                let modelSize = Double(self.entries[route.key]?.document.size ?? 0)
                let vadSize = Double(self.entries[vad]?.document.size ?? 0)
                let downloadedVAD = self.installedURL(vad) != nil ? vadSize : 0
                let wantedSize = modelSize + vadSize
                guard wantedSize > 0 else { return 0 }
                return min(1, (downloadedVAD + Double(active.downloadedBytes)) / wantedSize)
            }
        }
        |> distinctUntilChanged
    }

    private func publishPreparationProgress() {
        preparationRevisionValue += 1
        let value = preparationRevisionValue
        publishQueue.async { self.preparationRevision.set(value) }
    }

    private func callCaptionFiles(key: String) -> SpeechModelFiles? {
        guard available, entries[key] != nil, let recognizer = installedURL(key),
              let detector = installedURL(SpeechModelKeys.vad) else { return nil }
        return try? SpeechModelFiles(recognizer: recognizer, voiceDetector: detector)
    }

    public func route(for language: String, current: SpeechRoute, sure: Bool = true) -> SpeechRoute? {
        return queue.sync { available ? routing.route(for: language, current: current, sure: sure) : nil }
    }

    public func route(among probabilities: [String: Float], current: SpeechRoute, live: Bool = false) -> SpeechRoute? {
        return queue.sync { available ? routing.route(among: probabilities, current: current, live: live) : nil }
    }

    @available(macOS 10.15, *)
    public func load(_ route: SpeechRoute, explicit: Bool = false) async -> SpeechRecognizer? {
        if case let .recognizer(recognizer)? = await asset(route.key, explicit: explicit, wait: true, seconds: 300) {
            return recognizer
        }
        return nil
    }

    @available(macOS 10.15, *)
    public func loadIfInstalled(_ route: SpeechRoute) async -> SpeechRecognizer? {
        let installed = queue.sync {
            resident[route.key] != nil || (installedURL(route.key) != nil && installedURL(SpeechModelKeys.vad) != nil)
        }
        return installed ? await load(route) : nil
    }

    @available(macOS 10.15, *)
    public func languageID(_ pcm: [Float], wait: Bool = false, explicit: Bool = false, alreadySpeech: Bool = false) async -> SpeechLanguageVerdict? {
        guard !Task.isCancelled, !pcm.isEmpty,
              case let .languageID(model)? = await asset(SpeechModelKeys.lid, explicit: explicit, wait: wait, seconds: 30),
              !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            prediction.async {
                let speech = alreadySpeech ? pcm : SpeechLanguageVerdict.speechOnly(pcm)
                continuation.resume(returning: speech.count < 8_000 ? nil : model.predict(speech))
            }
        }
    }

    private var available: Bool {
        return account != nil && entries[SpeechModelKeys.vad] != nil && entries.values.contains { Self.isRecognizer($0.key) }
    }

    private var routing: SpeechRouting {
        let languages = entries.filter { Self.isRecognizer($0.key) }.mapValues(\.languages)
        let keys = installed.keys.filter { installedURL($0) != nil }
        return SpeechRouting(groups: languages, installed: Set(keys), variants: preferences.variants)
    }

    private func setAccount(_ account: Account?) {
        guard self.account !== account else { return }
        let wasRefreshing = refreshID != nil
        refreshID = nil
        request.set(nil)
        cancelActive()
        pending.removeAll()
        paused.removeAll()
        for key in Array(waiters.keys) { complete(key, asset: nil) }
        preferenceDisposable.set(nil)
        self.account = account
        downloadEnabled = false
        if let account = account {
            if preferences.migrateLegacyVoiceOverrides(preferenceKey: Self.preferenceKey(account)) {
                savePreferences()
            }
            refreshRequested = refreshRequested || wasRefreshing
            preferenceDisposable.set(automaticDownloadSettings(postbox: account.postbox).start(next: { [weak self, weak account] settings in
                self?.queue.async { [weak self, weak account] in
                    guard let self = self, let account = account, self.account === account else { return }
                    self.downloadEnabled = settings.automaticDownload
                    self.recheckDownloads()
                }
            }))
        }
        publish()
        refreshIfNeeded()
    }

    private func scheduleRefresh() {
        queue.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self = self else { return }
            self.refreshIfNeeded()
            self.scheduleRefresh()
        }
    }

    private func refreshIfNeeded() {
        guard connected, let account = account, refreshID == nil else { return }
        let date = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let elapsedInProcess = lastRequestUptime.map { uptime - $0 }
        let elapsedSinceAttempt = elapsedInProcess ?? lastRequestDate.map { date.timeIntervalSince($0) }
        guard SpeechModelPolicy.shouldRefresh(
            elapsedSinceAttempt: elapsedSinceAttempt,
            elapsedInProcess: elapsedInProcess,
            cachedAge: date.timeIntervalSince(catalog?.lastSuccess ?? .distantPast),
            available: available,
            appUpdated: catalog?.appBuild != appBuild,
            requested: refreshRequested
        ) else { return }
        let id = UUID()
        refreshID = id
        refreshRequested = false
        lastRequestUptime = uptime
        lastRequestDate = date
        try? write(date, name: "last-request.json")
        let models: Signal<[TelegramEngine.Messages.TranscriptionModel]??, NoError> = TelegramEngine(account: account).messages.getTranscriptionModels(version: Int32(clamping: libraryVersion))
            |> map { .some(.some($0)) }
            |> `catch` { _ in .single(.some(nil)) }
            |> timeout(30, queue: signalQueue, alternate: .single(nil))
        request.set(models.start(next: { [weak self, weak account] answer in
            self?.queue.async { [weak self, weak account] in
                guard let self = self, let account = account, self.account === account, self.refreshID == id else { return }
                self.refreshID = nil
                guard let value = answer else {
                    return
                }
                if let value = value {
                    let normalized = value.compactMap { entry -> SpeechModelEntry? in
                        let codes = Self.unique(entry.languages)
                        if codes == [SpeechModelKeys.lid] || codes == [SpeechModelKeys.vad] {
                            return SpeechModelEntry(document: entry.document, languages: codes, version: entry.version)
                        }
                        guard !codes.contains(SpeechModelKeys.vad), let listed = SpeechLanguageCodes.labels(codes) else { return nil }
                        return SpeechModelEntry(document: entry.document, languages: listed.sorted(), version: entry.version, listing: listed, codes: codes)
                    }
                    self.setEntries(normalized)
                    self.paused = self.paused.filter { self.entries[$0.key]?.id == $0.value.entryID }
                    let catalog = SpeechCatalog(version: self.libraryVersion, appBuild: self.appBuild, lastSuccess: Date(),
                                                entries: normalized)
                    self.catalog = catalog
                    try? self.write(catalog, name: "catalog.json")
                    self.failed.removeAll()
                } else {
                    self.setEntries([])
                    self.paused.removeAll()
                }
                if let active = self.active, self.entries[active.entry.key]?.id != active.entry.id {
                    self.cancelActive()
                }
                if !self.available {
                    self.pending.removeAll()
                    for key in Array(self.waiters.keys) { self.complete(key, asset: nil) }
                }
                self.publish()
                self.enqueueBackgroundModels()
            }
        }))
    }

    private func recheckDownloads() {
        if let active = active, !allowsDownload(update: active.isUpdate, explicit: active.explicit) {
            cancelActive()
        }
        enqueueBackgroundModels()
    }

    private func allowsDownload(update: Bool, explicit: Bool) -> Bool {
        return SpeechModelPolicy.allowsDownload(connected: connected, wifi: wifi, autoDownload: downloadEnabled,
                                                replacingInstalled: update, explicit: explicit)
    }

    private func enqueueBackgroundModels() {
        guard available, connected, downloadEnabled, !preferences.autoInstallPaused else {
            startNext()
            return
        }
        if wifi {
            for key in installed.keys.sorted() where entries[key]?.id != installed[key] && paused[key] == nil {
                enqueue(key, explicit: false)
            }
        }
        if preferences.detectsAutomatically || preferences.storesOnDeviceTranscription {
            enqueue(SpeechModelKeys.lid, explicit: false)
        }
        let candidates = [appCurrentLanguage.primaryLanguage.languageCode] + Locale.preferredLanguages
        let groups: [String]
        if preferences.detectsAutomatically {
            groups = routing.starting(candidates: candidates, fallback: true).map { [$0.key] } ?? []
        } else {
            groups = preferences.languages.compactMap { routing.starting(candidates: [$0], fallback: false)?.key }
        }
        for group in groups where paused[group] == nil { enqueue(group, explicit: false) }
        startNext()
    }

    private func requestLanguageDownload(_ language: String) {
        guard available, let route = routing.starting(candidates: [language], fallback: false) else { return }
        preferences.autoInstallPaused = false
        enqueue(SpeechModelKeys.lid, explicit: installedURL(SpeechModelKeys.lid) == nil)
        enqueue(route.key, explicit: true, language: language)
        startNext()
    }

    private func enqueue(_ key: String, explicit: Bool, language: String? = nil) {
        if Self.isRecognizer(key), installedURL(SpeechModelKeys.vad) == nil {
            enqueue(SpeechModelKeys.vad, explicit: explicit)
        }
        guard let entry = entries[key], installedURL(key, expected: entry.id) == nil, !failed.contains(key) else { return }
        paused.removeValue(forKey: key)
        if let active = active, active.entry.key == key {
            active.explicit = active.explicit || explicit
            active.language = active.language ?? language
        } else if let index = pending.firstIndex(where: { $0.key == key }) {
            pending[index].explicit = pending[index].explicit || explicit
            pending[index].language = pending[index].language ?? language
        } else {
            pending.append((key, explicit, language))
        }
    }

    private func startNext() {
        guard active == nil, available, let account = account else { return }
        while !pending.isEmpty {
            let vadIndex = installedURL(SpeechModelKeys.vad) == nil ? pending.firstIndex { $0.key == SpeechModelKeys.vad } : nil
            let index = vadIndex ?? pending.firstIndex { $0.explicit } ?? pending.startIndex
            let next = pending.remove(at: index)
            guard let entry = entries[next.key], !failed.contains(next.key),
                  installedURL(next.key, expected: entry.id) == nil else { continue }
            let update = installedURL(next.key) != nil
            guard allowsDownload(update: update, explicit: next.explicit),
                  !Self.isRecognizer(next.key) || installedURL(SpeechModelKeys.vad) != nil else {
                complete(next.key, asset: nil)
                continue
            }
            let job = SpeechDownload(entry: entry, isUpdate: update, explicit: next.explicit, language: next.language)
            active = job
            publish()
            let document = entry.document
            let box = account.postbox.mediaBox
            let reference = FileMediaReference.standalone(media: document).resourceReference(document.resource)
            let fetch: Signal<Bool, NoError> = fetchedMediaResource(mediaBox: box, userLocation: .other, userContentType: .file, reference: reference)
            |> filter { _ in false }
            |> map { _ in true }
            |> then(.single(true))
            |> `catch` { _ in .single(false) }
            let contents = fetch |> mapToSignal { fetched -> Signal<MediaResourceData?, NoError> in
                guard fetched else { return .single(nil) }
                return box.resourceData(document.resource)
                    |> filter { $0.complete }
                    |> take(1)
                    |> map { Optional($0) }
            }
            |> timeout(300, queue: signalQueue, alternate: .single(nil))
            let subscriptions = DisposableSet()
            subscriptions.add(contents.start(next: { [weak self, weak job] resource in
                self?.queue.async { [weak self, weak job] in
                    guard let self = self, let job = job, self.active === job else { return }
                    if let resource = resource {
                        job.unpacking = true
                        self.publishPreparationProgress()
                        self.unpack(resource, job: job)
                    } else {
                        self.finish(job, stage: nil, asset: nil)
                    }
                }
            }))
            let incremental = box.resourceData(document.resource, option: .incremental(waitUntilFetchStatus: false))
            subscriptions.add(incremental.start(next: { [weak self, weak job] data in
                self?.queue.async { [weak self, weak job] in
                    guard let self, let job, self.active === job, !job.unpacking,
                          data.size != job.downloadedBytes else { return }
                    job.downloadedBytes = data.size
                    self.publishPreparationProgress()
                    self.publishDownloadProgress(of: job)
                }
            }))
            job.disposable.set(subscriptions)
            return
        }
    }

    private func unpack(_ resource: MediaResourceData, job: SpeechDownload) {
        let stage = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("stage")
        let vadURL = installedURL(SpeechModelKeys.vad)
        files.async {
            let key = job.entry.key
            let source = resource.lease(fileName: "speech.model")
            let unpacked = source.map { telegram_speech_unpack($0.path, stage.path, 256 * 1024 * 1024) } ?? false
            source?.release()
            let asset: SpeechAsset?
            if !unpacked {
                asset = nil
            } else if key == SpeechModelKeys.vad {
                asset = validateSpeechVAD(stage) ? .vad : nil
            } else if key == SpeechModelKeys.lid {
                asset = SpeechLanguageModel(url: stage).map(SpeechAsset.languageID)
            } else if let vadURL = vadURL {
                asset = SpeechRecognizer(model: stage, vad: vadURL).map(SpeechAsset.recognizer)
            } else {
                asset = nil
            }
            self.queue.async {
                self.finish(job, stage: stage, asset: asset)
            }
        }
    }

    private func finish(_ job: SpeechDownload, stage: URL?, asset: SpeechAsset?) {
        defer {
            if let stage = stage { try? fileManager.removeItem(at: stage) }
        }
        guard active === job else { return }
        active = nil
        job.disposable.dispose()
        let key = job.entry.key
        guard entries[key]?.id == job.entry.id, allowsDownload(update: job.isUpdate, explicit: job.explicit) else {
            complete(key, asset: nil)
            publish()
            startNext()
            return
        }
        if let stage = stage, let asset = asset, install(stage, entry: job.entry) {
            if key == SpeechModelKeys.vad {
                for candidate in Array(resident.keys) where Self.isRecognizer(candidate) {
                    resident.removeValue(forKey: candidate)
                    residentOrder.removeAll { $0 == candidate }
                }
                for candidate in Array(reading.keys) where Self.isRecognizer(candidate) {
                    reading.removeValue(forKey: candidate)
                }
                for candidate in Array(waiters.keys) where Self.isRecognizer(candidate) {
                    readInstalled(candidate)
                }
            }
            retain(asset, key: key)
            complete(key, asset: asset)
        } else {
            failed.insert(key)
            refreshRequested = true
            complete(key, asset: nil)
            if key == SpeechModelKeys.vad && installedURL(key) == nil {
                for candidate in Array(waiters.keys) where Self.isRecognizer(candidate) {
                    complete(candidate, asset: nil)
                }
            }
            refreshIfNeeded()
        }
        publish()
        startNext()
    }

    private func install(_ stage: URL, entry: SpeechModelEntry) -> Bool {
        let path = modelURL(entry.key, entry.id)
        let previous = installed[entry.key]
        do {
            if fileManager.fileExists(atPath: path.path) { try fileManager.removeItem(at: path) }
            try fileManager.moveItem(at: stage, to: path)
            var next = installed
            next[entry.key] = entry.id
            try write(next, name: "installed.json")
            installed = next
            if let previous = previous, previous != entry.id {
                try? fileManager.removeItem(at: modelURL(entry.key, previous))
            }
            return true
        } catch {
            try? fileManager.removeItem(at: path)
            return false
        }
    }

    @available(macOS 10.15, *)
    private func asset(_ key: String, explicit: Bool, wait: Bool, seconds: Double) async -> SpeechAsset? {
        let id = UUID()
        let cancelled = Atomic(value: false)
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard !cancelled.modify({ $0 }), self.available, self.entries[key] != nil else {
                        continuation.resume(returning: nil)
                        return
                    }
                    if let asset = self.resident[key] {
                        continuation.resume(returning: asset)
                        return
                    }
                    let local = self.installedURL(key) != nil && (!Self.isRecognizer(key) || self.installedURL(SpeechModelKeys.vad) != nil)
                    if explicit, self.preferences.autoInstallPaused {
                        self.preferences.autoInstallPaused = false
                        self.savePreferences()
                    }
                    let missingVAD = Self.isRecognizer(key) && self.installedURL(SpeechModelKeys.vad) == nil
                    if !local && (!wait || !self.allowsDownload(update: false, explicit: explicit) ||
                                  self.failed.contains(key) || (missingVAD && self.failed.contains(SpeechModelKeys.vad))) {
                        self.enqueue(key, explicit: explicit)
                        self.startNext()
                        continuation.resume(returning: nil)
                        return
                    }
                    self.waiters[key, default: [:]][id] = { continuation.resume(returning: $0) }
                    self.queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                        self?.removeWaiter(key, id: id)
                    }
                    if local {
                        self.readInstalled(key)
                    } else {
                        self.enqueue(key, explicit: explicit)
                        self.startNext()
                    }
                }
            }
        }, onCancel: {
            _ = cancelled.swap(true)
            self.queue.async { self.removeWaiter(key, id: id) }
        })
    }

    private func removeWaiter(_ key: String, id: UUID) {
        guard let removed = waiters[key]?.removeValue(forKey: id) else { return }
        if waiters[key]?.isEmpty == true { waiters.removeValue(forKey: key) }
        removed(nil)
    }

    private func readInstalled(_ key: String) {
        guard reading[key] == nil, let path = installedURL(key), let id = installed[key] else { return }
        let vadURL = installedURL(SpeechModelKeys.vad)
        let generation = UUID()
        reading[key] = generation
        files.async {
            let asset: SpeechAsset?
            if key == SpeechModelKeys.lid {
                asset = SpeechLanguageModel(url: path).map(SpeechAsset.languageID)
            } else if let vadURL = vadURL {
                asset = SpeechRecognizer(model: path, vad: vadURL).map(SpeechAsset.recognizer)
            } else {
                asset = nil
            }
            self.queue.async {
                guard self.reading[key] == generation else { return }
                self.reading.removeValue(forKey: key)
                guard self.available else {
                    self.complete(key, asset: nil)
                    return
                }
                if self.installed[key] != id {
                    if let current = self.resident[key] {
                        self.complete(key, asset: current)
                    } else {
                        self.readInstalled(key)
                    }
                    return
                }
                if let asset = asset {
                    self.retain(asset, key: key)
                    self.complete(key, asset: asset)
                } else {
                    self.installed.removeValue(forKey: key)
                    try? self.write(self.installed, name: "installed.json")
                    try? self.fileManager.removeItem(at: path)
                    self.complete(key, asset: nil)
                    self.refreshRequested = true
                    self.refreshIfNeeded()
                    self.publish()
                }
            }
        }
    }

    private func retain(_ asset: SpeechAsset, key: String) {
        guard key != SpeechModelKeys.vad else { return }
        resident[key] = asset
        if key != SpeechModelKeys.lid {
            residentOrder.removeAll { $0 == key }
            residentOrder.append(key)
            if residentOrder.count > 2 {
                resident.removeValue(forKey: residentOrder.removeFirst())
            }
        }
    }

    private func cancelActive() {
        if let active = active {
            self.active = nil
            active.disposable.dispose()
            complete(active.entry.key, asset: nil)
        }
    }

    private func complete(_ key: String, asset: SpeechAsset?) {
        waiters.removeValue(forKey: key)?.values.forEach { $0(asset) }
    }

    private func snapshot() -> SpeechSettingsSnapshot {
        return queue.sync {
            SpeechSettingsSnapshot(available: available, autoDetect: preferences.detectsAutomatically,
                                   enabledLanguages: preferences.languages, variants: preferences.variants,
                                   liveText: preferences.liveText,
                                   localTranscriptionPremium: preferences.localTranscriptionPremium,
                                   localTranscriptionFree: preferences.localTranscriptionFree,
                                   languages: languageStatuses(),
                                   hasDownloads: !installed.isEmpty || active != nil || !paused.isEmpty)
        }
    }

    private func languageStatuses() -> [SpeechLanguageStatus] {
        let routing = self.routing
        let current = listing.filter { Self.isRecognizer($0.key) && entries[$0.key]?.id == $0.id }
        return Self.unique(current.flatMap(\.listedLanguages)).compactMap { language in
            guard let route = routing.starting(candidates: [language], fallback: false), let entry = entries[route.key] else { return nil }
            let codes = SpeechLanguageCodes.ordered(language, in: entry.codes ?? entry.languages)
            return SpeechLanguageStatus(language: language, modelLanguages: entry.languages, bytes: entry.document.size ?? 0,
                                        state: modelState(of: entry, language: language),
                                        modelDownloading: isDownloadingForRow(entry.key), downloadGivenUp: failed.contains(entry.key),
                                        variants: codes.count > 1 ? codes : [])
        }
    }

    private func modelState(of entry: SpeechModelEntry, language: String) -> SpeechModelState {
        let key = entry.key
        if installedURL(key, expected: entry.id) != nil && installedURL(SpeechModelKeys.vad) != nil {
            return .downloaded
        }
        if let job = active, job.entry.key == key, job.language == language {
            return .downloading(downloadProgress(job))
        }
        if pending.contains(where: { $0.key == key && $0.language == language }) {
            return .downloading(0)
        }
        if let stopped = paused[key], stopped.language == language, stopped.entryID == entry.id {
            return .paused(stopped.progress)
        }
        return installedURL(key) != nil && installed[key] != entry.id ? .updateAvailable : .notDownloaded
    }

    private func isDownloadingForRow(_ key: String) -> Bool {
        if let active, active.entry.key == key, active.language != nil {
            return true
        }
        return pending.contains { $0.key == key && $0.language != nil }
    }

    private func downloadProgress(_ job: SpeechDownload) -> Double {
        guard !job.unpacking else { return 1 }
        let size = job.entry.document.size ?? 0
        return size > 0 ? min(1, Double(job.downloadedBytes) / Double(size)) : 0
    }

    private func publishDownloadProgress(of job: SpeechDownload) {
        let progress = downloadProgress(job)
        guard progress >= 1 || progress - job.publishedProgress >= 0.01 else { return }
        job.publishedProgress = progress
        publish()
    }

    private func setEntries(_ list: [SpeechModelEntry]) {
        listing = list
        entries = Self.index(list)
    }

    private func installedURL(_ key: String, expected: Int64? = nil) -> URL? {
        guard let id = installed[key], expected == nil || expected == id else { return nil }
        let url = modelURL(key, id)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private func modelURL(_ key: String, _ id: Int64) -> URL {
        return directory.appendingPathComponent("\(key)-\(id).model")
    }

    private func publish() {
        revisionValue += 1
        let value = revisionValue
        publishQueue.async { self.revision.set(value) }
    }

    private func savePreferences() {
        try? write(preferences, name: "preferences.json")
        publish()
    }

    private func write<T: Encodable>(_ value: T, name: String) throws {
        try JSONEncoder().encode(value).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let bytes = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: bytes)
    }

    private static func index(_ entries: [SpeechModelEntry]) -> [String: SpeechModelEntry] {
        return Dictionary(entries.sorted { $0.version < $1.version }.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func isRecognizer(_ key: String) -> Bool {
        return key != SpeechModelKeys.lid && key != SpeechModelKeys.vad
    }

    private static func preferenceKey(_ account: Account) -> String {
        return "\(account.peerId.toInt64())-\(account.testingEnvironment)"
    }

    private static func chatLanguages(_ account: Account, _ peerId: PeerId?) -> Signal<[String], NoError> {
        #if os(macOS)
        return TelegramEngine(account: account).messages.getTranscriptionLanguages(peerId: peerId)
        #else
        return .single([])
        #endif
    }

    private static func phoneLanguages(_ phone: String?) -> [String] {
        #if canImport(libphonenumber)
        guard let phone = phone, !phone.isEmpty else { return [] }
        let util = NBPhoneNumberUtil()
        guard let number = try? util.parse("+" + phone, defaultRegion: nil),
              let country = util.getRegionCode(for: number) else { return [] }
        return Locale.availableIdentifiers.compactMap { identifier in
            let locale = Locale(identifier: identifier)
            return locale.regionCode == country ? locale.languageCode : nil
        }
        #else
        return []
        #endif
    }

    @available(macOS 10.15, *)
    private func first<T>(_ signal: Signal<T, NoError>, fallback: T, seconds: Double) async -> T {
        return await withCheckedContinuation { continuation in
            _ = (signal |> then(.single(fallback)) |> take(1)
                |> timeout(seconds, queue: signalQueue, alternate: .single(fallback)))
                .startStandalone(next: { continuation.resume(returning: $0) })
        }
    }
}
