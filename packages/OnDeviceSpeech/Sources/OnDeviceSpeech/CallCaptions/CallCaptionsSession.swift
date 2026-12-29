import Foundation
import Localization
import LiveCaptions
import PlatformServices
import SwiftSignalKit
import TelegramCore

public struct CallCaptionsState: Equatable {
    public enum Status: Equatable {
        case off
        case downloading(Double)
        case preparing
        case active
        case unavailable
        case failed
    }

    public struct Line: Equatable {
        public let id: Int64
        public let speaker: UInt32
        public let text: String
        public let isFinal: Bool

        public init(id: Int64, speaker: UInt32, text: String, isFinal: Bool) {
            self.id = id
            self.speaker = speaker
            self.text = text
            self.isFinal = isFinal
        }
    }

    public var status: Status
    public var language: String?
    public var lines: [Line]

    public init(status: Status, language: String? = nil, lines: [Line] = []) {
        self.status = status
        self.language = language
        self.lines = lines
    }

    public var isEnabled: Bool { status != .off }
}

final class CaptionLanguages {
    struct Entry: Codable, Equatable {
        let peer: Int64
        let language: String
    }

    struct History: Codable, Equatable { let entries: [Entry] }
    private let key = applicationSpecificPreferencesKey(1103)
    private let engine: TelegramEngine
    private let languages = Atomic<[Int64: String]>(value: [:])
    private let subscription = MetaDisposable()
    let speakers = Atomic<[UInt32: EnginePeer.Id]?>(value: nil)
    private let peer: EnginePeer.Id?

    init(account: Account, peer: EnginePeer.Id?) {
        self.peer = peer
        engine = TelegramEngine(account: account)
        let item = TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key)
        subscription.set(engine.data.subscribe(item).start(next: { [languages] value in
            let entries = value?.get(History.self)?.entries ?? []
            _ = languages.swap(Dictionary(entries.map { ($0.peer, $0.language) }, uniquingKeysWith: { _, last in last }))
        }))
    }

    deinit { subscription.dispose() }

    private func id(_ source: UInt32) -> Int64? {
        speakers.with { mapping in
            if let mapping { return mapping[source]?.toInt64() }
            return peer?.toInt64()
        }
    }

    func language(_ source: UInt32) -> String? {
        id(source).flatMap { peer in languages.with { $0[peer] } }
    }

    func remember(_ language: String, source: UInt32) {
        guard let peer = id(source), languages.with({ $0[peer] }) != language else { return }
        _ = engine.preferences.update(id: key) { previous in
            let entries = (previous?.get(History.self)?.entries ?? []).filter { $0.peer != peer }
            return EnginePreferencesEntry(History(entries: Array(entries.suffix(499)) + [Entry(peer: peer, language: language)]))
        }.start()
    }
}

public final class CallCaptionsSession {
    private let languages: CaptionLanguages

    public func setSpeakers(_ speakers: [UInt32: EnginePeer.Id]) {
        _ = languages.speakers.swap(speakers)
    }

    public typealias AudioHandler = (_ ssrc: UInt32, _ sampleRate: Int, _ samples: Data) -> Void

    private let service = CallCaptionsService()
    private let setAudioHandler: (AudioHandler?) -> Void
    private let statePromise = ValuePromise<CallCaptionsState>(CallCaptionsState(status: .off), ignoreRepeated: true)
    private var stateValue = CallCaptionsState(status: .off) {
        didSet { statePromise.set(stateValue) }
    }
    private let modelDisposable = MetaDisposable()
    private let preparationDisposable = MetaDisposable()
    private let progressDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable()
    private var engine: (any CallCaptionsAudioEngine)?
    private var engineToken: UUID?
    private var catalogToken: UUID?
    private var catalogAvailability = CallCaptionsCatalogAvailability.waiting
    private var preparationToken: UUID?
    private var timer: DispatchSourceTimer?
    private var acquired = false
    private var installedHandler = false
    private var suspended = false

    public var state: Signal<CallCaptionsState, NoError> { statePromise.get() }
    public var isEnabled: Bool { stateValue.isEnabled }

    public var isAvailable: Signal<Bool, NoError> {
        guard #available(macOS 10.15, *), CallCaptionsService.isAvailable else {
            return .single(false)
        }
        #if DEBUG
        if CallCaptionsSession.debugModelDirectory != nil {
            return .single(true)
        }
        #endif
        return SpeechModels.shared.availability |> deliverOnMainQueue
    }

    #if DEBUG
    static var debugModelDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["TG_CALL_CAPTIONS_MODELS"] ?? UserDefaults.standard.string(forKey: "debug.callCaptionsModels"), !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }
    #endif

    public init(account: Account, peerId: EnginePeer.Id? = nil, setAudioHandler: @escaping (AudioHandler?) -> Void) {
        self.languages = CaptionLanguages(account: account, peer: peerId)
        self.setAudioHandler = setAudioHandler
    }

    deinit {
        self.modelDisposable.dispose()
        self.preparationDisposable.dispose()
        self.progressDisposable.dispose()
        self.loadDisposable.dispose()
        releaseResources()
    }

    private func releaseResources() {
        let cleanup = { [timer, engine, installedHandler, setAudioHandler, acquired, service] in
            timer?.cancel()
            if installedHandler { setAudioHandler(nil) }
            if let engine { engine.queue.async { engine.close() } }
            if acquired { service.release() }
        }
        installedHandler = false
        acquired = false
        engine = nil
        engineToken = nil
        timer = nil
        if Thread.isMainThread { cleanup() } else { Queue.mainQueue().async(cleanup) }
    }

    public func restoreSaved() {
        if CallCaptionsSettings.isEnabled, CallCaptionsService.isAvailable, !self.isEnabled {
            self.setEnabled(true)
        }
    }

    public func setEnabled(_ enabled: Bool, remember: Bool = false) {
        assert(Queue.mainQueue().isCurrent())
        if remember { CallCaptionsSettings.isEnabled = enabled }
        guard enabled != isEnabled else { return }
        if enabled { self.start() } else { self.stop(.off) }
    }

    public func setSuspended(_ suspended: Bool) {
        assert(Queue.mainQueue().isCurrent())
        guard self.suspended != suspended else { return }
        self.suspended = suspended
        guard isEnabled else { return }
        if suspended {
            self.stopWork(.preparing, language: self.stateValue.language)
        } else {
            self.start()
        }
    }

    private func start() {
        guard #available(macOS 10.15, *), CallCaptionsService.isAvailable else {
            self.stateValue = CallCaptionsState(status: .unavailable)
            return
        }
        self.stateValue = CallCaptionsState(status: .preparing, language: self.stateValue.language)
        #if DEBUG
        if let directory = CallCaptionsSession.debugModelDirectory {
            guard !self.suspended else { return }
            let packs = [["en", "ru", "uk"]]
            if let (language, stream, _) = CallCaptionsSettings.choice(packLanguages: packs, selected: CallCaptionsSettings.language, appLanguage: appCurrentLanguage.languageCode, systemLanguages: SystemLanguage.preferredLanguages) {
                self.stateValue = CallCaptionsState(status: .preparing, language: language)
                let lease = self.service.acquire(recognizer: directory.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: directory.appendingPathComponent("silero_vad.onnx"))
                self.prepareRoutedEngine(store: .shared, autoDetect: false)
                self.run(lease, route: SpeechRoute(key: "debug", candidates: [], languages: stream, variants: [:]), language: language)
            }
            return
        }
        #endif
        let store = SpeechModels.shared
        if self.catalogToken != nil {
            if self.catalogAvailability == .available { self.beginSharedPreparation(store) }
            return
        }
        let token = UUID()
        self.catalogToken = token
        self.catalogAvailability = .waiting
        self.modelDisposable.set((store.availability |> deliverOnMainQueue).start(next: { [weak self] available in
            guard let self, self.catalogToken == token else { return }
            switch self.catalogAvailability.receive(available) {
            case .ready:
                self.beginSharedPreparation(store)
            case .lost:
                self.setEnabled(false)
            case nil:
                break
            }
        }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            guard let self, self.catalogToken == token, self.catalogAvailability.timeOut() else { return }
            self.stop(.unavailable)
        }
    }

    @available(macOS 10.15, *)
    private func beginSharedPreparation(_ store: SpeechModels) {
        guard !self.suspended else { return }
        let token = UUID()
        self.preparationToken = token
        let selected = CallCaptionsSettings.language.flatMap(store.callCaptionRoute(language:))
        self.prepareRoutedEngine(store: store, autoDetect: selected == nil && store.autoDetect)
        guard self.preparationToken == token else { return }
        let task = Task { @MainActor [weak self] in
            let route = selected ?? store.startingCaptions()
            guard !Task.isCancelled, self?.preparationToken == token else { return }
            guard let route, let language = route.languages.first else {
                self?.stopWork(.unavailable)
                return
            }
            self?.stateValue = CallCaptionsState(status: .preparing, language: language)
            guard !Task.isCancelled, self?.preparationToken == token else { return }
            self?.progressDisposable.set((store.callCaptionDownloadProgress(for: route) |> deliverOnMainQueue).start(next: { [weak self] progress in
                guard let self, self.preparationToken == token else { return }
                let status = progress.map(CallCaptionsState.Status.downloading) ?? .preparing
                self.stateValue = CallCaptionsState(status: status, language: language)
            }))
            let files = await store.callCaptionFiles(for: route)
            guard let self, !Task.isCancelled, self.preparationToken == token else { return }
            self.progressDisposable.set(nil)
            self.preparationToken = nil
            guard let files else { return self.stopWork(.failed, language: language) }
            self.run(self.service.acquire(files: files), route: route, language: language)
        }
        self.preparationDisposable.set(ActionDisposable { task.cancel() })
    }

    @available(macOS 10.15, *)
    private func prepareRoutedEngine(store: SpeechModels, autoDetect: Bool) {
        let token = UUID()
        self.engineToken = token
        let engine = CallCaptionsRoutedEngine(store: store, autoDetect: autoDetect, ownLanguage: store.lastDictationLanguage, languages: languages,
                                              update: self.captionPublisher(token: token), failure: { [weak self] in
            Queue.mainQueue().async {
                guard let self, self.engineToken == token else { return }
                self.stopWork(.failed, language: self.stateValue.language)
            }
        })
        self.engine = engine
        self.installInput(for: engine)
    }

    private func captionPublisher(token: UUID) -> ([CallCaptionsState.Line]) -> Void {
        { [weak self] lines in
            Queue.mainQueue().async {
                guard let self, self.engineToken == token, case .active = self.stateValue.status else { return }
                self.stateValue.lines = lines
            }
        }
    }

    private func installInput(for engine: any CallCaptionsAudioEngine) {
        guard !self.installedHandler else { return }
        self.installedHandler = true
        setAudioHandler(engine.receive)
        guard self.engine === engine, self.installedHandler else { return }
        let timer = DispatchSource.makeTimerSource(queue: engine.queue)
        timer.schedule(deadline: .now() + engine.tickInterval, repeating: engine.tickInterval, leeway: .milliseconds(10))
        timer.setEventHandler { engine.tick() }
        timer.resume()
        self.timer = timer
    }

    private func run(_ lease: (LiveCaptionsClient?, Signal<CallCaptionsService.LoadState, NoError>), route: SpeechRoute, language: String) {
        let (client, load) = lease
        self.acquired = true
        guard let client, let engine = self.engine else { return self.stopWork(.failed, language: language) }
        self.loadDisposable.set((load |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.engine === engine else {
                return
            }
            switch state {
            case .loading:
                break
            case .ready:
                self.stateValue = CallCaptionsState(status: .active, language: language)
                guard self.engine === engine else { return }
                engine.installStarting(client: client, route: route)
            case let .failed(reason):
                Logger.shared.log("CallCaptions", "loading failed: \(reason)")
                self.stopWork(.failed, language: language)
            }
        }))
    }

    private func stop(_ status: CallCaptionsState.Status) {
        self.catalogToken = nil
        self.modelDisposable.set(nil)
        self.stopWork(status)
    }

    private func stopWork(_ status: CallCaptionsState.Status, language: String? = nil) {
        self.preparationToken = nil
        self.preparationDisposable.set(nil)
        self.progressDisposable.set(nil)
        self.loadDisposable.set(nil)
        releaseResources()
        stateValue = CallCaptionsState(status: status, language: language)
    }
}
