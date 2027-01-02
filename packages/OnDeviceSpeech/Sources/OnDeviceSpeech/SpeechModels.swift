import Foundation
@_exported import SpeechRoutingCore
import ApiCredentials
import PlatformServices
@preconcurrency import SwiftSignalKit
import TelegramCore
import InAppSettings
import Localization
import PhoneNumbers
import SpeechNative
import TelegramRust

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

struct SpeechModelEntry: Codable {
    let document: TelegramMediaFile
    let languages: [String]
    let version: Int32
    var listing: [String]? = nil
    var codes: [String]? = nil

    var listedLanguages: [String] { listing ?? languages }

    var key: String { languages.joined(separator: ",") }
    var id: Int64 { document.fileId.id }
}

struct SpeechCatalog: Codable {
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

private enum SpeechAsset: Sendable {
    case recognizer(SpeechRecognizer)
    case languageID(SpeechLanguageModel)
    case vad
}

private enum SpeechModelKeys {
    static let lid = "tinylid"
    static let vad = "silero-vad"
}

public final class SpeechModels: @unchecked Sendable {
    public static let shared = SpeechModels(directory: storageDirectory(profile: ApiEnvironment.isolatedTestProfile))

    static func storageDirectory(profile: String?) -> URL {
        let support = ApiEnvironment.ownFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
    private let fetching = MetaDisposable()
    private let fileManager = FileManager.default
    private let directory: URL
    private let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    let libraryVersion = tinyasr_version()
    private var account: Account?
    private var entries: [String: SpeechModelEntry] = [:]
    private var installed: [String: Int64] = [:]
    private var preferences: SpeechPreferences
    private var rules: UInt64 = 0
    private var available = false
    private var kept: [String: SpeechAsset] = [:]
    private var waiters: [UInt64: (SpeechAsset?) -> Void] = [:]
    private let lastWaiter = Atomic<UInt64>(value: 0)
    private var answered: [SpeechModelEntry]?
    private var fetched: EngineMediaResource.ResourceData?
    private var arrived: SpeechAsset?
    private var stage: URL?
    private var monitor: PlatformObservation?
    private var revisionValue = 0

    init(directory: URL) {
        self.directory = directory
        preferences = Self.read(SpeechPreferences.self, from: directory.appendingPathComponent("preferences.json")) ?? SpeechPreferences()
        installed = Self.read([String: Int64].self, from: directory.appendingPathComponent("installed.json")) ?? [:]
        let catalog = Self.read(SpeechCatalog.self, from: directory.appendingPathComponent("catalog.json")).flatMap { $0.version == libraryVersion ? $0 : nil }
        let requested = Self.read(Date.self, from: directory.appendingPathComponent("last-request.json")).map { min($0, Date()) }
        let listing = catalog?.entries ?? []
        entries = Self.index(listing)
        var input: [UInt8] = [libraryVersion > 0 ? 1 : 0]
        Self.append(listing, to: &input)
        input.append(littleEndian: (catalog?.lastSuccess.timeIntervalSinceReferenceDate ?? .nan).bitPattern)
        input.append(catalog?.appBuild == appBuild ? 1 : 0)
        input.append(littleEndian: (requested?.timeIntervalSinceReferenceDate ?? .nan).bitPattern)
        input.append(listing.contains { Self.isRecognizer($0.key) && $0.codes == nil } ? 1 : 0)
        rules = telegram_speech_routing_open(2, input, input.count).object ?? 0
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let paths = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let retained = Set(installed.map { key, id in "\(key)-\(id).model" })
            for path in paths where path.pathExtension == "stage" ||
                (path.pathExtension == "model" && !retained.contains(path.lastPathComponent)) {
                try? fileManager.removeItem(at: path)
            }
        }
    }

    deinit { _ = loom_bridge_free(rules) }

    public func bind(accounts: Signal<Account?, NoError>) {
        guard #available(macOS 10.15, *) else { return }
        queue.async { [self] in
            guard self.monitor == nil else { return }
            self.monitor = Platform.current.network.observePath(on: self.queue) { [weak self] path in
                guard let self = self else { return }
                self.tell(1) { $0 += [path.isConnected ? 1 : 0, path.isMetered ? 0 : 1] }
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
    public var hasCaptionLanguageModel: Bool { queue.sync { kept[SpeechModelKeys.lid] != nil || installedURL(SpeechModelKeys.lid) != nil } }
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
        queue.async { self.tell(8) }
    }

    public func setSelection(autoDetect: Bool, languages: [String]) {
        queue.async {
            let wasDetectingAutomatically = self.preferences.detectsAutomatically
            self.preferences.autoDetect = autoDetect
            self.preferences.languages = Self.unique(languages)
            self.savePreferences()
            self.tell(3) { $0.append(wasDetectingAutomatically ? 1 : 0) }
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
        queue.async { self.tell(4) { $0.append(counted: language.utf8) } }
    }

    public func pause(language: String) {
        queue.async { self.tell(5) { $0.append(counted: language.utf8) } }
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
        queue.async { self.tell(6) }
    }

    @available(macOS 10.15, *)
    public func startingRoute(account: Account, peerId: EnginePeer.Id?, preferRemembered: Bool = false, allowFallback: Bool = false) async -> SpeechRoute? {
        guard isAvailable else { return nil }
        if !autoDetect {
            return queue.sync { routing.starting(candidates: preferences.languages, fallback: allowFallback) }
        }
        async let chat = first(Self.chatLanguages(account, peerId), fallback: [], seconds: 1.5)
        async let peer = first(TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)), fallback: nil, seconds: 1.5)
        let keyboards: [String] = await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume(returning: Platform.current.input.typingLanguages) }
        }
        let hints = await chat
        let phoneLanguages = Self.phoneLanguages(await peer)
        return queue.sync {
            guard available else { return nil }
            if !preferences.detectsAutomatically {
                return routing.starting(candidates: preferences.languages, fallback: allowFallback)
            }
            let remembered = preferRemembered ? preferences.remembered.map { [$0] } ?? [] : []
            return routing.starting(
                candidates: remembered + hints + [appCurrentLanguage.primaryLanguage.languageCode] + keyboards + SystemLanguage.preferredLanguages + phoneLanguages,
                fallback: true
            )
        }
    }

    @available(macOS 10.15, *)
    @MainActor func startingCaptions() -> SpeechRoute? {
        let languages = Platform.current.input.typingLanguages + [appCurrentLanguage.primaryLanguage.languageCode] + SystemLanguage.preferredLanguages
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
    public func callCaptionFiles(for key: String, explicit: Bool = true) async -> SpeechModelFiles? {
        guard !Task.isCancelled else { return nil }
        if let files = queue.sync(execute: { callCaptionFiles(key: key) }) {
            return files
        }
        guard await asset(key, explicit: explicit, wait: true, seconds: 300) != nil,
              !Task.isCancelled else { return nil }
        return queue.sync { callCaptionFiles(key: key) }
    }

    public func callCaptionDownloadProgress(for route: SpeechRoute) -> Signal<Double?, NoError> {
        return combineLatest(changes, preparationRevision.get())
        |> map { _ in
            self.queue.sync {
                var shown = self.shown(captionsIn: route.key)
                return shown.f64()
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
            kept[route.key] != nil || (installedURL(route.key) != nil && installedURL(SpeechModelKeys.vad) != nil)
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

    var captionRouting: SpeechRouting? { queue.sync { available ? routing : nil } }

    private var routing: SpeechRouting {
        let languages = entries.filter { Self.isRecognizer($0.key) }.mapValues(\.languages)
        let keys = installed.keys.filter { installedURL($0) != nil }
        return SpeechRouting(groups: languages, installed: Set(keys), variants: preferences.variants)
    }

    private func setAccount(_ account: Account?) {
        guard self.account !== account else { return }
        self.account = account
        preferenceDisposable.set(nil)
        if let account, preferences.migrateLegacyVoiceOverrides(preferenceKey: Self.preferenceKey(account)) {
            savePreferences()
        }
        tell(0) { $0.append(account == nil ? 0 : 1) }
        guard let account else { return }
        preferenceDisposable.set(automaticDownloadSettings(engine: TelegramEngine(account: account)).start(next: { [weak self, weak account] settings in
            self?.queue.async { [weak self, weak account] in
                guard let self, let account, self.account === account else { return }
                self.tell(2) { $0.append(settings.automaticDownload ? 1 : 0) }
            }
        }))
    }

    private func scheduleRefresh() {
        queue.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self = self else { return }
            self.tell(7)
            self.scheduleRefresh()
        }
    }

    private func input(looking: Bool) -> [UInt8] {
        var input: [UInt8] = []
        input.append(littleEndian: rules)
        input.append(looking ? 1 : 0)
        guard looking else { return input }
        input.append(littleEndian: ProcessInfo.processInfo.systemUptime.bitPattern)
        input.append(littleEndian: Date().timeIntervalSinceReferenceDate.bitPattern)
        input.append(littleEndian: UInt32(installed.count))
        for (key, id) in installed {
            input.append(counted: key.utf8)
            input.append(littleEndian: id)
            input.append(installedURL(key) == nil ? 0 : 1)
        }
        Self.append([appCurrentLanguage.primaryLanguage.languageCode] + SystemLanguage.preferredLanguages, to: &input)
        Self.append(preferences.languages, to: &input)
        return input + [preferences.detectsAutomatically, preferences.storesOnDeviceTranscription, preferences.autoInstallPaused].map { $0 ? 1 : 0 }
    }

    private func shown(captionsIn key: String = "") -> TelegramRustReader {
        var input = input(looking: key.isEmpty)
        input.append(counted: key.utf8)
        return TelegramRustReader(telegram_speech_routing_codes(6, input, input.count).bytes ?? [])
    }

    private func tell(_ event: UInt8, looking: Bool = true, _ details: (inout [UInt8]) -> Void = { _ in }) {
        var input = input(looking: looking)
        input.append(event)
        details(&input)
        var orders = TelegramRustReader(telegram_speech_routing_codes(5, input, input.count).bytes ?? [])
        guard let isAvailable = orders.u8() else {
            available = false
            return waiters.keys.forEach { waiters.removeValue(forKey: $0)?(nil) }
        }
        available = isAvailable != 0
        while let order = orders.u8(), let id = orders.u64(), let key = orders.string() { follow(order, id, key) }
    }

    private func tell(_ event: UInt8, _ id: UInt64, _ isDone: Bool) {
        tell(event) {
            $0.append(littleEndian: id)
            $0.append(isDone ? 1 : 0)
        }
    }

    private func follow(_ order: UInt8, _ id: UInt64, _ key: String) {
        switch order {
        case 0: publish()
        case 1: publishPreparationProgress()
        case 2: adopt()
        case 3: request.set(nil)
        case 4: fetching.set(nil)
        case 5: remove(Array(installed.keys))
        case 6, 7:
            preferences.autoInstallPaused = order == 7
            savePreferences()
        case 8: refresh(as: id)
        case 9: waiters.removeValue(forKey: id)?(kept[key])
        case 10: fetch(key, as: id)
        case 11: unpack(key, as: id)
        case 12:
            let isStored = entries[key].map(install) ?? false
            tell(17, id, isStored)
        case 13: read(key, as: id)
        case 14: kept[key] = arrived
        case 15: kept[key] = nil
        default: remove([key])
        }
    }

    private func refresh(as id: UInt64) {
        guard let account else { return }
        try? write(Date(), name: "last-request.json")
        let models: Signal<[TelegramEngine.Messages.TranscriptionModel]??, NoError> = TelegramEngine(account: account).messages.getTranscriptionModels(version: Int32(clamping: libraryVersion))
            |> map { .some(.some($0)) }
            |> `catch` { _ in .single(.some(nil)) }
            |> timeout(30, queue: signalQueue, alternate: .single(nil))
        request.set(models.start(next: { [weak self] answer in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.answered = answer.flatMap { $0 }?.compactMap { entry in
                    let codes = Self.unique(entry.languages)
                    if codes == [SpeechModelKeys.lid] || codes == [SpeechModelKeys.vad] {
                        return SpeechModelEntry(document: entry.document, languages: codes, version: entry.version)
                    }
                    guard !codes.contains(SpeechModelKeys.vad), let listed = SpeechLanguageCodes.labels(codes) else { return nil }
                    return SpeechModelEntry(document: entry.document, languages: listed.sorted(), version: entry.version, listing: listed, codes: codes)
                }
                self.tell(answer == nil ? 11 : self.answered == nil ? 10 : 9) { input in
                    input.append(littleEndian: id)
                    self.answered.map { Self.append($0, to: &input) }
                }
                self.answered = nil
            }
        }))
    }

    private func adopt() {
        entries = Self.index(answered ?? [])
        guard let answered else { return }
        try? write(SpeechCatalog(version: libraryVersion, appBuild: appBuild, lastSuccess: Date(), entries: answered), name: "catalog.json")
    }

    private func fetch(_ key: String, as id: UInt64) {
        guard let account, let document = entries[key]?.document else { return }
        let resources = TelegramEngine(account: account).resources
        let resource = EngineMediaResource(document.resource)
        let reference = FileMediaReference.standalone(media: document).resourceReference(document.resource)
        let fetch: Signal<Bool, NoError> = resources.fetch(reference: reference, userLocation: .other, userContentType: .file)
        |> filter { _ in false }
        |> map { _ in true }
        |> then(.single(true))
        |> `catch` { _ in .single(false) }
        let downloaded = resources.data(resource: resource)
            |> filter { $0.isComplete }
            |> take(1)
        let contents = fetch |> mapToSignal { fetched -> Signal<EngineMediaResource.ResourceData?, NoError> in
            return fetched ? downloaded |> map { Optional($0) } : .single(nil)
        }
        |> timeout(300, queue: signalQueue, alternate: .single(nil))
        let subscriptions = DisposableSet()
        subscriptions.add(contents.start(next: { [weak self] resource in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.fetched = resource
                self.tell(15, id, resource != nil)
                self.fetched = nil
            }
        }))
        subscriptions.add(resources.data(resource: resource, incremental: true).start(next: { [weak self] data in
            self?.queue.async { [weak self] in
                self?.tell(14, looking: false) {
                    $0.append(littleEndian: id)
                    $0.append(littleEndian: data.availableSize)
                }
            }
        }))
        fetching.set(subscriptions)
    }

    private func unpack(_ key: String, as id: UInt64) {
        let stage = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("stage")
        let (resource, vadURL) = (fetched, installedURL(SpeechModelKeys.vad))
        files.async {
            let source = resource?.lease(fileName: "speech.model")
            let unpacked = source.map { SpeechModelFiles.unpack(URL(fileURLWithPath: $0.path), to: stage) } ?? false
            source?.release()
            let asset = unpacked ? Self.load(key, from: stage, vad: vadURL) : nil
            self.queue.async {
                (self.arrived, self.stage) = (asset, stage)
                self.tell(16, id, asset != nil)
                (self.arrived, self.stage) = (nil, nil)
                try? self.fileManager.removeItem(at: stage)
            }
        }
    }

    private func read(_ key: String, as id: UInt64) {
        let (path, vadURL) = (installedURL(key), installedURL(SpeechModelKeys.vad))
        files.async {
            let asset = path.flatMap { Self.load(key, from: $0, vad: vadURL) }
            self.queue.async {
                self.arrived = asset
                self.tell(18, id, asset != nil)
                self.arrived = nil
            }
        }
    }

    private static func load(_ key: String, from url: URL, vad: URL?) -> SpeechAsset? {
        switch key {
        case SpeechModelKeys.vad: return validateSpeechVAD(url) ? .vad : nil
        case SpeechModelKeys.lid: return SpeechLanguageModel(url: url).map(SpeechAsset.languageID)
        default: return vad.flatMap { SpeechRecognizer(model: url, vad: $0) }.map(SpeechAsset.recognizer)
        }
    }

    private func remove(_ keys: [String]) {
        let paths = keys.compactMap { key in installed.removeValue(forKey: key).map { modelURL(key, $0) } }
        try? write(installed, name: "installed.json")
        for path in paths { try? fileManager.removeItem(at: path) }
    }

    private func install(_ entry: SpeechModelEntry) -> Bool {
        guard let stage else { return false }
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
        let id = lastWaiter.modify { $0 + 1 }
        let cancelled = Atomic(value: false)
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard !cancelled.with({ $0 }) else { return continuation.resume(returning: nil) }
                    waiters[id] = { continuation.resume(returning: $0) }
                    tell(12, looking: kept[key] == nil) {
                        $0.append(littleEndian: id)
                        $0.append(counted: key.utf8)
                        $0 += [explicit ? 1 : 0, wait ? 1 : 0]
                    }
                    guard waiters[id] != nil else { return }
                    queue.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.leave(id) }
                }
            }
        }, onCancel: {
            _ = cancelled.swap(true)
            self.queue.async { self.leave(id) }
        })
    }

    private func leave(_ id: UInt64) {
        tell(13, looking: false) { $0.append(littleEndian: id) }
    }

    private func snapshot() -> SpeechSettingsSnapshot {
        return queue.sync {
            var shown = shown()
            let hasDownloads = shown.u8() == 1
            return SpeechSettingsSnapshot(available: available, autoDetect: preferences.detectsAutomatically,
                                   enabledLanguages: preferences.languages, variants: preferences.variants,
                                   liveText: preferences.liveText,
                                   localTranscriptionPremium: preferences.localTranscriptionPremium,
                                   localTranscriptionFree: preferences.localTranscriptionFree,
                                   languages: languageStatuses(&shown), hasDownloads: hasDownloads)
        }
    }

    private func languageStatuses(_ shown: inout TelegramRustReader) -> [SpeechLanguageStatus] {
        var statuses: [SpeechLanguageStatus] = []
        while let language = shown.string(), let key = shown.string(), let state = shown.u8(),
              let isDownloading = shown.u8(), let isGivenUp = shown.u8(), let progress = shown.f64(), let entry = entries[key] {
            let codes = SpeechLanguageCodes.ordered(language, in: entry.codes ?? entry.languages)
            let states: [SpeechModelState] = [.notDownloaded, .downloading(progress), .paused(progress), .downloaded, .updateAvailable]
            statuses.append(SpeechLanguageStatus(language: language, modelLanguages: entry.languages, bytes: entry.document.size ?? 0,
                                                 state: states[Int(state)], modelDownloading: isDownloading == 1, downloadGivenUp: isGivenUp == 1,
                                                 variants: codes.count > 1 ? codes : []))
        }
        return statuses
    }

    private func installedURL(_ key: String) -> URL? {
        guard let id = installed[key] else { return nil }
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

    private static func append(_ texts: [String], to input: inout [UInt8]) {
        input.append(littleEndian: UInt32(texts.count))
        for text in texts { input.append(counted: text.utf8) }
    }

    private static func append(_ entries: [SpeechModelEntry], to input: inout [UInt8]) {
        input.append(littleEndian: UInt32(entries.count))
        for entry in entries {
            input.append(counted: entry.key.utf8)
            input.append(littleEndian: entry.id)
            input.append(littleEndian: entry.version)
            input.append(littleEndian: entry.document.size ?? 0)
            append(entry.languages, to: &input)
            append(entry.listedLanguages, to: &input)
        }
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

    private static func chatLanguages(_ account: Account, _ peerId: EnginePeer.Id?) -> Signal<[String], NoError> {
        return TelegramEngine(account: account).messages.getTranscriptionLanguages(peerId: peerId)
    }

    private static func phoneLanguages(_ peer: EnginePeer?) -> [String] {
        guard case let .user(user) = peer, let phone = user.phone, let country = PhoneNumber(phone)?.regionCode else { return [] }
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
