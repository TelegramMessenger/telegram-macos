import AppKit
import HarnessCore
import Observation
import TGUIKit

final class TelegramPageState {
    var activity = false
    var showAll = false
}

@MainActor
@Observable
final class TelegramActivityFeed {
    private(set) var snapshot = TelegramActivitySnapshot.empty
    @ObservationIgnored let urls: [URL]
    @ObservationIgnored private var stamp: [AnyHashable]?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var pending = false
    @ObservationIgnored var visible: () -> Bool = { true }

    init(urls: [URL]) {
        self.urls = urls
    }

    convenience init(url: URL) {
        self.init(urls: [url])
    }

    var watching: Bool {
        return timer != nil
    }

    func begin() {
        guard timer == nil else { return }
        reload(force: true)
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.visible() else { return }
                self.reload()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        timer?.invalidate()
        timer = nil
    }

    func reload(force: Bool = false) {
        guard !reading else {
            pending = pending || force
            return
        }
        let stamp: [AnyHashable] = urls.flatMap { url -> [AnyHashable] in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return [attributes?[.modificationDate] as? Date ?? .distantPast, attributes?[.size] as? Int ?? -1, (attributes?[.systemFileNumber] as? Int) ?? -1]
        }
        guard force || stamp != self.stamp else { return }
        reading = true
        let urls = self.urls
        Task.detached(priority: .utility) {
            let snapshot = TelegramActivityLog.read(urls)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.reading = false
                self.stamp = stamp
                if self.snapshot != snapshot {
                    self.snapshot = snapshot
                }
                if self.pending {
                    self.pending = false
                    self.reload(force: true)
                }
            }
        }
    }
}

enum TelegramActivityPage {
    static let pageSize = 60

    static func icon(_ outcome: TelegramActivityEntry.Outcome) -> (String, NSColor) {
        switch outcome {
        case .done: return ("checkmark", SettingsColors.mint)
        case .declined: return ("hand.raised.fill", .systemGray)
        case .blocked: return ("lock.fill", SettingsColors.amber)
        case .failed: return ("exclamationmark.triangle.fill", SettingsColors.rose)
        }
    }

    static func outcomeText(_ outcome: TelegramActivityEntry.Outcome) -> String? {
        switch outcome {
        case .done: return nil
        case .declined: return L10n.tr("telegramActivityPage.you.declined") //TODOLANG
        case .blocked: return L10n.tr("telegramActivityPage.blocked") //TODOLANG
        case .failed: return L10n.tr("hUDLabView.failed") //TODOLANG
        }
    }

    static func title(_ entry: TelegramActivityEntry, titles: [String: String]) -> String {
        let action = entry.action == TelegramBotSecurityLog.action ? L10n.tr("telegramActivityPage.bot.ignored") : titles[entry.action] ?? entry.action
        return entry.chat.map { "\(action) · \($0)" } ?? action
    }

    static func agentName(_ entry: TelegramActivityEntry, agents: [Int: String]) -> String {
        guard let id = entry.agent else { return L10n.tr("telegramActivityPage.assistant") } //TODOLANG
        return agents[id] ?? L10n.tr("telegramActivityPage.deleted.agent") //TODOLANG
    }

    static func subtitle(_ entry: TelegramActivityEntry, agents: [Int: String], time: (Date) -> String) -> String {
        let agent = entry.source == "bot" ? L10n.tr("telegramActivityPage.remote.control.bot") : agentName(entry, agents: agents)
        let origin = entry.source == "shortcut" ? L10n.tr("telegramActivityPage.shortcut", L10n.argument(agent)) : agent //TODOLANG
        let parts: [String?] = [time(entry.date), origin, outcomeText(entry.outcome), entry.detail.map { "\u{201C}\($0)\u{201D}" }]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func dayTitle(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: day)
    }

    @MainActor
    static func agents(_ controller: HarnessController) -> [Int: String] {
        return Dictionary((controller.harness?.agents?.visible ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, agents: [Int: String], _ feed: TelegramActivityFeed, _ state: TelegramPageState, _ invalidate: @escaping () -> Void) {
        let snapshot = feed.snapshot
        let total = snapshot.total
        let summary = total == 0 ? L10n.tr("telegramActivityPage.nothing.recorded.yet") : total == 1 ? L10n.tr("telegramActivityPage.1.action.recorded") : L10n.tr("telegramActivityPage.actions.recorded", total) //TODOLANG
        entries.row("activityLog", [total, snapshot.entries.first?.date] as [AnyHashable?], icon: ("list.bullet.rectangle.portrait.fill", Section.telegram.nsColor), title: L10n.tr("settingsTips.activity.log"), subtitle: summary, accessory: .group([ //TODOLANG
            .button(L10n.tr("telegramActivityPage.export"), destructive: false, enabled: total > 0, { export(feed) }), //TODOLANG
            .button(L10n.tr("computerPage.clear"), destructive: true, enabled: total > 0, { clear(feed) }) //TODOLANG
        ]), position: .single)
        entries.note("activityNote", L10n.tr("telegramActivityPage.every.message.edit.deletion.and.other.change.your")) //TODOLANG
        guard !snapshot.entries.isEmpty else { return }

        let titles = TelegramSettingsPage.titles.mapValues(\.0)
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short
        let shown = state.showAll ? snapshot.entries : Array(snapshot.entries.prefix(pageSize))
        var ordinal = total
        for (day, items) in TelegramActivityLog.days(shown) {
            entries.caption("day.\(Int(day.timeIntervalSince1970))", dayTitle(day))
            entries.block(items.map { entry in
                ordinal -= 1
                return SettingsRowSpec("entry.\(ordinal)", [entry.date, entry.action, entry.outcome.rawValue, entry.agent.flatMap { agents[$0] }] as [AnyHashable?], icon: icon(entry.outcome), title: title(entry, titles: titles), subtitle: subtitle(entry, agents: agents, time: timeFormatter.string(from:)), titleLines: 1)
            })
        }
        let hidden = snapshot.entries.count - shown.count
        if hidden > 0 {
            entries.caption("activityMoreCaption", " ")
            entries.row("activityMore", hidden, title: L10n.tr("telegramActivityPage.earlier", hidden), accessory: .button(L10n.tr("memoryPage.show.all"), destructive: false, enabled: true, { //TODOLANG
                state.showAll = true
                invalidate()
            }), position: .single)
        } else if total > snapshot.entries.count {
            entries.note("activityOlder", L10n.tr("telegramActivityPage.the.latest.are.shown.export.the.log.to", L10n.argument(snapshot.entries.count), L10n.argument(total))) //TODOLANG
        }
    }

    @MainActor
    private static func export(_ feed: TelegramActivityFeed) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Agent Activity.jsonl" //TODOLANG
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: SettingsWindow.present()) { response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                try TelegramActivityLog.export(feed.urls, to: destination)
            } catch {
                SettingsAlert.confirm(L10n.tr("telegramActivityPage.the.log.couldn.t.be.exported"), error.localizedDescription, ok: L10n.tr("pluginsPage.ok"), cancel: L10n.tr("settingsAbout.close")) {} //TODOLANG
            }
        }
    }

    @MainActor
    private static func clear(_ feed: TelegramActivityFeed) {
        SettingsAlert.confirm(L10n.tr("telegramActivityPage.clear.the.activity.log"), L10n.tr("telegramActivityPage.the.record.of.everything.agents.changed.in.telegram"), ok: L10n.tr("computerPage.clear"), destructive: true) { //TODOLANG
            try? TelegramActivityLog.clear(feed.urls)
            feed.reload(force: true)
        }
    }
}
