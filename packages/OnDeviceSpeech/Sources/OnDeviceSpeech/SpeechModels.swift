import Foundation
import Network
import ApiCredentials
import Postbox
@preconcurrency import SwiftSignalKit
import TelegramCore
import InAppSettings
import Localization
import libphonenumber
import SpeechNative

public struct SpeechLanguageStatus: Equatable {
    public let language: String
    public let modelLanguages: [String]
    public let bytes: Int64?
    public let selected: Bool
    public let installed: Bool
    public let downloading: Bool
    public let updating: Bool
}

public struct SpeechSettingsSnapshot: Equatable {
    public let available: Bool
    public let autoDetect: Bool
    public let voiceOverride: Bool?
    public let languages: [SpeechLanguageStatus]
    public let hasModels: Bool
}

private struct SpeechModelEntry: Codable {
    let document: TelegramMediaFile
    let languages: [String]
    let version: Int32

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
    var voiceOverrides: [String: Bool] = [:]
    var remembered: String?
    var autoInstallPaused = false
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
    var downloadedBytes: Int64 = 0
    var unpacking = false
    let disposable = MetaDisposable()

    init(entry: SpeechModelEntry, isUpdate: Bool, explicit: Bool) {
        self.entry = entry
        self.isUpdate = isUpdate
        self.explicit = explicit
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
    private var installed: [String: Int64] = [:]
    private var preferences: SpeechPreferences
    private var resident: [String: SpeechAsset] = [:]
    private var residentOrder: [String] = []
    private var failed: Set<String> = []
    private var pending: [(key: String, explicit: Bool)] = []
    private var active: SpeechDownload?
    private var waiters: [String: [UUID: (SpeechAsset?) -> Void]] = [:]
    private var reading: [String: UUID] = [:]
    private var lastRequestUptime: TimeInterval?
    private var lastRequestDate: Date?
    private var refreshID: UUID?
    private var refreshRequested = false
    private var downloadEnabled = false
    private var connected = false
    private var wifi = false
    private var monitor: AnyObject?
    private var revisionValue = 0
    private var keyboardLanguages: () -> [String] = { [] }

    init(directory: URL) {
        self.directory = directory
        lastRequestDate = Self.read(Date.self, from: directory.appendingPathComponent("last-request.json"))
        if lastRequestDate.map({ $0 > Date() }) == true { lastRequestDate = Date() }
        preferences = Self.read(SpeechPreferences.self, from: directory.appendingPathComponent("preferences.json")) ?? SpeechPreferences()
        if let stored = Self.read(SpeechCatalog.self, from: directory.appendingPathComponent("catalog.json")),
           stored.version == libraryVersion {
            catalog = stored
            entries = Self.index(stored.entries)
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
            let monitor = nw_path_monitor_create()
            self.monitor = monitor
            nw_path_monitor_set_update_handler(monitor) { [weak self] path in
                guard let self = self else { return }
                let connected = nw_path_get_status(path) == nw_path_status_satisfied
                self.connected = connected
                self.wifi = connected && !nw_path_is_expensive(path) && !nw_path_is_constrained(path)
                self.recheckDownloads()
                self.refreshIfNeeded()
            }
            nw_path_monitor_set_queue(monitor, self.queue)
            nw_path_monitor_start(monitor)
            self.scheduleRefresh()
        }
        accountDisposable.set(accounts.start(next: { [weak self] account in
            self?.queue.async { [weak self] in self?.setAccount(account) }
        }))
    }

    public var changes: Signal<Void, NoError> { revision.get() |> map { _ in () } }
    public var availability: Signal<Bool, NoError> { changes |> map { self.isAvailable } |> distinctUntilChanged }
    public var isAvailable: Bool { queue.sync { available } }
    public var autoDetect: Bool { queue.sync { preferences.autoDetect } }
    public var lastDictationLanguage: String? { queue.sync { preferences.remembered } }

    public func localVoiceTranscription(isPremium: Bool, account: Account? = nil) -> Bool {
        return queue.sync {
            let key = account.map(Self.preferenceKey) ?? self.account.map(Self.preferenceKey)
            return key.flatMap { preferences.voiceOverrides[$0] } ?? !isPremium
        }
    }

    public func settings(account: Account) -> Signal<SpeechSettingsSnapshot, NoError> {
        return changes |> map { self.snapshot(account: account) } |> distinctUntilChanged
    }

    public func refresh() {
        queue.async {
            self.refreshRequested = true
            self.refreshIfNeeded()
        }
    }

    public func setAutoDetect(_ value: Bool) {
        queue.async {
            self.preferences.autoDetect = value
            if !value, self.preferences.languages.isEmpty,
               let language = self.routing.starting(candidates: [appCurrentLanguage.languageCode] + Locale.preferredLanguages, fallback: true)?.languages.first {
                self.preferences.languages = [language]
            }
            self.preferences.autoInstallPaused = false
            self.savePreferences()
            self.enqueueBackgroundModels()
        }
    }

    public func setLanguage(_ language: String, enabled: Bool) {
        queue.async {
            guard self.available else { return }
            if enabled {
                if !self.preferences.languages.contains(language) {
                    self.preferences.languages.append(language)
                }
                self.requestLanguageDownload(language)
            } else if self.preferences.languages.count > 1 {
                self.preferences.languages.removeAll { $0 == language }
            }
            self.savePreferences()
        }
    }

    public func download(language: String) {
        queue.async {
            self.requestLanguageDownload(language)
            self.savePreferences()
        }
    }

    public func setLocalVoiceTranscription(_ enabled: Bool, account: Account) {
        queue.async {
            self.preferences.voiceOverrides[Self.preferenceKey(account)] = enabled
            self.savePreferences()
        }
    }

    public func rememberDictationLanguage(_ language: String) {
        queue.async {
            guard self.preferences.autoDetect, self.preferences.remembered != language else { return }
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
            return queue.sync { routing.starting(candidates: preferences.languages, fallback: preferences.languages.isEmpty || allowFallback) }
        }
        let engine = TelegramEngine(account: account)
        async let chat = first(engine.messages.getTranscriptionLanguages(peerId: peerId), fallback: [], seconds: 1.5)
        async let phone = first(account.postbox.transaction { ($0.getPeer(account.peerId) as? TelegramUser)?.phone }, fallback: nil, seconds: 1.5)
        let keyboards: [String] = await withCheckedContinuation { continuation in
            let keyboardLanguages = queue.sync { self.keyboardLanguages }
            DispatchQueue.main.async { continuation.resume(returning: keyboardLanguages()) }
        }
        let hints = await chat
        let phoneLanguages = Self.phoneLanguages(await phone)
        return queue.sync {
            guard available else { return nil }
            if !preferences.autoDetect {
                return routing.starting(candidates: preferences.languages, fallback: preferences.languages.isEmpty || allowFallback)
            }
            let remembered = preferRemembered ? preferences.remembered.map { [$0] } ?? [] : []
            return routing.starting(
                candidates: remembered + hints + [appCurrentLanguage.primaryLanguage.languageCode] + keyboards + Locale.preferredLanguages + phoneLanguages,
                fallback: true
            )
        }
    }

    public func callCaptionRoute(language: String) -> SpeechRoute? {
        return queue.sync { available ? routing.starting(candidates: [language], fallback: false) : nil }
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
        return SpeechRouting(groups: languages, installed: Set(keys))
    }

    private func setAccount(_ account: Account?) {
        guard self.account !== account else { return }
        let wasRefreshing = refreshID != nil
        refreshID = nil
        request.set(nil)
        cancelActive()
        pending.removeAll()
        for key in Array(waiters.keys) { complete(key, asset: nil) }
        preferenceDisposable.set(nil)
        self.account = account
        downloadEnabled = false
        if let account = account {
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
                        let languages = Set(entry.languages.compactMap { raw in
                            if raw == SpeechModelKeys.lid || raw == SpeechModelKeys.vad { return raw }
                            return speechLanguageCode(raw) == raw ? raw : nil
                        }).sorted()
                        guard !languages.isEmpty, languages.count == Set(entry.languages).count,
                              languages.count == 1 || !languages.contains(where: { $0 == SpeechModelKeys.lid || $0 == SpeechModelKeys.vad }) else { return nil }
                        return SpeechModelEntry(document: entry.document, languages: languages, version: entry.version)
                    }
                    self.entries = Self.index(normalized)
                    let catalog = SpeechCatalog(version: self.libraryVersion, appBuild: self.appBuild, lastSuccess: Date(),
                                                entries: Array(self.entries.values))
                    self.catalog = catalog
                    try? self.write(catalog, name: "catalog.json")
                    self.failed.removeAll()
                } else {
                    self.entries.removeAll()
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
            for key in installed.keys.sorted() where entries[key]?.id != installed[key] {
                enqueue(key, explicit: false)
            }
        }
        if preferences.autoDetect || preferences.voiceOverrides.values.contains(true) {
            enqueue(SpeechModelKeys.lid, explicit: false)
        }
        let candidates = [appCurrentLanguage.primaryLanguage.languageCode] + Locale.preferredLanguages
        let groups: [String]
        if preferences.autoDetect {
            groups = routing.starting(candidates: candidates, fallback: true).map { [$0.key] } ?? []
        } else {
            groups = preferences.languages.compactMap { routing.starting(candidates: [$0], fallback: false)?.key }
        }
        for group in groups { enqueue(group, explicit: false) }
        startNext()
    }

    private func requestLanguageDownload(_ language: String) {
        guard available, let route = routing.starting(candidates: [language], fallback: false) else { return }
        preferences.autoInstallPaused = false
        enqueue(SpeechModelKeys.lid, explicit: true)
        enqueue(route.key, explicit: true)
        startNext()
    }

    private func enqueue(_ key: String, explicit: Bool) {
        if Self.isRecognizer(key), installedURL(SpeechModelKeys.vad) == nil {
            enqueue(SpeechModelKeys.vad, explicit: explicit)
        }
        guard let entry = entries[key], installedURL(key, expected: entry.id) == nil, !failed.contains(key) else { return }
        if let active = active, active.entry.key == key {
            active.explicit = active.explicit || explicit
        } else if let index = pending.firstIndex(where: { $0.key == key }) {
            pending[index].explicit = pending[index].explicit || explicit
        } else {
            pending.append((key, explicit))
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
            let job = SpeechDownload(entry: entry, isUpdate: update, explicit: next.explicit)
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

    private func snapshot(account: Account) -> SpeechSettingsSnapshot {
        return queue.sync {
            let routing = self.routing
            let languages = Set(routing.groups.values.flatMap { $0 }).sorted()
            let status = languages.compactMap { language -> SpeechLanguageStatus? in
                guard let route = routing.starting(candidates: [language], fallback: false), let entry = entries[route.key] else { return nil }
                let isInstalled = installedURL(route.key) != nil && installedURL(SpeechModelKeys.vad) != nil
                let isDownloading = active?.entry.key == route.key || pending.contains { $0.key == route.key }
                return SpeechLanguageStatus(language: language, modelLanguages: entry.languages, bytes: entry.document.size,
                                            selected: preferences.languages.contains(language), installed: isInstalled,
                                            downloading: isDownloading, updating: isInstalled && installed[route.key] != entry.id)
            }
            return SpeechSettingsSnapshot(available: available, autoDetect: preferences.autoDetect,
                                          voiceOverride: preferences.voiceOverrides[Self.preferenceKey(account)],
                                          languages: status, hasModels: !installed.isEmpty || active != nil)
        }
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

    private static func isRecognizer(_ key: String) -> Bool {
        return key != SpeechModelKeys.lid && key != SpeechModelKeys.vad
    }

    private static func preferenceKey(_ account: Account) -> String {
        return "\(account.peerId.toInt64())-\(account.testingEnvironment)"
    }

    private static func phoneLanguages(_ phone: String?) -> [String] {
        guard let phone = phone, !phone.isEmpty else { return [] }
        let util = NBPhoneNumberUtil()
        guard let number = try? util.parse("+" + phone, defaultRegion: nil),
              let country = util.getRegionCode(for: number) else { return [] }
        return Locale.availableIdentifiers.compactMap { identifier in
            let locale = Locale(identifier: identifier)
            return locale.regionCode == country ? locale.languageCode : nil
        }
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
