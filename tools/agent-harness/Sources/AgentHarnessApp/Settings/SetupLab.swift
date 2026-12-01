import AppKit
import HarnessCore
import TGUIKit

@MainActor
final class SetupRehearsal {
    enum Scene: String, CaseIterable {
        case launch
        case connect
        case model
        case download
        case unpack
        case boot
        case agent
        case plugins
        case snapshot
        case start
        case ready
        case settled

        var title: String {
            switch self {
            case .launch: return L10n.tr("setupLab.first.launch") //TODOLANG
            case .connect: return L10n.tr("homePage.connect.telegram") //TODOLANG
            case .model: return L10n.tr("settingsTips.choose.the.ai") //TODOLANG
            case .download: return L10n.tr("setupLab.download") //TODOLANG
            case .unpack: return L10n.tr("setupLab.unpack") //TODOLANG
            case .boot: return L10n.tr("setupLab.system.packages") //TODOLANG
            case .agent: return L10n.tr("setupLab.install.the.agent") //TODOLANG
            case .plugins: return L10n.tr("homePage.plugins") //TODOLANG
            case .snapshot: return L10n.tr("setupLab.snapshot") //TODOLANG
            case .start: return L10n.tr("settingsWindow.start.the.agent") //TODOLANG
            case .ready: return L10n.tr("dictationOnboardingView.ready") //TODOLANG
            case .settled: return L10n.tr("setupLab.after.got.it") //TODOLANG
            }
        }

        var symbol: String {
            switch self {
            case .launch: return "sparkle"
            case .connect: return "paperplane"
            case .model: return "cpu"
            case .download: return "arrow.down.circle"
            case .unpack: return "shippingbox"
            case .boot: return "power"
            case .agent: return "sparkles"
            case .plugins: return "puzzlepiece.extension"
            case .snapshot: return "camera"
            case .start: return "play.circle"
            case .ready: return "checkmark.circle"
            case .settled: return "house"
            }
        }

        var help: String {
            switch self {
            case .launch: return L10n.tr("setupLab.the.page.a.new.user.opens.before.anything") //TODOLANG
            case .connect: return L10n.tr("setupLab.a.second.before.telegram.is.asked.to.allow") //TODOLANG
            case .model: return L10n.tr("setupLab.telegram.is.connected.the.ai.is.chosen.two") //TODOLANG
            case .download: return L10n.tr("setupLab.both.steps.are.done.while.linux.downloads") //TODOLANG
            case .unpack: return L10n.tr("setupLab.the.download.ends.and.the.disk.is.unpacked") //TODOLANG
            case .boot: return L10n.tr("setupLab.linux.starts.and.installs.its.packages") //TODOLANG
            case .agent: return L10n.tr("setupLab.the.agent.the.coding.tools.and.the.plugins") //TODOLANG
            case .plugins: return L10n.tr("setupLab.the.middle.of.the.long.install") //TODOLANG
            case .snapshot: return L10n.tr("setupLab.the.install.ends.and.the.clean.snapshot.is") //TODOLANG
            case .start: return L10n.tr("setupLab.the.computer.is.ready.and.the.agent.starts") //TODOLANG
            case .ready: return L10n.tr("setupLab.a.second.before.the.agent.is.ready") //TODOLANG
            case .settled: return L10n.tr("setupLab.the.home.page.after.the.ready.card.is") //TODOLANG
            }
        }

        var time: TimeInterval {
            let began = SetupRehearsal.began
            switch self {
            case .launch: return 0
            case .connect: return SetupRehearsal.pairsAt - 1
            case .model: return SetupRehearsal.choosesAt - 2
            case .download: return SetupRehearsal.choosesAt + 3
            case .unpack: return began + 40
            case .boot: return began + 51
            case .agent: return began + 104
            case .plugins: return began + 226
            case .snapshot: return began + 386
            case .start: return began + SetupRehearsal.installs - 1
            case .ready: return began + SetupRehearsal.installs + SetupRehearsal.boots - 1.5
            case .settled: return began + SetupRehearsal.installs + SetupRehearsal.boots + 1
            }
        }
    }

    enum Trouble: String, CaseIterable {
        case offline
        case failed
        case declined
        case telegram
        case boot
        case signedOut

        var title: String {
            switch self {
            case .offline: return L10n.tr("setupLab.no.network") //TODOLANG
            case .failed: return L10n.tr("setupLab.setup.fails") //TODOLANG
            case .declined: return L10n.tr("setupLab.declined.in.telegram") //TODOLANG
            case .telegram: return L10n.tr("setupLab.wrong.telegram") //TODOLANG
            case .boot: return L10n.tr("setupLab.agent.won.t.start") //TODOLANG
            case .signedOut: return L10n.tr("setupLab.signed.out.of.chatgpt") //TODOLANG
            }
        }

        var symbol: String {
            switch self {
            case .offline: return "wifi.slash"
            case .failed: return "exclamationmark.triangle"
            case .declined: return "hand.raised"
            case .telegram: return "paperplane"
            case .boot: return "bolt.slash"
            case .signedOut: return "person.crop.circle.badge.xmark"
            }
        }

        var help: String {
            switch self {
            case .offline: return L10n.tr("setupLab.the.mac.is.offline.at.launch.the.setup") //TODOLANG
            case .failed: return L10n.tr("setupLab.the.install.stops.four.seconds.from.here") //TODOLANG
            case .declined: return L10n.tr("setupLab.telegram.asks.and.the.request.is.declined.five") //TODOLANG
            case .telegram: return L10n.tr("setupLab.only.a.telegram.without.dictator.support.is.on") //TODOLANG
            case .boot: return L10n.tr("setupLab.the.computer.is.ready.but.the.agent.fails") //TODOLANG
            case .signedOut: return L10n.tr("setupLab.a.set.up.agent.whose.chatgpt.sign.in") //TODOLANG
            }
        }
    }

    private struct Event {
        let at: TimeInterval
        let order: Int
        let tag: String
        let run: (SetupRehearsal) -> Void
    }

    static let speeds: [Double] = [1, 5, 20]
    static let speedTitles = ["1×", "5×", "20×"]
    nonisolated static let began: TimeInterval = 2.5
    nonisolated static let pairsAt: TimeInterval = 12
    nonisolated static let choosesAt: TimeInterval = 30
    nonisolated static let installs: TimeInterval = 393
    nonisolated static let boots: TimeInterval = 30
    private static let imageBytes: Int64 = 214_878_388
    private static let guestLines: [(TimeInterval, String)] = [
        (103, "provision: packages ready, kernel 6.12.48+deb13-arm64"),
        (104, "plugin toolbox: installing system packages"),
        (105, "provision: installing opencode"),
        (106, "provision: installing the agent (v0.22.7)"),
        (108, "plugin memory: installing the database"),
        (112, "provision: agent: uv ready"),
        (118, "provision: agent: prerequisites ok"),
        (150, "provision: agent: Hermes Agent cloned"),
        (170, "provision: opencode 1.19.5"),
        (178, "provision: opencode reaches the host proxy"),
        (185, "provision: agent: bootstrap Python ready"),
        (190, "provision: agent: Installing dependencies"),
        (200, "plugin memory: installing Hindsight"),
        (230, "plugin toolbox: installing python packages"),
        (270, "plugin memory: downloading the search models"),
        (285, "plugin toolbox: installed"),
        (320, "provision: agent: dependencies installed"),
        (326, "provision: agent: config prepared"),
        (330, "provision: agent: Building the hermes command"),
        (335, "plugin memory: testing"),
        (345, "plugin memory: ready with Hindsight 1.1.0"),
        (348, "plugin memory: installed"),
        (372, "provision: agent: app products and hermes command ready"),
        (376, "provision: Hermes Agent v0.22.7 (b200f5b)"),
        (377, "provision: warming up the API server while the network is up"),
        (385, "provision: API server ready"),
        (388, GuestScripts.provisionSucceeded)
    ]

    let controller = HarnessController.preview()
    let home = HomePageState()
    var celebrated = false
    var changed: () -> Void = {}
    private(set) var speed = 1
    private(set) var hands = true
    private(set) var take = 0

    private var state = HarnessController.PreviewState()
    private var origin = Date()
    private var elapsed: TimeInterval = 0
    private var events: [Event] = []
    private var order = 0
    private var timer: Timer?
    private var ticked: CFTimeInterval = 0
    private var published: CFTimeInterval = 0
    private var shown: CFTimeInterval = 0
    private var dirty = false
    private var urgent = false
    private var posted: String?
    private var offline = false
    private var declines = false
    private var stalls = false
    private var breaks = false

    init() {
        controller.rehearsal = self
        prepare(auto: hands)
        publish()
    }

    var now: Date {
        return origin.addingTimeInterval(elapsed)
    }

    var playing: Bool {
        return timer != nil
    }

    var finished: Bool {
        return events.isEmpty
    }

    var clock: String {
        return SetupTime.clock(elapsed)
    }

    var stage: String {
        if state.stopping {
            return L10n.tr("setupLab.stopping") //TODOLANG
        }
        switch state.phase {
        case .provisioning:
            let active = state.setup?.active.map(\.step.title) ?? []
            return active.isEmpty ? L10n.tr("harnessController.getting.ready") : active.joined(separator: ", ") //TODOLANG
        case .starting:
            return L10n.tr("harnessController.starting.the.agent") //TODOLANG
        case .installingPlugin:
            return L10n.tr("harnessController.installing.a.plugin") //TODOLANG
        case .ready:
            if state.signInEnded && !state.hasModelKey {
                return L10n.tr("setupLab.signed.out") //TODOLANG
            }
            return state.readyTip ? L10n.tr("dictationOnboardingView.ready") : state.working ? L10n.tr("setupLab.the.agent.is.thinking") : L10n.tr("harnessController.running") //TODOLANG
        case .failed:
            return L10n.tr("hUDLabView.failed") //TODOLANG
        case .stopped, .notProvisioned:
            if state.checkingNetwork {
                return L10n.tr("setupLab.checking.the.network") //TODOLANG
            }
            if state.pairingRequested {
                return L10n.tr("setupLab.telegram.is.asking") //TODOLANG
            }
            if state.setupBlocked != nil {
                return L10n.tr("setupLab.waiting.for.the.network") //TODOLANG
            }
            return state.provisioned ? L10n.tr("setupLab.the.computer.is.ready") : L10n.tr("setupLab.waiting") //TODOLANG
        }
    }

    func toggle() {
        if playing {
            pause()
        } else {
            if events.isEmpty {
                prepare(auto: hands)
                publish()
            }
            resume()
        }
        changed()
    }

    func restart() {
        prepare(auto: hands)
        publish()
        resume()
        changed()
    }

    func pause() {
        timer?.invalidate()
        timer = nil
    }

    func skip(_ seconds: TimeInterval) {
        advance(to: elapsed + seconds)
        publish()
        changed()
    }

    func setSpeed(_ index: Int) {
        guard SetupRehearsal.speeds.indices.contains(index) else { return }
        speed = index
        changed()
    }

    func setHands(_ value: Bool) {
        hands = value
        cancel("hands")
        if value {
            if !state.paired {
                after(2, "hands") { $0.pair() }
            }
            if !state.hasModelKey {
                after(6, "hands") { lab in
                    lab.adopt()
                    lab.ensureRunning()
                }
            }
            resume()
        }
        changed()
    }

    func jump(to scene: Scene) {
        prepare(auto: hands || scene.time > Scene.model.time)
        advance(to: scene.time)
        if scene == .settled {
            state.setup = nil
            settle()
        }
        publish()
        resume()
        changed()
    }

    func raise(_ trouble: Trouble) {
        switch trouble {
        case .offline:
            prepare(auto: hands)
            offline = true
        case .failed:
            prepare(auto: true)
            breaks = true
            advance(to: SetupRehearsal.began + 208)
        case .declined:
            prepare(auto: false)
            declines = true
            advance(to: 3)
            pair()
        case .telegram:
            prepare(auto: hands)
            let other = TelegramApp(url: URL(fileURLWithPath: "/Applications/Telegram Desktop.app"), bundleIdentifier: "com.tdesktop.Telegram", version: "6.2", build: "6002000", isHarness: false)
            state.telegramAppProblem = .notInstalled(others: [other])
        case .boot:
            prepare(auto: true)
            stalls = true
            advance(to: SetupRehearsal.began + SetupRehearsal.installs + SetupRehearsal.boots - 4)
        case .signedOut:
            prepare(auto: true)
            advance(to: Scene.settled.time)
            state.setup = nil
            state.readyTip = false
            state.signInEnded = true
            state.hasModelKey = false
        }
        publish()
        resume()
        changed()
    }

    func connect() {
        act {
            pair()
            post(L10n.tr("setupLab.telegram.would.come.forward.and.ask.you.to")) //TODOLANG
        }
    }

    func cancelPairing() {
        act {
            cancel("pair")
            state.pairingRequested = false
        }
    }

    func disconnect() {
        act {
            state.paired = false
            state.telegramConnected = false
        }
    }

    func chooseModel() {
        act {
            guard !state.hasModelKey else { return }
            adopt()
            post(L10n.tr("setupLab.the.app.opens.model.here.the.rehearsal.just")) //TODOLANG
            ensureRunning()
        }
    }

    func signIn(_ completion: @escaping (String?) -> Void) {
        act {
            after(3, "signin") { lab in
                lab.adopt()
                completion(nil)
                lab.ensureRunning()
            }
        }
    }

    func fixTelegram() {
        act {
            state.telegramAppProblem = nil
            if hands, !state.paired {
                after(3, "hands") { $0.pair() }
            }
        }
    }

    func provision(automatic: Bool) {
        act {
            check(automatic: automatic)
        }
    }

    func start() {
        act {
            boot()
        }
    }

    func stop() {
        act {
            guard state.running, !state.stopping else { return }
            state.firstSetup = false
            state.startsAfterSetup = false
            cancel("boot")
            cancel("work")
            state.working = false
            state.stopping = true
            after(2, "stop") { lab in
                lab.state.stopping = false
                lab.state.running = false
                lab.setPhase(.stopped)
            }
        }
    }

    func retry() {
        act {
            guard state.provisioned, state.setup?[.start].state == .failed else {
                check(automatic: false)
                return
            }
            guard canStart else {
                post(state.hasModelKey ? L10n.tr("harnessController.the.agent.can.t.start.right.now.try") : L10n.tr("harnessController.choose.a.model.first.in.model")) //TODOLANG
                return
            }
            if var setup = state.setup, !setup.isFinished, setup.isFailed {
                setup.recover()
                setup.begin(.start, L10n.tr("setupLab.booting.the.agent"), at: now) //TODOLANG
                state.setup = setup
            }
            boot()
        }
    }

    func reset() {
        act {
            guard !state.running else { return }
            cancel("provision")
            state.provisioned = false
            state.firstSetup = false
            state.startsAfterSetup = false
            state.readyTip = false
            state.setup = nil
            setPhase(.notProvisioned)
        }
    }

    func dismissSetup() {
        guard state.setup?.isFinished == true || state.setup?.isFailed == true else { return }
        state.setup = nil
        publish()
    }

    func dismissReady() {
        settle()
        publish()
        resume()
        changed()
    }

    private func act(_ change: () -> Void) {
        change()
        publish()
        if !events.isEmpty {
            resume()
        }
        changed()
    }

    private func prepare(auto: Bool) {
        take += 1
        events = []
        state = HarnessController.PreviewState()
        offline = false
        declines = false
        stalls = false
        breaks = false
        celebrated = false
        posted = nil
        origin = Date()
        elapsed = 0
        home.shown = 0
        home.shownFor = nil
        home.dismissFor = nil
        home.signingIn = false
        home.signInError = nil
        after(0.5, "provision") { $0.check(automatic: true) }
        if auto {
            after(SetupRehearsal.pairsAt, "hands") { $0.pair() }
            after(SetupRehearsal.choosesAt, "hands") { lab in
                lab.adopt()
                lab.ensureRunning()
            }
        }
    }

    private func resume() {
        guard timer == nil else { return }
        ticked = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let time = CACurrentMediaTime()
        let delta = min(time - ticked, 0.5)
        ticked = time
        advance(to: elapsed + delta * SetupRehearsal.speeds[speed])
        let fast = speed > 0
        if urgent || (dirty && time - published >= (fast ? 0.5 : HarnessController.visibleRefresh)) {
            publish()
        }
        if events.isEmpty {
            pause()
            shown = time
            changed()
        } else if time - shown >= (fast ? 0.25 : 1) {
            shown = time
            changed()
        }
    }

    private func after(_ delay: TimeInterval, _ tag: String, _ run: @escaping (SetupRehearsal) -> Void) {
        order += 1
        events.append(Event(at: elapsed + delay, order: order, tag: tag, run: run))
    }

    private func cancel(_ tag: String) {
        events.removeAll { $0.tag == tag }
    }

    private func advance(to target: TimeInterval) {
        while let next = events.filter({ $0.at <= target }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            events.removeAll { $0.order == next.order }
            elapsed = max(elapsed, next.at)
            next.run(self)
        }
        elapsed = max(elapsed, target)
    }

    private func publish() {
        if state.phase == .provisioning, let setup = state.setup {
            state.progress = max(state.progress ?? 0, setup.fraction(at: now))
        }
        if let message = state.message, message == posted, controller.message == nil {
            state.message = nil
        }
        posted = state.message
        controller.apply(state)
        dirty = false
        urgent = false
        published = CACurrentMediaTime()
    }

    private func post(_ text: String?) {
        state.message = text
        posted = nil
        urgent = true
    }

    private func setup(_ change: (inout SetupProgress) -> Void) {
        guard var setup = state.setup, !setup.isFinished else { return }
        change(&setup)
        state.setup = setup
        dirty = true
    }

    private func setPhase(_ phase: HarnessPhase, _ detail: String = "") {
        state.phase = phase
        state.detail = detail
        state.progress = nil
        if var setup = state.setup, !setup.isFinished, setup.isFailed, phase == .ready {
            setup.recover()
            setup.complete(at: now)
            state.setup = setup
        } else if var setup = state.setup, !setup.isFinished, !setup.isFailed {
            switch phase {
            case .starting:
                setup.begin(.start, L10n.tr("setupLab.booting.the.agent"), at: now) //TODOLANG
            case .installingPlugin:
                setup.begin(.start, detail, at: now)
            case .ready:
                setup.complete(at: now)
            case .failed:
                setup.failSetup(detail, at: now)
            case .stopped:
                if setup[.start].state == .active {
                    setup.begin(.start, L10n.tr("setupLab.clean.snapshot.saved"), at: now) //TODOLANG
                }
            case .notProvisioned, .provisioning:
                break
            }
            state.setup = setup
        }
        urgent = true
    }

    private var canStart: Bool {
        return HarnessController.mayStart(hasModelKey: state.hasModelKey, isProvisioned: state.provisioned, isRunning: state.running, movingStorage: false, phase: state.phase)
    }

    private func pair() {
        guard !state.paired, !state.pairingRequested, state.telegramAppProblem == nil else { return }
        state.pairingRequested = true
        state.pairingDeclined = false
        urgent = true
        after(5, "pair") { lab in
            lab.state.pairingRequested = false
            if lab.declines {
                lab.declines = false
                lab.state.pairingDeclined = true
            } else {
                lab.state.paired = true
                lab.state.telegramConnected = true
            }
            lab.urgent = true
        }
    }

    private func adopt() {
        let provider = LLMProviders.all.first(where: \.signIn) ?? LLMProviders.all[0]
        let model = provider.preferredModels.first ?? provider.defaultModel
        state.hasModelKey = true
        state.signInEnded = false
        state.provider = provider.id
        state.providerTitle = provider.title
        state.model = model
        state.accounts = LLMProviders.all.map { Harness.ModelAccount(provider: $0, connected: $0.id == provider.id, active: $0.id == provider.id, model: $0.id == provider.id ? model : nil, detail: nil) }
        urgent = true
    }

    private func ensureRunning() {
        guard state.hasModelKey else { return }
        if !state.provisioned {
            if state.phase != .provisioning {
                check(automatic: false)
            }
        } else if !state.running {
            boot()
        }
    }

    private func check(automatic: Bool) {
        guard !state.running, state.phase != .provisioning, !state.checkingNetwork else { return }
        state.checkingNetwork = true
        if !automatic {
            post(L10n.tr("harnessController.checking.the.network.before.setting.up.the.agent")) //TODOLANG
        }
        urgent = true
        after(2, "provision") { lab in
            lab.state.checkingNetwork = false
            if !automatic {
                lab.post(nil)
            }
            lab.urgent = true
            guard lab.offline else {
                lab.state.setupBlocked = nil
                lab.startProvisioning()
                return
            }
            if automatic {
                lab.state.setupBlocked = SetupNetwork.offlineMessage
                return
            }
            SettingsAlert.confirm(L10n.tr("harnessController.the.agent.s.computer.may.not.be.able"), SetupNetwork.offlineMessage, ok: L10n.tr("harnessController.start.anyway"), declined: { [weak lab] in //TODOLANG
                lab?.act {
                    lab?.post(SetupNetwork.offlineMessage)
                }
            }) { [weak lab] in
                lab?.act {
                    lab?.offline = false
                    lab?.state.setupBlocked = nil
                    lab?.startProvisioning()
                }
            }
        }
    }

    private func startProvisioning() {
        guard !state.running, state.phase != .provisioning else { return }
        let first = !state.provisioned
        state.firstSetup = first
        state.startsAfterSetup = first
        setPhase(.provisioning, L10n.tr("setupLab.downloading.debian"))
        var setup = SetupProgress(at: now)
        setup.begin(.download, L10n.tr("setupLab.checking.for.the.latest.debian.image"), at: now) //TODOLANG
        state.setup = setup
        after(1, "provision") { lab in
            lab.setup { $0.begin(.download, L10n.tr("setupLab.starting.the.download"), at: lab.now) } //TODOLANG
        }
        let ticks = 80
        for tick in 1 ... ticks {
            after(1.5 + Double(tick) * 0.5, "provision") { lab in
                lab.setup { $0.downloaded(SetupRehearsal.imageBytes * Int64(tick) / Int64(ticks), of: SetupRehearsal.imageBytes, at: lab.now) }
            }
        }
        after(42, "provision") { lab in
            lab.state.detail = L10n.tr("setupLab.unpacking.the.disk.image") //TODOLANG
            lab.setup {
                $0.finish(.download, at: lab.now)
                $0.begin(.unpack, L10n.tr("setupLab.decompressing.about.2.gb"), at: lab.now) //TODOLANG
            }
        }
        after(52, "provision") { lab in
            lab.state.detail = L10n.tr("setupLab.installing.packages")
            lab.setup { $0.finish(.unpack, at: lab.now) }
        }
        after(53, "provision") { lab in
            lab.setup { $0.begin(.boot, L10n.tr("setupLab.booting.debian.and.installing.system.packages"), at: lab.now) } //TODOLANG
        }
        for (offset, line) in SetupRehearsal.guestLines {
            after(offset, "provision") { lab in
                lab.setup { $0.apply(guestLine: line, at: lab.now) }
            }
        }
        if breaks {
            after(212, "provision") { $0.failProvisioning() }
        }
        after(SetupRehearsal.installs, "provision") { lab in
            lab.state.provisioned = true
            lab.setPhase(.stopped)
            if first {
                lab.state.readyTip = true
                lab.celebrated = false
            }
            if lab.canStart {
                lab.boot()
            } else {
                lab.state.startsAfterSetup = false
            }
        }
    }

    private func failProvisioning() {
        cancel("provision")
        breaks = false
        state.startsAfterSetup = false
        let error = HarnessError.provisioning(L10n.tr("setupLab.the.agent.s.installer.couldn.t.download.its"))
        setPhase(.failed, HarnessMessage.text(error))
        post(HarnessMessage.text(error))
    }

    private func boot() {
        guard canStart else { return }
        state.running = true
        setPhase(.starting, L10n.tr("setupLab.booting.the.vm"))
        after(SetupRehearsal.boots, "boot") { lab in
            if lab.stalls {
                lab.stalls = false
                lab.state.running = false
                lab.setPhase(.failed, L10n.tr("setupLab.the.agent.didn.t.answer.after.it.started"))
                return
            }
            lab.setPhase(.ready)
        }
    }

    private func settle() {
        state.readyTip = false
        celebrated = false
        urgent = true
        guard state.phase == .ready else { return }
        cancel("work")
        after(4, "work") { lab in
            lab.state.working = true
            lab.state.requestsToday += 1
            lab.urgent = true
        }
        after(14, "work") { lab in
            lab.state.working = false
            lab.urgent = true
        }
    }
}

enum SetupLabPage {
    @MainActor
    static func build(_ entries: inout SettingsEntries, _ lab: SetupRehearsal, _ invalidate: @escaping () -> Void) {
        entries.header(L10n.tr("section.setup.lab"), L10n.tr("setupLab.the.first.setup.played.on.the.real.home")) //TODOLANG
        let playing = lab.playing
        let status = playing ? L10n.tr("setupLab.playing.at", L10n.argument(SetupRehearsal.speedTitles[lab.speed])) : lab.finished ? L10n.tr("setupLab.finished") : L10n.tr("setupLab.paused") //TODOLANG
        entries.block([
            SettingsRowSpec("lab.transport", [lab.clock, lab.stage, status, lab.speed] as [AnyHashable], icon: (playing ? "play.fill" : "pause.fill", SettingsColors.accent), title: "\(lab.clock) · \(lab.stage)", subtitle: status, titleLines: 1, bold: true, accessory: .group([
                .choice(SetupRehearsal.speedTitles, selected: lab.speed, { lab.setSpeed($0) }),
                .button(L10n.tr("setupLab.restart"), destructive: false, enabled: true, { lab.restart() }), //TODOLANG
                .primary(playing ? L10n.tr("setupLab.pause") : lab.finished ? L10n.tr("setupLab.play.again") : L10n.tr("setupLab.play"), enabled: true, { lab.toggle() }) //TODOLANG
            ])),
            SettingsRowSpec("lab.hands", lab.hands, icon: ("hand.tap.fill", SettingsColors.violet), title: L10n.tr("setupLab.do.steps.1.and.2.for.me"), subtitle: L10n.tr("setupLab.telegram.is.connected.at.0.12.and.the"), accessory: .toggle(lab.hands, enabled: true, { lab.setHands($0) })) //TODOLANG
        ])
        entries.caption("lab.scenesCaption", L10n.tr("setupLab.jump.to.a.stage")) //TODOLANG
        entries.block([SettingsRowSpec("lab.scenes", 0, title: "", accessory: .chips(SetupRehearsal.Scene.allCases.map { scene in
            SettingsChip(title: scene.title, symbol: scene.symbol, on: false, help: scene.help, toggle: { lab.jump(to: scene) })
        }))])
        entries.caption("lab.troublesCaption", L10n.tr("setupLab.something.goes.wrong")) //TODOLANG
        entries.block([SettingsRowSpec("lab.troubles", 0, title: "", accessory: .chips(SetupRehearsal.Trouble.allCases.map { trouble in
            SettingsChip(title: trouble.title, symbol: trouble.symbol, on: false, help: trouble.help, toggle: { lab.raise(trouble) })
        }))])
        entries.caption("lab.homeCaption", L10n.tr("setupLab.home.as.a.new.user.sees.it")) //TODOLANG
        HomeSettingsPage.build(&entries, lab.controller, lab.home, { section, _ in
            if section == .model {
                lab.chooseModel()
            }
        }, invalidate)
    }
}
