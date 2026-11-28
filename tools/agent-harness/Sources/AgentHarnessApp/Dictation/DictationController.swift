import AppKit
import AVFoundation
import HarnessCore
import Speech
import Virtualization

final class DictationDesktopFocus: @unchecked Sendable {
    static let shared = DictationDesktopFocus()

    private let lock = NSLock()
    private var key = false

    var isKey: Bool {
        lock.withLock { key }
    }

    @MainActor
    func refresh() {
        let value = NSApp.isActive && NSApp.keyWindow?.firstResponder is VZVirtualMachineView
        lock.withLock { key = value }
    }
}

struct DictationSessionTrack {
    var pressedAt: UInt64?
    var releasedAt: UInt64?
    var engine: DictationEngineKind?
    var characters: Int?
    var language: String?
}

struct DictationLastSession {
    var outcome: String?
    var reason: String?
    var characters: Int?
    var language: String?
    var count = 0
}

final class DictationLink: @unchecked Sendable {
    let timers = DispatchQueue(label: "org.telegram.agent-harness.dictation.timers", qos: .userInitiated)
    private let cleaning = DispatchQueue(label: "org.telegram.agent-harness.dictation.cleaning", qos: .userInitiated)
    private var cleanUpPausedUntil: UInt64 = 0
    private var secured: Set<UInt64> = []
    let trust = DictationTrustFlag(AXIsProcessTrusted())
    private let lock = NSLock()
    private var settingsValue = DictationSettings()
    private var localeValue = Locale(identifier: DictationLocalePicker.fallbackIdentifier)
    private var localesValue: [String] = []
    private var tinyLanguagesValue: [String] = []
    private var recognizers: [UInt64: DictationRecognizer] = [:]
    private var targets: [UInt64: DictationPressTarget] = [:]
    private var latestTarget: DictationPressTarget?
    private var releasedAt: UInt64?
    private var stoppedValue = false
    private var microphoneWarmValue = false
    private var listenerValue: DictationShortcutListener?
    private var tracks: [UInt64: DictationSessionTrack] = [:]
    private var stableWords: [UInt64: DictationStableWords] = [:]
    private var publishedCapturing = false
    private var publishedJobs = 0
    private var publishedBusy = false
    private var captureValue = false
    private var lastValue = DictationLastSession()
    let diagnostics = DictationDiagnostics()
    var harness: Harness?
    var journal: Journal?
    var driver: DictationSessionDriver?

    var settings: DictationSettings {
        get { lock.withLock { settingsValue } }
        set { lock.withLock { settingsValue = newValue } }
    }

    var locale: Locale {
        get { lock.withLock { localeValue } }
        set { lock.withLock { localeValue = newValue } }
    }

    var locales: [String] {
        get { lock.withLock { localesValue } }
        set { lock.withLock { localesValue = newValue } }
    }

    var tinyLanguages: [String] {
        get { lock.withLock { tinyLanguagesValue } }
        set { lock.withLock { tinyLanguagesValue = newValue } }
    }

    var stopped: Bool {
        get { lock.withLock { stoppedValue } }
        set { lock.withLock { stoppedValue = newValue } }
    }

    var microphoneWarm: Bool {
        get { lock.withLock { microphoneWarmValue } }
        set { lock.withLock { microphoneWarmValue = newValue } }
    }

    var listener: DictationShortcutListener? {
        get { lock.withLock { listenerValue } }
        set { lock.withLock { listenerValue = newValue } }
    }

    var isCapturing: Bool {
        lock.withLock { captureValue }
    }

    var last: DictationLastSession {
        lock.withLock { lastValue }
    }

    var revision: UInt64 {
        listener?.tap.inputRevision ?? 0
    }

    func log(_ message: String) {
        journal?.log("dictation", message)
    }

    func log(diagnosticsOnly message: String) {
        if diagnostics.isOn {
            log(message)
        }
    }

    func setTarget(_ target: DictationPressTarget, for id: UInt64) {
        lock.withLock {
            targets[id] = target
            latestTarget = target
        }
    }

    func takeTarget(_ id: UInt64) -> DictationPressTarget? {
        lock.withLock { targets.removeValue(forKey: id) ?? latestTarget }
    }

    func peekTarget(_ id: UInt64) -> DictationPressTarget? {
        lock.withLock { targets[id] }
    }

    func dropTarget(_ id: UInt64) {
        lock.withLock { targets[id] = nil }
    }

    func firstTap(at: UInt64) -> DictationPressTarget? {
        lock.withLock {
            guard let releasedAt, DictationClock.saturating(at, since: releasedAt) < DictationGesture.doubleTapWindow else {
                return nil
            }
            return latestTarget
        }
    }

    func gesture(_ action: DictationGestureAction, at: UInt64) {
        guard let driver else { return }
        if action == .finish {
            lock.withLock { releasedAt = at }
        }
        driver.gesture(action, at: at)
        driver.queue.async { [weak self] in
            self?.noteSecureInput()
            self?.publishCapturing()
        }
    }

    func send(_ event: DictationSessionEvent) {
        guard let driver else { return }
        driver.send(event)
        driver.queue.async { [weak self] in
            self?.noteSecureInput()
            self?.publishCapturing()
        }
    }

    func observe() {
        guard let machine = driver?.machine else { return }
        if let capture = machine.capture {
            var track = tracks[capture.id] ?? DictationSessionTrack()
            track.pressedAt = capture.pressedAt
            track.engine = capture.engine
            track.releasedAt = capture.finishedAt ?? track.releasedAt
            tracks[capture.id] = track
        }
        for job in machine.jobs {
            var track = tracks[job.id] ?? DictationSessionTrack()
            track.engine = job.engine
            track.releasedAt = job.stoppedAt
            tracks[job.id] = track
        }
    }

    func publishCapturing() {
        guard let machine = driver?.machine else { return }
        let capturing = machine.isCapturing
        let busy = machine.capture != nil
        lock.withLock { captureValue = busy }
        let jobs = machine.jobs.count
        guard capturing != publishedCapturing || jobs != publishedJobs || busy != publishedBusy else { return }
        publishedCapturing = capturing
        publishedJobs = jobs
        publishedBusy = busy
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DictationController.shared.sessionChanged(capturing: capturing, jobs: jobs)
            }
        }
    }

    func makeRecognizer(_ kind: DictationEngineKind) -> DictationRecognizer? {
        observe()
        switch kind {
        case .speechTranscriber, .dictationTranscriber:
            if #available(macOS 26.0, *) {
                return racing(kind) { [weak self] in
                    let recognizer = AppleAnalyzerRecognizer(kind: kind)
                    recognizer.log = { line in self?.log(line) }
                    return recognizer
                }
            }
            return nil
        case .speechRecognizer:
            return racing(kind) { LegacySpeechRecognizer() }
        case .whisper:
            guard let harness else { return nil }
            let settings = settings
            let planned = locales.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
            let languages = WhisperVMRecognizer.languages(locale: locale.identifier(.bcp47), extra: planned + settings.whisperLanguages)
            return WhisperVMRecognizer(languages: languages) { audio, languages, timeout in
                harness.transcribe(audio, languages: languages, timeout: timeout)
            }
        case .tinyasr:
            guard let harness else { return nil }
            let languages = tinyLanguages
            return racing(kind) {
                TinyAsrRecognizer(languages: languages) { try harness.connectTinyAsr() }
            }
        }
    }

    func racing(_ kind: DictationEngineKind, make: () -> DictationRecognizer) -> DictationRecognizer {
        let ordered = DictationLanguageCandidates.ordered(locales, last: settings.lastDetectedLanguage)
        let identifiers = ordered.isEmpty ? [locale.identifier(.bcp47)] : ordered
        let recognizer = DictationMultiLocaleRecognizer(kind: kind, candidates: identifiers.map { (locale: Locale(identifier: $0), recognizer: make()) })
        recognizer.log = { [weak self] line in self?.log(line) }
        if let id = driver?.machine.capture?.id {
            lock.withLock { recognizers[id] = recognizer }
        }
        return recognizer
    }

    func detectedLanguage(_ id: UInt64) -> String? {
        lock.withLock { recognizers.removeValue(forKey: id) }?.detectedLanguage
    }

    func transcript(_ id: UInt64, _ update: DictationTranscriptUpdate) {
        if update.decided, let language = update.language, !DictationShownText.text(of: update).isEmpty {
            tracks[id, default: DictationSessionTrack()].language = language
        }
        var stable: String?
        if update.decided {
            var words = stableWords[id] ?? DictationStableWords()
            var live = update
            live.committed = words.typeable(committed: update.committed, volatile: update.volatile)
            stableWords[id] = words
            if DictationLiveTyping.enabled(settings: settings, update: live) {
                stable = live.committed
            }
        }
        if settings.typesAsYouSpeak, !settings.copyOnly {
            DictationPaster.shared.typeLive(session: id, heard: DictationShownText.text(of: update), stable: stable, target: peekTarget(id)) { [weak self] in
                !(self?.stopped ?? true)
            }
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DictationController.shared.transcript(id, update)
            }
        }
    }

    func openMicrophone(_ microphone: DictationMicrophone) {
        let settings = settings
        microphone.queue.async { [weak self] in
            do {
                try microphone.start(preferredUID: settings.microphone, avoidBluetooth: settings.avoidBluetoothMicrophone)
            } catch {
                self?.driver?.microphoneFailed((error as? HarnessFailure)?.localizedMessage ?? error.localizedDescription)
            }
        }
    }

    func insert(_ id: UInt64, _ text: String, paster: DictationPaster, done: @escaping (DictationInsertOutcome, UInt64) -> Void) {
        observe()
        tracks[id, default: DictationSessionTrack()].characters = text.count
        diagnostics.note(transcript: text)
        publishCapturing()
        let settings = settings
        let target = takeTarget(id)
        let secure = secured.contains(id)
        secured = secured.filter { $0 > id }
        cleaning.async { [weak self] in
            guard let self else { return }
            let final = settings.cleanUp ? self.cleaned(text, target: target, secure: secure) : text
            self.paste(id, final, target: target, settings: settings, paster: paster, done: done)
        }
    }

    func noteSecureInput() {
        guard DictationEventTap.secureEventInputEnabled, let id = driver?.machine.capture?.id else { return }
        secured.insert(id)
    }

    private func cleaned(_ text: String, target: DictationPressTarget?, secure: Bool) -> String {
        guard DictationCleanup.worthCleaning(text) else {
            return text
        }
        guard !secure, target?.focus?.secure != true, !DictationEventTap.secureEventInputEnabled else {
            log("clean-up skipped for a password field")
            return text
        }
        let started = DictationClock.now()
        guard let harness, started >= cleanUpPausedUntil else {
            return text
        }
        let result = harness.cleanDictation(text)
        let elapsed = Double(DictationClock.saturating(DictationClock.now(), since: started)) / 1_000_000_000
        switch result {
        case .success(let value):
            log("clean-up \(value == text ? "left the text as heard" : "corrected the text") in \(String(format: "%.1f", elapsed)) s")
            return value
        case .failure(let error):
            let reason = error.message.contains(text.prefix(16)) ? "the model failed" : error.message
            let slow = elapsed >= DictationCleanup.slowFailure
            if slow {
                cleanUpPausedUntil = DictationClock.now() + UInt64(DictationCleanup.pauseAfterSlowFailure) * DictationClock.second
            }
            log("clean-up skipped after \(String(format: "%.1f", elapsed)) s: \(reason)\(slow ? "; paused for a minute" : "")")
            return text
        }
    }

    private func paste(_ id: UInt64, _ text: String, target: DictationPressTarget?, settings: DictationSettings, paster: DictationPaster, done: @escaping (DictationInsertOutcome, UInt64) -> Void) {
        let mode: DictationPasteMode = settings.copyOnly ? .copyOnly : .continue
        paster.paste(text, target: target, mode: mode, keepOnClipboard: !settings.restoreClipboard, session: id, commit: { [weak self] in
            !(self?.stopped ?? true)
        }, completion: { outcome in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.pasted(job: id, outcome: outcome)
                }
            }
            done(Self.insertOutcome(outcome), DictationClock.now())
        })
    }

    static func insertOutcome(_ outcome: DictationPasteOutcome) -> DictationInsertOutcome {
        switch outcome {
        case .pasted:
            return .pasted
        case .typed:
            return .typed
        case .copied:
            return .copied
        case .secureField:
            return .skipped(DictationPasteRules.secureFieldMessage)
        case .cancelled:
            return .skipped("cancelled")
        case .failed(let reason):
            return .failed(reason)
        }
    }

    func report(_ id: UInt64, _ outcome: DictationSessionOutcome) {
        observe()
        var track = tracks.removeValue(forKey: id) ?? DictationSessionTrack()
        stableWords[id] = nil
        track.language = detectedLanguage(id) ?? track.language
        dropTarget(id)
        switch outcome {
        case .cancelled, .empty, .silent, .discarded:
            DictationPaster.shared.cancelLive(session: id)
        case .inserted, .failed:
            DictationPaster.shared.endLive(session: id)
        }
        let now = DictationClock.now()
        let held = track.pressedAt.flatMap { pressed in track.releasedAt.map { DictationClock.saturating($0, since: pressed) } }
        let waited = track.releasedAt.map { DictationClock.saturating(now, since: $0) }
        publishCapturing()
        let entry = DictationJournalEntry(outcome: outcome, engine: track.engine, held: held, waited: waited, characters: track.characters, language: track.language)
        let language = track.language ?? locale.identifier(.bcp47)
        lock.withLock {
            lastValue = DictationLastSession(outcome: entry.outcomeName, reason: DictationStatusReport.reason(outcome), characters: track.characters, language: language, count: lastValue.count + 1)
        }
        guard outcome != .discarded else { return }
        log(entry.line)
        if case .inserted = outcome, let detected = track.language, detected != settings.lastDetectedLanguage {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    _ = DictationController.shared.store.update { $0.lastDetectedLanguage = detected }
                }
            }
        }
    }
}

@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()
    static let refreshInterval: TimeInterval = 1.5
    static let idleRefreshInterval: TimeInterval = 15

    nonisolated static func refreshInterval(active: Bool) -> TimeInterval {
        return active ? refreshInterval : idleRefreshInterval
    }
    static let rebuildInterval: TimeInterval = 1
    static let microphoneRetryDelay: TimeInterval = 10
    nonisolated static let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    @Published private(set) var isRecording = false
    private var hudReveals = 0
    private var menuRecordings = 0
    @Published private(set) var pendingJobs = 0
    @Published private(set) var readiness = DictationReadiness.off
    @Published private(set) var listenerFailed = false
    @Published private(set) var lastMessage: String?
    @Published private(set) var lastOutcome: DictationSessionOutcome?
    @Published private(set) var hasLastDictation = false
    @Published private(set) var tryingOut = false

    let link = DictationLink()
    let microphone = DictationMicrophone()
    private var listener: DictationShortcutListener?
    private var driver: DictationSessionDriver?
    private var started = false
    private var tapsRunning = false
    private var tapsLive = false
    private var failingTaps = Set<DictationTapKind>()
    private var failureSince: TimeInterval?
    private var relaunchScheduled = false
    private var asking = false
    private var speechPending = false
    private var micWarm = false
    private var micCold = false
    private var warmMicFailed = false
    private var microphonePending = false
    private var micRetryAt: TimeInterval = 0
    private var previous = DictationSettings()
    private var probes: [DictationEngineProbe] = []
    private var options: [DictationEngineOption] = []
    private(set) var plan = DictationEnginePlan()
    private var surveyed = false
    private var surveyGeneration = 0
    private var installing = Set<String>()
    private var downloads: [String: Double] = [:]
    private var downloadAttempts: [String: (count: Int, last: Date)] = [:]

    nonisolated static func downloadBackoff(_ attempts: Int) -> TimeInterval {
        switch attempts {
        case ..<1:
            return 0
        case 1:
            return 30
        case 2:
            return 300
        default:
            return 1800
        }
    }
    private var probeFailed = false
    private var probedLocale: String?
    private var whisperEligible = false
    private var whisperStatus = DictationWhisperStatus.unknown
    private var tinyStatus = DictationTinyStatus.unknown
    private var tinyLanguages: [String]?
    private var tinyProbing = false
    private var tinyProbedAt = Date.distantPast
    private var tinyFailures = 0
    private var tinyGeneration = 0
    private var microphones: [DictationChoice] = []
    private var languages: [DictationChoice] = []
    private var secureInput = false
    private var speechRecovery = false
    private var speechAsked = false
    private var pastes: [UInt64: DictationPasteOutcome] = [:]
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private init() {
    }

    var store: DictationSettingsStore {
        DictationSettingsStore.shared
    }

    var settings: DictationSettings {
        store.settings
    }

    var menuStatus: String {
        DictationMenuStatus.line(readiness: readiness, settings: settings, recording: isRecording)
    }

    var canStart: Bool {
        started && readiness.tapsAllowed
    }

    var isBusy: Bool {
        isRecording || pendingJobs > 0
    }

    var speechRecognitionNeeded: Bool {
        Self.osMajor < 26 || speechRecovery
    }

    var pageEngine: DictationPageEngineStatus {
        guard surveyed else { return .checking }
        switch HarnessCore.DictationEngineStatus.from(plan, apple: options) {
        case .ready:
            return .ready
        case .downloading(let progress):
            return .downloading(progress)
        case .whisperOnly:
            return .whisperOnly
        case .unsupported(let reason):
            return reason == DictationEnginePlan.appleUnavailable ? .unsupported("") : .unavailable(reason)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        let harness = HarnessController.shared.harness
        link.harness = harness
        link.journal = harness?.journal
        link.stopped = false
        previous = store.settings
        link.settings = store.settings
        DictationKeyLayoutCache.shared.start()
        let link = link
        DictationPaster.shared.environment = DictationPasterEnvironment(
            revision: { link.revision },
            isAgentDesktopKey: { DictationDesktopFocus.shared.isKey },
            log: { link.log($0) },
            trace: { line in
                if link.diagnostics.isOn {
                    link.log(line)
                }
            },
            fly: { [meter = microphone.meter] words, caret in
                guard let caret, !words.isEmpty, link.settings.hudPosition != .hidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                    return []
                }
                let rect = caret.rect
                let level = meter.reading(now: DictationClock.now())?.rmsDBFS ?? -45
                let intensity = DictationFlightPath.intensity(dbfs: level)
                let duck = DictationDuckBoard.shared.mouth(toward: rect)
                let origin = duck ?? DictationHUD.flightOrigin.withLock { $0 } ?? CGPoint(x: rect.midX, y: rect.midY + 400)
                let duration = DictationFlightPath.duration(distance: hypot(rect.midX - origin.x, rect.midY - origin.y), intensity: intensity)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationHUD.shared.fly(words, to: caret, duration: duration, intensity: intensity)
                    }
                }
                link.log(diagnosticsOnly: "dictation flight: \(words.count) words\(duck == nil ? "" : " from the duck's beak") to the caret at \(Int(rect.minX)),\(Int(rect.minY)) in \(caret.font.map { "\($0.fontName) \(Int($0.pointSize))" } ?? "no font"), \(Int(duration * 1000)) ms, intensity \(String(format: "%.2f", intensity)) at \(Int(level)) dBFS")
                return DictationFlight.landings(count: words.count, flight: duration)
            }
        )
        makeDriver()
        microphone.onSamples = { [weak link] samples, at in
            link?.driver?.ingest(samples, at: at)
        }
        microphone.onGaveUp = { [weak link] reason in
            link?.driver?.microphoneFailed(reason)
        }
        microphone.onRebuildNeeded = {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.rebuildMicrophone()
                }
            }
        }
        microphone.onDevicesChanged = {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.refreshDevices()
                }
            }
        }
        microphone.log = { [weak link] in link?.log($0) }
        microphone.isCapturing = { [weak link] in link?.isCapturing ?? false }
        registerRoutes()
        DictationHUD.shared.meterSource = microphone.meter
        applySounds(store.settings)
        applyHUD(store.settings)
        store.providers = providers()
        store.setRecorderActive = { [weak self] active in
            self?.listener?.setRecorderActive(active)
        }
        store.onChange = { [weak self] settings in
            self?.settingsChanged(settings)
        }
        store.log = { link.log($0) }
        observe()
        scheduleTimer(Self.refreshInterval(active: store.settings.enabled || tryingOut))
        refreshDevices()
        refreshWhisper()
        resurvey()
        refresh()
        resumeOnboarding()
    }

    func stop() {
        guard started else { return }
        started = false
        link.stopped = true
        timer?.invalidate()
        timer = nil
        listener?.stop()
        tapsRunning = false
        tapsLive = false
        link.send(.gesture(.cancel, at: DictationClock.now()))
        let microphone = microphone
        microphone.queue.sync {
            microphone.stop(reason: "dictation stopped")
        }
        DictationPaster.shared.flushRestore()
        DictationSilencer.shared.recover()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
        workspaceObservers = []
    }

    private func makeDriver() {
        let link = link
        let paster = DictationPaster.shared
        let sounds = DictationSoundPlayer.shared
        let silencer = DictationSilencer.shared
        silencer.enabled = { link.settings.muteOtherAudio }
        silencer.log = { link.log($0) }
        silencer.recover()
        let microphone = microphone
        var dependencies = DictationSessionDependencies(
            schedule: DictationSessionDriver.liveSchedule(queue: link.timers),
            locale: { link.locale },
            makeRecognizer: { link.makeRecognizer($0) },
            openMicrophone: { link.openMicrophone(microphone) },
            closeMicrophone: {
                microphone.queue.async {
                    guard !link.microphoneWarm else { return }
                    microphone.stop(reason: "the session ended and the microphone is released while idle")
                }
            },
            tone: { tone in
                link.observe()
                switch tone {
                case .start:
                    silencer.begin()
                case .stop, .cancel:
                    silencer.end()
                case .done, .error:
                    break
                }
                sounds.play(tone)
            },
            retractStartTone: {
                sounds.retractStart()
            },
            indicator: { event in
                link.observe()
                switch event {
                case .started:
                    if !link.settings.sounds {
                        silencer.begin()
                    }
                case .discarded, .cancelled, .failed, .submitted:
                    silencer.end()
                default:
                    break
                }
                link.publishCapturing()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationController.shared.indicator(event)
                    }
                }
            },
            snapshotTarget: { id in
                link.observe()
                paster.prepareClipboard()
                let firstTap = link.firstTap(at: DictationClock.now())
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationDesktopFocus.shared.refresh()
                        link.setTarget(paster.captureTarget(firstTap: firstTap), for: id)
                    }
                }
            },
            insert: { id, text, done in
                link.insert(id, text, paster: paster, done: done)
            },
            unavailable: { reason in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationController.shared.unavailable(reason)
                    }
                }
            },
            requestSpeechPermission: {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationController.shared.requestSpeechPermission()
                    }
                }
            },
            releaseGesture: {
                link.listener?.stopRecording()
            },
            report: { id, outcome in
                link.report(id, outcome)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationController.shared.reported(outcome)
                    }
                }
            }
        )
        dependencies.log = { [weak link] line in
            link?.log(line)
        }
        dependencies.captured = { [weak link] _, samples in
            link?.diagnostics.note(clip: samples)
        }
        dependencies.transcript = { id, update in
            link.transcript(id, update)
        }
        let driver = DictationSessionDriver(machine: DictationSessionMachine(options: sessionOptions(store.settings), plan: plan), dependencies: dependencies)
        link.driver = driver
        self.driver = driver
    }

    private func makeListener() -> DictationShortcutListener {
        let settings = store.settings
        let helpers = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS").path : nil
        let held = settings.shortcut.requiredModifiersDown(CGEventSource.flagsState(.hidSystemState).rawValue)
        let link = link
        let listener = DictationShortcutListener(configuration: settings.gestureConfiguration, environment: .live(helperDirectory: helpers, trust: link.trust), triggerHeld: held) { action, at in
            link.gesture(action, at: at)
        }
        listener.tap.onEvent = { event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.tapEvent(event)
                }
            }
        }
        link.listener = listener
        self.listener = listener
        return listener
    }

    private func observe() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { notification in
                MainActor.assumeIsolated {
                    DictationDesktopFocus.shared.refresh()
                    if notification.name == NSApplication.didBecomeActiveNotification {
                        DictationController.shared.activated()
                    }
                }
            })
        }
        let link = link
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            link.listener?.tap.noteAppActivation()
        })
    }

    private func providers() -> DictationPageProviders {
        DictationPageProviders(
            engine: { DictationController.shared.pageEngine },
            whisper: { DictationController.shared.whisperStatus },
            tiny: { DictationController.shared.tinyStatus },
            microphones: { DictationController.shared.microphones },
            languages: { DictationController.shared.languages },
            engineLanguages: { DictationEngineSurvey.statusLine(DictationController.shared.plan, explicit: DictationController.shared.settings.locale) },
            speechRecognitionNeeded: { DictationController.shared.speechRecognitionNeeded },
            isDictating: { DictationController.shared.isBusy },
            installWhisper: {
                if let plugin = HarnessPlugins.all.first(where: { $0.id == "whisper" }) {
                    HarnessController.shared.install(plugin)
                }
            },
            installTiny: { latest in
                HarnessController.shared.install(HarnessPlugins.tinyasr(), latest: latest)
            },
            retryTiny: {
                HarnessController.shared.retryInstall(HarnessPlugins.tinyasr())
            },
            startAgent: {
                HarnessController.shared.ensureRunning()
            }
        )
    }

    private func tick() {
        registerRoutes()
        refreshWhisper()
        refresh()
    }

    private func scheduleTimer(_ interval: TimeInterval) {
        guard timer == nil || timerInterval != interval else { return }
        timer?.invalidate()
        timerInterval = interval
        let next = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated {
                DictationController.shared.tick()
            }
        }
        next.tolerance = interval / 3
        RunLoop.main.add(next, forMode: .default)
        timer = next
    }

    private func activated() {
        refreshDevices()
        refreshWhisper()
        resurvey()
        refresh()
    }

    func refresh() {
        guard started else { return }
        let settings = store.settings
        let active = settings.enabled || tryingOut
        secureInput = tapsLive && DictationEventTap.secureEventInputEnabled
        let engine = HarnessCore.DictationEngineStatus.from(plan, apple: options)
        let setup = DictationSetup.live(usesSpeechRecognizer: { [speechRecognitionNeeded] in speechRecognitionNeeded }).snapshot(engine: surveyed ? engine : .whisperOnly)
        let next = setup.readiness(enabled: active, tapsLive: tapsLive, tapFailure: listenerFailed, secureInput: secureInput)
        if next != readiness {
            readiness = next
        }
        let trusted = AXIsProcessTrusted()
        link.trust.isTrusted = trusted
        applyTaps(active && setup.microphone == .ready && trusted)
        let ready = active && setup.microphone == .ready && trusted && setup.engine.usable
        applyMicrophone(warm: ready && !settings.releaseMicrophoneWhileIdle, cold: ready && settings.releaseMicrophoneWhileIdle)
        scheduleTimer(Self.refreshInterval(active: active))
    }

    private func applyTaps(_ wanted: Bool) {
        guard wanted != tapsRunning else { return }
        tapsRunning = wanted
        if wanted {
            (listener ?? makeListener()).start()
        } else {
            listener?.stop()
            tapsLive = false
            failingTaps.removeAll()
            failureSince = nil
        }
    }

    private func sessionOptions(_ settings: DictationSettings) -> DictationSessionOptions {
        var options = DictationSessionOptions(settings: settings)
        if warmMicFailed {
            options.warm = false
        }
        return options
    }

    private func applyMicrophone(warm: Bool, cold: Bool) {
        guard warm != micWarm || cold != micCold else { return }
        if warm && ProcessInfo.processInfo.systemUptime < micRetryAt { return }
        if !warm && link.isCapturing {
            microphonePending = true
            return
        }
        micWarm = warm
        micCold = cold
        link.microphoneWarm = warm
        let settings = store.settings
        let microphone = microphone
        let link = link
        microphone.queue.async {
            if warm {
                do {
                    try microphone.start(preferredUID: settings.microphone, avoidBluetooth: settings.avoidBluetoothMicrophone)
                    DictationController.warmStartWorked()
                } catch {
                    DictationController.warmStartFailed(error, link: link)
                }
            } else {
                microphone.stop(reason: cold ? "released while idle" : "dictation is off or not set up")
                if cold {
                    microphone.prepare()
                }
            }
        }
    }

    private func rebuildMicrophone() {
        guard let driver else { return }
        driver.queue.async {
            let idle = driver.machine.capture == nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.rebuildMicrophone(idle: idle)
                }
            }
        }
    }

    private var rebuildPending = false
    private var rebuildRetry = false
    private var rebuiltAt: TimeInterval = -.infinity

    private func rebuildMicrophone(idle: Bool) {
        guard idle else {
            rebuildPending = true
            return
        }
        rebuildPending = false
        let now = ProcessInfo.processInfo.systemUptime
        guard now - rebuiltAt >= Self.rebuildInterval else {
            guard !rebuildRetry else { return }
            rebuildRetry = true
            DispatchQueue.main.asyncAfter(deadline: .now() + (rebuiltAt + Self.rebuildInterval - now)) {
                MainActor.assumeIsolated {
                    DictationController.shared.rebuildRetry = false
                    DictationController.shared.rebuildMicrophone()
                }
            }
            return
        }
        rebuiltAt = now
        let warm = micWarm
        let cold = micCold
        let settings = store.settings
        let microphone = microphone
        let link = link
        microphone.queue.async {
            guard microphone.needsRebuild(preferredUID: settings.microphone, avoidBluetooth: settings.avoidBluetoothMicrophone) || !warm else {
                link.log("dictation microphone rebuild skipped: it runs on the chosen input")
                return
            }
            if link.isCapturing {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DictationController.shared.rebuildPending = true
                        if !DictationController.shared.link.isCapturing {
                            DictationController.shared.rebuildMicrophone()
                        }
                    }
                }
                return
            }
            link.log("dictation microphone rebuild (\(warm ? "warm" : cold ? "cold" : "off"))")
            microphone.rebuild()
            if warm {
                do {
                    try microphone.start(preferredUID: settings.microphone, avoidBluetooth: settings.avoidBluetoothMicrophone)
                    DictationController.warmStartWorked()
                } catch {
                    DictationController.warmStartFailed(error, link: link)
                }
            } else if cold {
                microphone.prepare()
            }
        }
    }

    nonisolated static func warmStartWorked() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DictationController.shared.warmMicrophoneWorks()
            }
        }
    }

    private func warmMicrophoneWorks() {
        guard warmMicFailed else { return }
        warmMicFailed = false
        link.send(.options(sessionOptions(store.settings)))
    }

    nonisolated static func warmStartFailed(_ error: Error, link: DictationLink) {
        let message = (error as? HarnessFailure)?.message ?? error.localizedDescription
        link.log("dictation microphone didn't start: \(message)")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DictationController.shared.microphoneFailed((error as? HarnessFailure)?.localizedMessage ?? error.localizedDescription)
            }
        }
    }

    private func microphoneFailed(_ message: String) {
        micWarm = false
        link.microphoneWarm = false
        micRetryAt = ProcessInfo.processInfo.systemUptime + Self.microphoneRetryDelay
        lastMessage = message
        if !warmMicFailed {
            warmMicFailed = true
            link.driver?.microphoneFailed(message)
            link.send(.options(sessionOptions(store.settings)))
        }
    }

    private func refreshDevices() {
        DispatchQueue.global(qos: .utility).async {
            let inputs = DictationAudioDevices.inputs().map { DictationChoice(id: $0.uid, title: $0.name) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.devicesChanged(inputs)
                }
            }
        }
    }

    private func devicesChanged(_ inputs: [DictationChoice]) {
        guard inputs != microphones else { return }
        microphones = inputs
        store.refreshStatus()
    }

    private func refreshWhisper() {
        let harness = HarnessController.shared
        let installed = harness.installedPlugins.contains("whisper")
        let running = harness.isRunning
        let status: DictationWhisperStatus = harness.harness == nil ? .unknown : !installed ? .notInstalled : running ? .installed : .agentStopped
        let eligible = DictationEngineSurvey.whisperEligible(harness: harness.harness != nil, installed: installed, running: running)
        let changed = status != whisperStatus
        whisperStatus = status
        if eligible != whisperEligible {
            whisperEligible = eligible
            replan()
        } else if changed {
            store.refreshStatus()
        }
        refreshTiny()
    }

    static let tinyRetry: TimeInterval = 3
    static let tinyRecheck: TimeInterval = 20
    static let tinyPatience = 10
    static let tinyGrace = 3

    static func tinyKeepsReady(ready: Bool, failures: Int) -> Bool {
        return ready && failures < tinyGrace
    }

    static func tinyProbeDue(ready: Bool, since: TimeInterval) -> Bool {
        return since >= (ready ? tinyRecheck : tinyRetry)
    }

    static func tinyStatus(harness: Bool, installed: Bool, running: Bool, info: TinyAsrInfo?, failures: Int) -> DictationTinyStatus {
        guard harness else { return .unknown }
        guard installed else { return .notInstalled }
        guard running else { return .agentStopped }
        if let info {
            return .ready(info.commit)
        }
        return failures >= tinyPatience ? .unavailable : .starting
    }

    private func refreshTiny() {
        let controller = HarnessController.shared
        let installed = controller.installedPlugins.contains(HarnessPlugins.tinyasrId)
        let running = controller.isRunning && controller.installingPlugin != HarnessPlugins.tinyasrId
        guard let harness = controller.harness, installed, running else {
            tinyGeneration += 1
            tinyProbing = false
            tinyFailures = 0
            tinyProbedAt = .distantPast
            setTiny(DictationController.tinyStatus(harness: controller.harness != nil, installed: installed, running: running, info: nil, failures: 0), languages: nil)
            return
        }
        var ready = false
        if case .ready = tinyStatus {
            ready = true
        } else {
            setTiny(DictationController.tinyStatus(harness: true, installed: true, running: true, info: nil, failures: tinyFailures), languages: nil)
        }
        guard !tinyProbing, DictationController.tinyProbeDue(ready: ready, since: Date().timeIntervalSince(tinyProbedAt)) else { return }
        tinyProbing = true
        tinyProbedAt = Date()
        let generation = tinyGeneration
        DispatchQueue.global(qos: .utility).async {
            let result = harness.tinyAsrInfo()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let dictation = DictationController.shared
                    guard dictation.tinyGeneration == generation else { return }
                    dictation.tinyProbing = false
                    switch result {
                    case .success(let info):
                        dictation.tinyFailures = 0
                        if dictation.tinyStatus != .ready(info.commit) || dictation.tinyLanguages != info.languages {
                            dictation.link.log("tinyasr \(info.commit.prefix(7)) ready for \(info.languages.joined(separator: ", "))")
                        }
                        dictation.setTiny(.ready(info.commit), languages: info.languages)
                    case .failure(let failure):
                        dictation.tinyFailures += 1
                        var ready = false
                        if case .ready = dictation.tinyStatus {
                            ready = true
                        }
                        if DictationController.tinyKeepsReady(ready: ready, failures: dictation.tinyFailures) {
                            dictation.tinyProbedAt = Date().addingTimeInterval(DictationController.tinyRetry - DictationController.tinyRecheck)
                            return
                        }
                        if dictation.tinyFailures == DictationController.tinyPatience {
                            dictation.link.log("tinyasr doesn't answer: \(failure.message)")
                        }
                        dictation.setTiny(DictationController.tinyStatus(harness: true, installed: true, running: true, info: nil, failures: dictation.tinyFailures), languages: nil)
                    }
                }
            }
        }
    }

    private func setTiny(_ status: DictationTinyStatus, languages: [String]?) {
        let changed = status != tinyStatus
        tinyStatus = status
        if languages != tinyLanguages {
            tinyLanguages = languages
            replan()
        } else if changed {
            store.refreshStatus()
        }
    }

    func resurvey() {
        guard started else { return }
        surveyGeneration += 1
        let generation = surveyGeneration
        let preferred = store.settings.locale
        let last = store.settings.lastDetectedLanguage
        let keyboards = DictationLanguageCandidates.keyboardLanguages()
        Task { @MainActor in
            let result = await Self.survey(preferred: preferred, last: last, system: Locale.preferredLanguages, keyboards: keyboards)
            DictationController.shared.link.log("dictation survey: \(result.note); probes \(result.probes.map { "\($0.kind.title) \($0.locale ?? "-") \($0.readiness)" }.joined(separator: ", "))")
            DictationController.shared.surveyed(result.probes, languages: result.languages, generation: generation)
        }
    }

    nonisolated static func survey(preferred: String?, last: String?, system: [String], keyboards: [String]) async -> (probes: [DictationEngineProbe], languages: [DictationChoice], note: String) {
        var note = ""
        var probes: [DictationEngineProbe] = []
        var supported: [Locale] = []
        let wanted = Array(Set([preferred, last].compactMap { $0 } + system + keyboards))
        if #available(macOS 26.0, *) {
            let dictation = AppleAnalyzerRecognizer.isAvailable(.dictationTranscriber) ? await AppleAnalyzerRecognizer.supportedLocales(.dictationTranscriber) : []
            var equivalents: [String: String] = [:]
            for identifier in wanted where !dictation.isEmpty {
                if let match = await AppleAnalyzerRecognizer.equivalentLocale(.dictationTranscriber, to: Locale(identifier: identifier)) {
                    equivalents[identifier] = match.identifier(.bcp47)
                }
            }
            let candidates = DictationLanguageCandidates.build(explicit: preferred, last: last, preferred: system, keyboards: keyboards, supported: dictation.map { $0.identifier(.bcp47) }, equivalents: equivalents)
            supported = dictation
            note = "dictation locales \(dictation.count), wanted \(wanted.sorted().joined(separator: " ")), candidates \(candidates.joined(separator: " "))"
            if DictationEngineSurvey.analyzerKind(explicit: preferred, dictationSupports: !candidates.isEmpty) == .dictationTranscriber, !candidates.isEmpty {
                for identifier in candidates {
                    probes.append(DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: identifier, readiness: await DictationAssets.readiness(.dictationTranscriber, locale: Locale(identifier: identifier))))
                }
            } else {
                let available = AppleAnalyzerRecognizer.isAvailable(.speechTranscriber)
                if available, let locale = await AppleAnalyzerRecognizer.pickLocale(.speechTranscriber, preferred: preferred) {
                    probes.append(DictationEngineProbe(kind: .speechTranscriber, available: true, locale: locale.identifier(.bcp47), readiness: await DictationAssets.readiness(.speechTranscriber, locale: locale)))
                } else {
                    probes.append(DictationEngineProbe(kind: .speechTranscriber, available: available, locale: nil, readiness: .unsupported(DictationEnginePlan.appleUnavailable)))
                }
            }
            if AppleAnalyzerRecognizer.isAvailable(.speechTranscriber) {
                supported += await AppleAnalyzerRecognizer.supportedLocales(.speechTranscriber)
            }
        } else {
            supported = LegacySpeechRecognizer.supportedLocales()
            let candidates = DictationLanguageCandidates.build(explicit: preferred, last: last, preferred: system, keyboards: keyboards, supported: supported.map { $0.identifier(.bcp47) })
            for identifier in candidates {
                probes.append(DictationEngineProbe(kind: .speechRecognizer, available: true, locale: identifier, readiness: LegacySpeechRecognizer.readiness(locale: Locale(identifier: identifier))))
            }
            if candidates.isEmpty {
                probes.append(DictationEngineProbe(kind: .speechRecognizer, available: false, locale: nil, readiness: .unsupported(DictationEnginePlan.appleUnavailable)))
            }
        }
        var seen = Set<String>()
        let languages = supported.compactMap { locale -> DictationChoice? in
            let id = locale.identifier(.bcp47)
            guard seen.insert(id).inserted else { return nil }
            return DictationChoice(id: id, title: Locale.current.localizedString(forIdentifier: id) ?? id)
        }
        return (probes, languages.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }, note)
    }

    private func surveyed(_ probes: [DictationEngineProbe], languages: [DictationChoice], generation: Int) {
        guard generation == surveyGeneration, started else { return }
        self.probes = probes
        surveyed = true
        if languages != self.languages {
            self.languages = languages
        }
        replan()
        if DictationEngineSurvey.downloadCandidate(options) == nil {
            downloadAttempts.removeAll()
        }
        downloadIfNeeded()
        probeLegacyIfNeeded()
    }

    private func replan() {
        options = DictationEngineSurvey.options(probes, downloads: downloads, probeFailed: probeFailed)
        let next = DictationEnginePlan.choose(store.settings.engine, apple: options, whisperEligible: whisperEligible, tiny: tinyLanguages)
        link.tinyLanguages = tinyLanguages ?? []
        if next != plan {
            plan = next
            link.locale = Locale(identifier: next.locale ?? store.settings.locale ?? DictationLocalePicker.fallbackIdentifier)
            link.locales = next.primary?.isLive == true ? next.locales : []
            link.send(.plan(next))
            link.log("dictation engine \(next.primary?.title ?? "none")\(next.fallback.map { " then \($0.title)" } ?? "")\(next.locales.isEmpty ? "" : " for \(next.locales.joined(separator: ", "))")")
        }
        store.refreshStatus()
        refresh()
    }

    private func downloadIfNeeded() {
        guard #available(macOS 26.0, *), store.settings.enabled || tryingOut || DictationOnboardingState.shared.shown, !isRecording, let candidate = DictationEngineSurvey.downloadCandidate(options), let id = candidate.locale else { return }
        let key = DictationEngineSurvey.downloadKey(candidate.kind, locale: id)
        guard !installing.contains(key) else { return }
        if let attempt = downloadAttempts[key] {
            let wait = Self.downloadBackoff(attempt.count) - Date().timeIntervalSince(attempt.last)
            if wait > 0 {
                return
            }
        }
        installing.insert(key)
        downloads[key] = 0
        replan()
        let kind = candidate.kind
        let link = link
        Task { @MainActor in
            do {
                try await DictationAssets.shared.install(kind, locale: Locale(identifier: id)) { progress in
                    Task { @MainActor in
                        DictationController.shared.downloadProgress(key, progress)
                    }
                }
            } catch {
                link.log("dictation speech model download failed: \(HarnessMessage.diagnostic(error))")
            }
            DictationController.shared.downloadFinished(key)
        }
    }

    private func downloadProgress(_ key: String, _ progress: Double) {
        guard installing.contains(key), downloads[key] != progress else { return }
        downloads[key] = progress
        replan()
    }

    private func downloadFinished(_ key: String) {
        installing.remove(key)
        downloads[key] = nil
        let count = (downloadAttempts[key]?.count ?? 0) + 1
        downloadAttempts[key] = (count, Date())
        if count > 1 {
            link.log("dictation speech model \(key) still isn't usable after \(count) downloads; trying again in \(Int(Self.downloadBackoff(count))) s")
        }
        resurvey()
    }

    private func probeLegacyIfNeeded() {
        guard store.settings.enabled || tryingOut, let option = options.first(where: { $0.kind == .speechRecognizer }), let id = option.locale, option.readiness == .ready || probeFailed, probedLocale != id else { return }
        probedLocale = id
        Task { @MainActor in
            let passed = await LegacySpeechRecognizer.probe(locale: Locale(identifier: id))
            DictationController.shared.probed(id, passed: passed)
        }
    }

    private func probed(_ id: String, passed: Bool) {
        guard probedLocale == id else { return }
        probeFailed = !passed
        replan()
    }

    private func settingsChanged(_ settings: DictationSettings) {
        let delta = DictationSettingsDelta.between(previous, settings)
        previous = settings
        link.settings = settings
        guard started, !delta.isEmpty else { return }
        if delta.gesture {
            listener?.apply(settings.gestureConfiguration)
        }
        if delta.session {
            link.send(.options(sessionOptions(settings)))
        }
        if delta.sounds || delta.enabled {
            applySounds(settings)
        }
        if delta.hud {
            applyHUD(settings)
        }
        if delta.hudTurnedOff {
            DictationHUD.shared.handle(.reset)
        }
        if delta.engine {
            probedLocale = nil
            probeFailed = false
            resurvey()
        } else if delta.enabled && settings.enabled {
            replan()
            downloadIfNeeded()
            probeLegacyIfNeeded()
        }
        if delta.microphone {
            rebuildMicrophone()
        }
        refresh()
    }

    private func applySounds(_ settings: DictationSettings) {
        let sounds = DictationSoundPlayer.shared
        sounds.enabled = settings.sounds
        sounds.volume = settings.soundVolume
        if settings.sounds && (settings.enabled || tryingOut) {
            sounds.prepare()
        }
    }

    private func applyHUD(_ settings: DictationSettings) {
        let hud = DictationHUD.shared
        hud.bottom = settings.hudPosition == .bottom
        var tuning = hud.tuning
        switch settings.hudPlacement {
        case .below:
            tuning.placement = .below
        case .menuBar:
            tuning.placement = .menuBar
        case .notch:
            tuning.placement = .notch
        }
        switch settings.processingLook {
        case .flow:
            tuning.processing = .flow
        case .pulse:
            tuning.processing = .pulse
        case .sweep:
            tuning.processing = .sweep
        }
        if tuning != hud.tuning {
            hud.handle(.configure(tuning))
        }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled && !store.settings.onboarding.complete {
            DictationOnboardingState.shared.show()
            return
        }
        store.update { $0.enabled = enabled }
    }

    func setTryingOut(_ value: Bool) {
        guard value != tryingOut else { return }
        tryingOut = value
        if value {
            lastOutcome = nil
            applySounds(store.settings)
            downloadIfNeeded()
            probeLegacyIfNeeded()
        }
        refresh()
    }

    func finishOnboarding() {
        store.update { settings in
            settings.enabled = true
            settings.onboarding.complete = true
            settings.onboarding.step = .ready
        }
    }

    private func resumeOnboarding() {
        let onboarding = store.settings.onboarding
        guard !onboarding.complete, onboarding.relaunchAt != nil, !onboarding.resumeConsumed else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DictationController.shared.store.update { $0.onboarding.resumeConsumed = true }
                DictationOnboardingState.shared.show()
            }
        }
    }

    func menuStart() {
        guard canStart else { return }
        lastMessage = nil
        listener?.lock()
        link.send(.menuStart(at: DictationClock.now()))
    }

    func menuStop() {
        listener?.stopRecording()
        link.send(.menuStop(at: DictationClock.now()))
    }

    func menuCancel() {
        listener?.stopRecording()
        link.send(.menuCancel(at: DictationClock.now()))
    }

    func pasteLast() {
        DictationPaster.shared.pasteLast(keepOnClipboard: !store.settings.restoreClipboard) { outcome in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.lastMessage = outcome.message
                }
            }
        }
    }

    func reopen() {
        guard !asking else { return }
        if HarnessController.shared.isRunning {
            asking = true
            let restart = Self.confirmRestart()
            asking = false
            guard restart else {
                showListenerFailure()
                return
            }
        }
        relaunch()
    }

    static func confirmRestart() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.tr("dictationController.restart.dictator.to.fix.the.dictation.shortcut")
        alert.informativeText = L10n.tr("dictationController.the.shortcut.didn.t.start.restarting.dictator.usually")
        alert.addButton(withTitle: L10n.tr("dictationController.restart.dictator"))
        alert.addButton(withTitle: L10n.tr("dictationController.not.now"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showListenerFailure() {
        if !listenerFailed {
            listenerFailed = true
        }
    }

    private func scheduleRelaunchCheck(after delay: TimeInterval) {
        guard !relaunchScheduled else { return }
        relaunchScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                DictationController.shared.relaunchScheduled = false
                DictationController.shared.evaluateRelaunch()
            }
        }
    }

    private func evaluateRelaunch() {
        guard started, tapsRunning, !failingTaps.isEmpty, let since = failureSince, !asking else { return }
        let decision = DictationRelaunchGate.decide(
            failedFor: ProcessInfo.processInfo.systemUptime - since,
            busy: isBusy,
            agentRunning: HarnessController.shared.isRunning,
            lastRelaunch: store.settings.onboarding.relaunchAt,
            now: Date(),
            bundled: Bundle.main.bundleURL.pathExtension == "app"
        )
        switch decision {
        case .wait:
            scheduleRelaunchCheck(after: DictationRelaunchGate.busyRetry)
        case .banner:
            showListenerFailure()
        case .ask:
            reopen()
        case .relaunch:
            relaunch()
        }
    }

    func relaunch() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            showListenerFailure()
            return
        }
        let saved = store.update { settings in
            settings.onboarding.relaunchAt = Date()
            settings.onboarding.resumeConsumed = false
        }
        guard saved else {
            link.log("dictation relaunch skipped: dictation.json couldn't be saved")
            showListenerFailure()
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = DictationRelaunchGate.arguments(pid: ProcessInfo.processInfo.processIdentifier, bundlePath: bundle.path)
        do {
            try process.run()
        } catch {
            link.log("dictation relaunch failed: \(HarnessMessage.diagnostic(error))")
            showListenerFailure()
            return
        }
        link.log("dictation relaunching after the shortcut listener failed")
        NSApp.terminate(nil)
    }

    func sessionChanged(capturing: Bool, jobs: Int) {
        if !capturing && isRecording {
            isRecording = false
        }
        if jobs != pendingJobs {
            pendingJobs = jobs
        }
        if !capturing && rebuildPending {
            rebuildMicrophone()
        }
        if !link.isCapturing && microphonePending {
            microphonePending = false
            refresh()
        }
        requestSpeechIfIdle()
    }

    func transcript(_ id: UInt64, _ update: DictationTranscriptUpdate) {
        DictationHUD.shared.transcript(update, session: id)
    }

    func indicator(_ event: DictationIndicatorEvent) {
        switch event {
        case .started:
            hudReveals += 1
            if !isRecording {
                isRecording = true
                menuRecordings += 1
            }
            if lastMessage != nil {
                lastMessage = nil
            }
        case .discarded, .cancelled, .failed, .submitted:
            if isRecording {
                isRecording = false
            }
        default:
            break
        }
        var pasted: DictationPasteOutcome?
        if case .jobCompleted(let job) = event {
            pasted = pastes.removeValue(forKey: job)
        }
        guard store.settings.hudPosition != .hidden else { return }
        let hud = DictationHUD.shared
        if case .jobCompleted(let job) = event, let pasted {
            if case .copied = pasted {
                hud.completed(job: job, copied: true, message: pasted.message)
            } else {
                hud.completed(job: job, copied: false, message: pasted.message)
            }
            return
        }
        hud.handle(event)
    }

    func pasted(job: UInt64, outcome: DictationPasteOutcome) {
        pastes[job] = outcome
        lastMessage = outcome.message
        if DictationPaster.shared.hasLastDictation != hasLastDictation {
            hasLastDictation = DictationPaster.shared.hasLastDictation
        }
    }

    private func unavailable(_ reason: String) {
        lastMessage = reason
    }

    private func reported(_ outcome: DictationSessionOutcome) {
        if tryingOut {
            lastOutcome = outcome
        }
        if case .failed(let reason) = outcome {
            lastMessage = reason
        }
    }

    private func requestSpeechPermission() {
        speechRecovery = true
        speechPending = true
        store.refresh()
        requestSpeechIfIdle()
    }

    private func requestSpeechIfIdle() {
        guard speechPending, !isBusy else { return }
        speechPending = false
        guard !speechAsked, SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return }
        speechAsked = true
        SFSpeechRecognizer.requestAuthorization { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    DictationController.shared.store.refresh()
                    DictationController.shared.resurvey()
                }
            }
        }
    }

    private func listening() {
        tapsLive = true
        failingTaps.removeAll()
        failureSince = nil
        if listenerFailed {
            listenerFailed = false
        }
    }

    private func tapEvent(_ event: DictationTapEvent) {
        switch event {
        case .listening:
            listening()
        case .needsAccessibility:
            tapsLive = false
            failingTaps.removeAll()
            failureSince = nil
        case .listenerFailed(let kind):
            link.log("dictation \(kind.rawValue) tap couldn't be created")
            if !tapsLive {
                failingTaps.formUnion([.key, .flags])
            }
            failingTaps.insert(kind)
            tapsLive = false
            if failureSince == nil {
                failureSince = ProcessInfo.processInfo.systemUptime
            }
            scheduleRelaunchCheck(after: DictationRelaunchGate.confirmation)
        case .hidUnavailable:
            link.log("dictation HID tap unavailable; Carbon hotkeys aren't seen as chords")
        case .recreated(let kind):
            link.log("dictation \(kind.rawValue) tap recreated")
            failingTaps.remove(kind)
            if kind != .hid && failingTaps.isEmpty {
                listening()
            }
        case .stopped:
            tapsLive = false
        }
        refresh()
    }

    private var routesHook: DictationRouteHook?

    var isAvailable: Bool {
        started
    }

    private func registerRoutes() {
        guard let hook = HarnessController.shared.harness?.dictationRoutes, hook !== routesHook else { return }
        routesHook = hook
        let link = link
        hook.handler = { route in
            DictationRouteHandler.handle(route, link: link)
        }
    }

    func statusReport(phase: String) -> DictationStatusReport? {
        guard started else { return nil }
        let settings = store.settings
        let last = link.last
        var report = DictationStatusReport()
        report.enabled = settings.enabled
        report.readiness = DictationStatusReport.readinessName(readiness)
        report.onboardingStep = settings.onboarding.complete ? "complete" : settings.onboarding.step.rawValue
        report.tapsLive = tapsLive
        report.microphone = microphone.stats
        report.engine = plan.primary?.title
        report.fallback = plan.fallback?.title
        var locales: [String] = []
        for id in [plan.locale, settings.locale].compactMap({ $0 }) + probes.compactMap(\.locale) where !locales.contains(id) {
            locales.append(id)
        }
        report.locales = locales
        report.lastLanguage = last.language
        report.lastOutcome = last.outcome
        report.lastReason = last.reason
        report.lastCharacters = last.characters
        report.sessions = last.count
        report.sessionPhase = phase
        report.diagnostics = link.diagnostics.isOn
        let frames = DictationHUD.shared.frameStats
        report.hudFramesDrawn = frames.drawn
        report.hudFramesSkipped = frames.skipped
        report.hudInFlight = frames.inFlight
        report.hudReveals = hudReveals
        report.menuRecordings = menuRecordings
        return report
    }
}
