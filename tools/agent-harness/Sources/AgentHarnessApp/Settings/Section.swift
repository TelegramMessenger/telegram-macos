import AppKit
import HarnessCore
import QuartzCore

enum Section: String, CaseIterable, Identifiable {
    case overview
    case dictation
    case plugins
    case model
    case computer
    case telegram
    case mac
    case secrets
    case memory
    case updates
    case activity
    case setupLab
    #if DEBUG
    case hudLab
    #endif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L10n.tr("section.home") //TODOLANG
        case .dictation: return L10n.tr("dictationPage.dictation") //TODOLANG
        case .plugins: return L10n.tr("homePage.plugins") //TODOLANG
        case .model: return L10n.tr("homePage.model") //TODOLANG
        case .computer: return L10n.tr("computerPage.computer") //TODOLANG
        case .telegram: return "Telegram" //TODOLANG
        case .mac: return "Mac" //TODOLANG
        case .secrets: return L10n.tr("homePage.secrets") //TODOLANG
        case .memory: return L10n.tr("computerPage.memory") //TODOLANG
        case .updates: return L10n.tr("section.updates") //TODOLANG
        case .activity: return L10n.tr("computerPage.activity") //TODOLANG
        case .setupLab: return L10n.tr("section.setup.lab") //TODOLANG
        #if DEBUG
        case .hudLab: return L10n.tr("hUDLabView.hud.lab") //TODOLANG
        #endif
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "house.fill"
        case .dictation: return "waveform"
        case .plugins: return "puzzlepiece.extension.fill"
        case .model: return "cpu.fill"
        case .computer: return "desktopcomputer"
        case .telegram: return "paperplane.fill"
        case .mac: return "macwindow"
        case .secrets: return "key.fill"
        case .memory: return "brain.head.profile.fill"
        case .updates: return "arrow.down.circle"
        case .activity: return "waveform.path.ecg"
        case .setupLab: return "testtube.2"
        #if DEBUG
        case .hudLab: return "circle.grid.3x3.fill"
        #endif
        }
    }

    var nsColor: NSColor {
        switch self {
        case .overview: return SettingsColors.accent
        case .dictation: return NSColor(red: 0.98, green: 0.45, blue: 0.25, alpha: 1)
        case .plugins: return SettingsColors.violet
        case .model: return SettingsColors.mint
        case .computer: return NSColor(red: 0.20, green: 0.68, blue: 0.78, alpha: 1)
        case .telegram: return NSColor(red: 0.16, green: 0.62, blue: 0.95, alpha: 1)
        case .mac: return .systemGray
        case .secrets: return SettingsColors.amber
        case .memory: return NSColor(red: 0.93, green: 0.40, blue: 0.62, alpha: 1)
        case .updates: return SettingsColors.accent
        case .activity: return SettingsColors.rose
        case .setupLab: return SettingsColors.violet
        #if DEBUG
        case .hudLab: return .systemOrange
        #endif
        }
    }

    static var groups: [(String?, [Section])] {
        let developer = developerSections
        return [
            (nil, [.overview, .dictation]),
            (L10n.tr("section.agent"), [.model, .computer, .plugins, .memory]), //TODOLANG
            (L10n.tr("section.permissions"), [.telegram, .mac, .secrets]), //TODOLANG
            (L10n.tr("section.other"), [.updates]), //TODOLANG
        ] + (developer.isEmpty ? [] : [(L10n.tr("section.developer"), developer)]) //TODOLANG
    }

    static let developerPagesKey = "developerPages"

    static var developerSections: [Section] {
        var sections: [Section] = UserDefaults.standard.bool(forKey: developerPagesKey) ? [.setupLab] : []
        #if DEBUG
        sections.append(.hudLab)
        #endif
        return sections
    }
}

@MainActor
enum SectionTiming {
    private static var started: (section: Section, at: CFTimeInterval, journal: Journal?)?
    private static var observer: CFRunLoopObserver?

    static func begin(_ requested: Section, from current: Section?, journal: Journal?) {
        let section = requested == .activity ? Section.computer : requested
        guard section != (current ?? .overview), started?.section != section else { return }
        started = (section, CACurrentMediaTime(), journal)
        guard observer == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000) { _, _ in
            MainActor.assumeIsolated {
                guard let started else { return }
                self.started = nil
                started.journal?.log("ui", "\(started.section.rawValue) shown in \(Int(((CACurrentMediaTime() - started.at) * 1000).rounded())) ms")
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }
}

struct SettingsSearch: Identifiable {
    let title: String
    let section: Section
    let focus: String?
    let keywords: String

    var id: String { "\(section.rawValue).\(title)" }

    static let entries: [SettingsSearch] = Section.allCases.filter { $0 != .activity && $0 != .setupLab }.map { SettingsSearch(title: $0.title, section: $0, focus: nil, keywords: "") } + [
        SettingsSearch(title: L10n.tr("section.activity.log"), section: .activity, focus: nil, keywords: L10n.tr("section.journal.history.events.log")), //TODOLANG
        SettingsSearch(title: L10n.tr("homePage.open.at.login"), section: .overview, focus: "home.openAtLogin", keywords: L10n.tr("section.launch.startup.start.boot.autostart.login.item.automatically")), //TODOLANG
        SettingsSearch(title: L10n.tr("homePage.keep.in.the.menu.bar.only"), section: .overview, focus: "home.menuBarOnly", keywords: L10n.tr("section.dock.icon.hide.status.bar.tray.background")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.update.the.agent.automatically"), section: .updates, focus: "updates.agentAuto", keywords: L10n.tr("section.hermes.version.upgrade.release.auto")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.install.dictator.updates.automatically"), section: .updates, focus: "updates.appAuto", keywords: L10n.tr("section.app.version.upgrade.check.sparkle.auto")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.dictation.shortcut"), section: .dictation, focus: "dictation.shortcut", keywords: L10n.tr("section.dictate.voice.speech.hotkey.hold.option.key.talk")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.dictation.language"), section: .dictation, focus: "dictation.language", keywords: L10n.tr("section.dictate.voice.speech.locale.transcribe")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.dictation.microphone"), section: .dictation, focus: "dictation.microphone", keywords: L10n.tr("section.dictate.mic.input.device.bluetooth.headset")), //TODOLANG
        SettingsSearch(title: L10n.tr("dictationOnboardingView.whisper.backup"), section: .dictation, focus: "dictation.whisper", keywords: L10n.tr("section.dictate.whisper.transcribe.vm.fallback")), //TODOLANG
        SettingsSearch(title: "tinyasr", section: .dictation, focus: "dictation.tinyasr", keywords: L10n.tr("section.dictate.tinyasr.russian.ukrainian.transcribe.vm.plugin.update")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.ai.model"), section: .model, focus: "model.model", keywords: L10n.tr("section.gpt.chatgpt.claude.provider.account.llm")), //TODOLANG
        SettingsSearch(title: L10n.tr("modelPage.daily.ai.requests"), section: .model, focus: "model.dailyLimit", keywords: L10n.tr("section.limit.usage.quota.requests.today")), //TODOLANG
        SettingsSearch(title: L10n.tr("modelPage.automatic.speed"), section: .model, focus: "model.speed", keywords: L10n.tr("section.fast.quick.thinking.reasoning.effort.priority")), //TODOLANG
        SettingsSearch(title: L10n.tr("modelPage.internet.access"), section: .model, focus: "model.internet", keywords: L10n.tr("section.network.web.online.offline")), //TODOLANG
        SettingsSearch(title: L10n.tr("modelPage.run.commands.without.asking"), section: .model, focus: "model.autoApprove", keywords: L10n.tr("section.approve.approval.auto.commands.vm")), //TODOLANG
        SettingsSearch(title: L10n.tr("modelPage.review.background.reports"), section: .model, focus: "model.reviewReports", keywords: L10n.tr("section.tasks.reports.review")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.remote.control.bot"), section: .telegram, focus: "telegram.botSwitch", keywords: L10n.tr("section.telegram.bot.botfather.token.phone.iphone.remote.pair")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.let.the.agent.use.telegram"), section: .telegram, focus: "telegram.access", keywords: L10n.tr("section.telegram.permissions.chats.messages.connected")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.full.access"), section: .telegram, focus: "telegram.fullAccess", keywords: L10n.tr("section.telegram.ask.confirm.actions")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.telegram.activity.log"), section: .telegram, focus: "telegram.activityLog", keywords: L10n.tr("section.telegram.history.audit.actions.sent.deleted.blocked.export")), //TODOLANG
        SettingsSearch(title: L10n.tr("memoryPage.deep.memory"), section: .memory, focus: "memory.deep", keywords: L10n.tr("section.hindsight.learn.patterns.remember")), //TODOLANG
        SettingsSearch(title: L10n.tr("memoryPage.learn.from.how.i.use.telegram"), section: .memory, focus: "memory.usage", keywords: L10n.tr("section.usage.habits.routines.tracking")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.saved.memories"), section: .memory, focus: "memory.list", keywords: L10n.tr("section.remember.forget.facts.profile")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.add.a.secret"), section: .secrets, focus: "secrets.add", keywords: L10n.tr("section.api.key.token.password.keychain")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.agent.desktop"), section: .computer, focus: nil, keywords: L10n.tr("section.screen.vm.linux.take.over.full.screen.display")), //TODOLANG
        SettingsSearch(title: L10n.tr("computerPage.virtual.machine"), section: .computer, focus: nil, keywords: L10n.tr("section.cpu.cpus.memory.ram.disk.size.resources.vm")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.mac.scripts"), section: .mac, focus: nil, keywords: L10n.tr("section.applescript.shortcuts.automation")), //TODOLANG
        SettingsSearch(title: L10n.tr("section.mcp.servers.and.plugins"), section: .plugins, focus: nil, keywords: L10n.tr("section.mcp.install.integrations.extensions.tools")), //TODOLANG
    ]

    @MainActor static func results(for query: String) -> [SettingsSearch] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        let done = HomeSettingsPage.setupDone(HarnessController.shared)
        return entries.filter { entry in
            guard done || (entry.focus != "home.menuBarOnly" && entry.focus != "home.openAtLogin") else { return false }
            let text = "\(entry.title) \(entry.section.title) \(entry.keywords)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}
