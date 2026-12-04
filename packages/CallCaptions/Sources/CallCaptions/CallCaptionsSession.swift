import Foundation
import Localization
import LiveCaptions
import OnDeviceSpeech
import Postbox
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

    public var isEnabled: Bool {
        if case .off = self.status {
            return false
        }
        return true
    }

    public var statusText: String? {
        switch self.status {
        case .off, .active:
            return nil
        case let .downloading(progress):
            return L.callCaptions.sessionDownloading("\(Int((progress * 100).rounded(.down)))%")
        case .preparing:
            return L.callCaptions.sessionPreparing
        case .unavailable:
            return L.callCaptions.sessionUnavailable
        case .failed:
            return L.callCaptions.sessionFailed
        }
    }
}

public final class CallCaptionsSession {
    public typealias AudioHandler = (_ ssrc: UInt32, _ sampleRate: Int, _ samples: Data) -> Void

    private let account: Account
    private let peerId: PeerId?
    private let service = CallCaptionsService()
    private let presentation: CallCaptionsEngine.Configuration.Presentation
    private let setAudioHandler: (AudioHandler?) -> Void
    private let statePromise = ValuePromise<CallCaptionsState>(CallCaptionsState(status: .off), ignoreRepeated: true)
    private var stateValue = CallCaptionsState(status: .off) {
        didSet {
            self.statePromise.set(self.stateValue)
        }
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

    public var state: Signal<CallCaptionsState, NoError> {
        return self.statePromise.get()
    }

    public var isEnabled: Bool {
        return self.stateValue.isEnabled
    }

    private var modelSnapshot: SpeechSettingsSnapshot?

    public var languages: [String] {
        #if DEBUG
        if CallCaptionsSession.debugModelDirectory != nil {
            return ["en", "ru", "uk"]
        }
        #endif
        return self.modelSnapshot?.languages.map(\.language) ?? []
    }

    var packLanguages: [[String]] {
        #if DEBUG
        if CallCaptionsSession.debugModelDirectory != nil {
            return [["en", "ru", "uk"]]
        }
        #endif
        return self.modelSnapshot?.languages.map(\.modelLanguages) ?? []
    }

    public var isAvailable: Signal<Bool, NoError> {
        guard #available(macOS 10.15, *), CallCaptionsService.isAvailable else {
            return .single(false)
        }
        #if DEBUG
        if CallCaptionsSession.debugModelDirectory != nil {
            return .single(true)
        }
        #endif
        return SpeechModels.shared.settings(account: self.account)
        |> deliverOnMainQueue
        |> map { [weak self] snapshot -> Bool in
            self?.modelSnapshot = snapshot
            return snapshot.available
        }
        |> distinctUntilChanged
    }

    #if DEBUG
    static var debugModelDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["TG_CALL_CAPTIONS_MODELS"] ?? UserDefaults.standard.string(forKey: "debug.callCaptionsModels"), !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }
    #endif

    public init(account: Account, peerId: PeerId? = nil, presentation: CallCaptionsEngine.Configuration.Presentation = .history, setAudioHandler: @escaping (AudioHandler?) -> Void) {
        self.account = account
        self.peerId = peerId
        self.presentation = presentation
        self.setAudioHandler = setAudioHandler
    }

    deinit {
        self.modelDisposable.dispose()
        self.preparationDisposable.dispose()
        self.progressDisposable.dispose()
        self.loadDisposable.dispose()
        let engine = self.engine
        let timer = self.timer
        let acquired = self.acquired
        let service = self.service
        let setAudioHandler = self.setAudioHandler
        let installedHandler = self.installedHandler
        let cleanup = {
            timer?.cancel()
            if installedHandler {
                setAudioHandler(nil)
            }
            if let engine {
                engine.queue.async {
                    engine.close()
                }
            }
            if acquired {
                service.release()
            }
        }
        if Thread.isMainThread {
            cleanup()
        } else {
            Queue.mainQueue().async(cleanup)
        }
    }

    public func toggle() {
        let enabled = !self.isEnabled
        CallCaptionsSettings.isEnabled = enabled
        self.setEnabled(enabled)
    }

    public func restoreSaved() {
        if CallCaptionsSettings.isEnabled, CallCaptionsService.isAvailable, !self.isEnabled {
            self.setEnabled(true)
        }
    }

    public func setEnabled(_ enabled: Bool) {
        assert(Queue.mainQueue().isCurrent())
        guard enabled != self.isEnabled else {
            return
        }
        if enabled {
            self.start()
        } else {
            self.stop()
            self.stateValue = CallCaptionsState(status: .off)
        }
    }

    public func setSuspended(_ suspended: Bool) {
        assert(Queue.mainQueue().isCurrent())
        guard self.suspended != suspended else {
            return
        }
        self.suspended = suspended
        guard self.isEnabled else {
            return
        }
        if suspended {
            let language = self.stateValue.language
            self.stopWork()
            self.stateValue = CallCaptionsState(status: .preparing, language: language)
        } else {
            self.start()
        }
    }

    public func setLanguage(_ language: String?) {
        assert(Queue.mainQueue().isCurrent())
        CallCaptionsSettings.language = language
        if self.isEnabled {
            self.stop()
            self.start()
        } else {
            CallCaptionsSettings.isEnabled = true
            self.setEnabled(true)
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
            if let (language, stream, _) = CallCaptionsSettings.choice(packLanguages: packs, selected: CallCaptionsSettings.language, appLanguage: appCurrentLanguage.languageCode, systemLanguages: Locale.preferredLanguages) {
                self.stateValue = CallCaptionsState(status: .preparing, language: language)
                let lease = self.service.acquire(recognizer: directory.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: directory.appendingPathComponent("silero_vad.onnx"))
                self.run(lease, languages: stream, language: language)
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
            self.stop()
            self.stateValue = CallCaptionsState(status: .unavailable)
        }
    }

    @available(macOS 10.15, *)
    private func beginSharedPreparation(_ store: SpeechModels) {
        guard !self.suspended else { return }
        let token = UUID()
        self.preparationToken = token
        self.prepareSharedModel(store, token: token)
    }

    @available(macOS 10.15, *)
    private func prepareSharedModel(_ store: SpeechModels, token: UUID) {
        let account = self.account
        let peerId = self.peerId
        let selected = CallCaptionsSettings.language.flatMap(store.callCaptionRoute(language:))
        if selected == nil, self.presentation == .latestBySpeaker {
            self.prepareRoutedEngine(store: store)
        }
        guard self.preparationToken == token else { return }
        let task = Task { @MainActor [weak self] in
            let route: SpeechRoute?
            if let selected {
                route = selected
            } else {
                route = await store.startingRoute(account: account, peerId: peerId)
            }
            guard !Task.isCancelled, self?.preparationToken == token else { return }
            guard let route, let language = route.languages.first else {
                self?.stopWork()
                self?.stateValue = CallCaptionsState(status: .unavailable)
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
            guard let files else {
                self.stopWork()
                self.stateValue = CallCaptionsState(status: .failed, language: language)
                return
            }
            let routing = selected == nil && self.presentation == .latestBySpeaker ? route : nil
            self.run(self.service.acquire(files: files), languages: route.languages, language: language, route: routing)
        }
        self.preparationDisposable.set(ActionDisposable { task.cancel() })
    }

    @available(macOS 10.15, *)
    private func prepareRoutedEngine(store: SpeechModels) {
        let token = UUID()
        self.engineToken = token
        let engine = CallCaptionsRoutedEngine(store: store, autoDetect: store.autoDetect, ownLanguage: store.lastDictationLanguage,
                                              update: self.captionPublisher(token: token), failure: { [weak self] in
            Queue.mainQueue().async {
                guard let self, self.engineToken == token else { return }
                let language = self.stateValue.language
                self.stopWork()
                self.stateValue = CallCaptionsState(status: .failed, language: language)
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
        self.setAudioHandler { speaker, rate, samples in
            engine.receive(speaker: speaker, sampleRate: rate, samples: samples)
        }
        guard self.engine === engine, self.installedHandler else { return }
        let timer = DispatchSource.makeTimerSource(queue: engine.queue)
        timer.schedule(deadline: .now() + engine.tickInterval, repeating: engine.tickInterval,
                       leeway: .milliseconds(engine.tickInterval < 0.1 ? 10 : 100))
        timer.setEventHandler { engine.tick() }
        timer.resume()
        self.timer = timer
    }

    private func run(_ lease: (LiveCaptionsClient?, Signal<CallCaptionsService.LoadState, NoError>), languages: [String], language: String, route: SpeechRoute? = nil) {
        let (client, load) = lease
        self.acquired = true
        guard let client else {
            self.stopWork()
            self.stateValue = CallCaptionsState(status: .failed, language: language)
            return
        }
        var configuration = CallCaptionsEngine.Configuration()
        configuration.presentation = self.presentation
        if self.presentation == .latestBySpeaker {
            configuration.maximumLines = 2
            configuration.maximumLineLength = 180
            configuration.openLineLifetime = configuration.finalLineLifetime
        } else {
            configuration.maximumLineLength = 160
        }
        let engine: any CallCaptionsAudioEngine
        if route != nil {
            guard let prepared = self.engine else {
                self.stopWork()
                self.stateValue = CallCaptionsState(status: .failed, language: language)
                return
            }
            engine = prepared
        } else {
            let token = UUID()
            self.engineToken = token
            let publish = self.captionPublisher(token: token)
            engine = CallCaptionsEngine(provider: client, languages: languages, configuration: configuration, update: { lines in
                publish(lines.map { CallCaptionsState.Line(id: $0.id, speaker: $0.speaker, text: $0.text, isFinal: $0.isFinal) })
            })
        }
        self.engine = engine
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
                if #available(macOS 10.15, *), let route, let routed = engine as? CallCaptionsRoutedEngine {
                    routed.installStarting(client: client, route: route)
                }
                self.installInput(for: engine)
            case let .failed(reason):
                Logger.shared.log("CallCaptions", "loading failed: \(reason)")
                self.stopWork()
                self.stateValue = CallCaptionsState(status: .failed, language: language)
            }
        }))
    }

    private func stop() {
        self.catalogToken = nil
        self.modelDisposable.set(nil)
        self.stopWork()
    }

    private func stopWork() {
        self.preparationToken = nil
        self.preparationDisposable.set(nil)
        self.progressDisposable.set(nil)
        self.loadDisposable.set(nil)
        if self.installedHandler {
            self.installedHandler = false
            self.setAudioHandler(nil)
        }
        self.timer?.cancel()
        self.timer = nil
        self.engineToken = nil
        if let engine = self.engine {
            self.engine = nil
            engine.queue.async {
                engine.close()
            }
        }
        if self.acquired {
            self.acquired = false
            self.service.release()
        }
    }
}
