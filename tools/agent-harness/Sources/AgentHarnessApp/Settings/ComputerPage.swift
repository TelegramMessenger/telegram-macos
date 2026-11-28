import AppKit
import HarnessCore
import TGUIKit

enum ComputerTab: String, CaseIterable {
    case overview
    case desktop
    case activity

    var title: String {
        switch self {
        case .overview: return L10n.tr("computerPage.overview") //TODOLANG
        case .desktop: return L10n.tr("computerPage.desktop") //TODOLANG
        case .activity: return L10n.tr("computerPage.activity") //TODOLANG
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .desktop: return "display"
        case .activity: return "waveform.path.ecg"
        }
    }
}

final class ComputerPageState {
    var resources = HarnessResources(HarnessConfig.default)
    var base: HarnessResources?
    var command = ""
    var commandRevision = 0
    var packages = ""
    var pip = false
    var filter = ""
    var problemsOnly = false
    var sharing = false
}

enum ComputerSettingsPage {
    static let problemWords = ["error", "failed", "crashed", "declined", "dropped", "not answer", "isn't responding", "warning", "restarting"] //TODOLANG

    static func transcript(_ entry: ConsoleEntry) -> String {
        let status = entry.code.map { $0 == 0 ? "" : "\n[exit \($0)]" } ?? "\n…" //TODOLANG
        return "$ \(entry.command)\n\(entry.output.trimmingCharacters(in: .newlines))\(status)" //TODOLANG
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .memory)
    }

    static func memoryDetail(_ stats: VMStats) -> String {
        let used = L10n.tr("computerPage.of", L10n.argument(bytes(stats.memoryTotal - stats.memoryAvailable)), L10n.argument(bytes(stats.memoryTotal)))
        let swapped = stats.swapTotal - stats.swapFree
        guard stats.swapTotal > 0, swapped > 0 else {
            return used
        }
        return used + L10n.tr("computer.memory.compressed", bytes(swapped)) //TODOLANG
    }

    static func duration(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = L10n.formatLocale()
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds < 60 ? [.second] : seconds < 3600 ? [.minute] : seconds < 86400 ? [.hour, .minute] : [.day, .hour]
        formatter.maximumUnitCount = 2
        return formatter.string(from: TimeInterval(max(0, seconds))) ?? L10n.argument(seconds)
    }

    private static let suggestions = ["ls -la ~/work", "df -h /", "free -h", "ps -u hermes -o pid,etime,args", "tail -n 50 ~/.hermes/logs/*.log"] //TODOLANG

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, anchor: @escaping () -> NSView?, _ invalidate: @escaping () -> Void) {
        var menu = [
            SettingsMenuAction(title: L10n.tr("desktopView.restart.vm"), enabled: controller.isRunning, action: { controller.ensureRunning(restart: true) }), //TODOLANG
            SettingsMenuAction(title: controller.isProvisioned ? L10n.tr("computerPage.rebuild.vm") : L10n.tr("computerPage.set.up.vm"), enabled: !controller.isBusy && !controller.isRunning, action: { controller.provision() }) //TODOLANG
        ]
        if controller.isProvisioned {
            menu += [.separator, SettingsMenuAction(title: L10n.tr("computerPage.remove.vm"), enabled: !controller.isBusy && !controller.removingVM && controller.storageProgress == nil, destructive: true, action: { controller.removeVM() })] //TODOLANG
        }
        let menuKey: [AnyHashable] = [controller.isRunning, controller.isBusy, controller.isProvisioned, controller.removingVM, controller.storageProgress == nil]
        let header = SettingsAccessory.more(menu)
        entries.add("header", menuKey) { SettingsHeaderItem($0, id: $1, title: L10n.tr("computerPage.computer"), subtitle: L10n.tr("computerPage.the.agent.s.own.linux.computer.watch.it"), icon: SettingsTheme.icon(Section.computer.symbol, Section.computer.nsColor), accessory: header) } //TODOLANG
        let tabs = ComputerTab.allCases
        entries.tabs("tabs", tabs.map(\.title), selected: tabs.firstIndex(of: controller.computerTab) ?? 0) { index in
            controller.computerTab = tabs[index]
        }
        switch controller.computerTab {
        case .overview:
            overview(&entries, controller, state, invalidate)
        case .desktop:
            if !controller.installedPlugins.contains(HarnessPlugins.desktopId) {
                desktopOffer(&entries, controller)
            }
        case .activity:
            activity(&entries, controller, state, anchor: anchor, invalidate)
        }
    }

    @MainActor
    private static func desktopOffer(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let plugin = HarnessPlugins.plugin(id: HarnessPlugins.desktopId)
        let installing = controller.installingPlugin == HarnessPlugins.desktopId
        let waiting = controller.waitingToInstall == HarnessPlugins.desktopId
        let ready = controller.isProvisioned && controller.installingPlugin == nil && controller.phase != .provisioning && (controller.paths?.imageVersion ?? 0) >= GuestScripts.imageVersion
        var accessory = SettingsAccessory.none
        var progress = L10n.tr("computerPage.a.light.linux.desktop.inside.the.vm.watch") //TODOLANG
        if installing {
            accessory = .spinner
            progress = controller.detail.isEmpty ? L10n.tr("computerPage.installing") : controller.detail //TODOLANG
        } else if waiting {
            accessory = .spinner
            progress = L10n.tr("computerPage.waiting.for.the.agent.to.finish.what.it") //TODOLANG
        } else if let plugin {
            accessory = .primary(L10n.tr("computerPage.install.desktop"), enabled: ready, { controller.install(plugin) }) //TODOLANG
        }
        entries.gap("desktopGap", 8)
        entries.block([SettingsRowSpec("desktopOffer", [installing, waiting, ready, progress] as [AnyHashable], icon: ("display", SettingsColors.accent), title: L10n.tr("computerPage.give.the.agent.a.desktop"), subtitle: progress, bold: true, accessory: accessory)]) //TODOLANG
        if !ready, !installing, !waiting {
            entries.note("desktopBlocked", controller.isProvisioned ? L10n.tr("computerPage.available.once.the.vm.finishes.what.it.s") : L10n.tr("computerPage.set.up.the.vm.first.on.home")) //TODOLANG
        }
        entries.caption("desktopFeatures", L10n.tr("computerPage.what.you.get")) //TODOLANG
        entries.block([
            SettingsRowSpec("desktopWatch", 0, icon: ("eye.fill", SettingsColors.mint), title: L10n.tr("computerPage.watch.it.work"), subtitle: L10n.tr("computerPage.see.every.page.and.app.the.agent.opens")), //TODOLANG
            SettingsRowSpec("desktopTakeOver", 0, icon: ("hand.point.up.left.fill", SettingsColors.amber), title: L10n.tr("computerPage.take.over"), subtitle: L10n.tr("computerPage.log.in.solve.a.captcha.or.fix.something")), //TODOLANG
            SettingsRowSpec("desktopBrowser", 0, icon: ("safari.fill", SettingsColors.accent), title: L10n.tr("computerPage.real.browser"), subtitle: L10n.tr("computerPage.chromium.for.sites.that.need.javascript.sign.ups")), //TODOLANG
            SettingsRowSpec("desktopSandbox", 0, icon: ("lock.shield.fill", SettingsColors.violet), title: L10n.tr("computerPage.still.sandboxed"), subtitle: L10n.tr("computerPage.everything.stays.inside.the.vm.away.from.your")) //TODOLANG
        ])
        entries.note("desktopSize", L10n.tr("computerPage.xfce.chromium.file.manager.and.terminal.about.mb", L10n.argument(plugin?.downloadMB ?? 700))) //TODOLANG
    }

    @MainActor
    private static func activity(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, anchor: @escaping () -> NSView?, _ invalidate: @escaping () -> Void) {
        entries.search("activityFilter", placeholder: L10n.tr("computerPage.filter.the.log"), text: state.filter, key: state.sharing, accessory: .buttons([ //TODOLANG
                SettingsInputButton(title: L10n.tr("computerPage.copy"), submits: false) { _ in //TODOLANG
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shown(controller.activityLog.text, state), forType: .string)
                    controller.message = L10n.tr("computerPage.copied.the.log") //TODOLANG
                    return false
                },
                SettingsInputButton(title: L10n.tr("computerPage.show.in.finder"), submits: false) { _ in //TODOLANG
                    controller.revealLog()
                    return false
                },
                SettingsInputButton(title: state.sharing ? L10n.tr("computerPage.preparing") : L10n.tr("computerPage.share.diagnostics"), submits: false) { _ in //TODOLANG
                    guard !state.sharing else { return false }
                    HarnessController.confirmDiagnostics {
                        guard !state.sharing else { return }
                        state.sharing = true
                        invalidate()
                        controller.makeDiagnostics { url in
                            state.sharing = false
                            invalidate()
                            if let view = anchor() {
                                DiagnosticsSharer.shared.share(url, from: view)
                            }
                        }
                    }
                    return false
                }
        ])) { text in
            state.filter = text
            invalidate()
        }
        entries.block([
            SettingsRowSpec("problemsOnly", state.problemsOnly, title: L10n.tr("computerPage.problems.only"), accessory: .toggle(state.problemsOnly, enabled: true, { value in //TODOLANG
                state.problemsOnly = value
                invalidate()
            }))
        ])
        entries.gap("activityBottom", 8)
    }

    static func shown(_ text: String, _ state: ComputerPageState) -> String {
        let query = state.filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty || state.problemsOnly else {
            return text
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            (query.isEmpty || line.localizedCaseInsensitiveContains(query)) && (!state.problemsOnly || problemWords.contains { line.localizedCaseInsensitiveContains($0) })
        }
        return lines.isEmpty ? L10n.tr("computerPage.nothing.matches") : lines.joined(separator: "\n") //TODOLANG
    }

    @MainActor
    private static func overview(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, _ invalidate: @escaping () -> Void) {
        if state.base != controller.resources {
            state.base = controller.resources
            state.resources = controller.resources
        }
        if controller.lockdown {
            entries.gap("lockdownGap", 8)
            let lines = [L10n.tr("computerPage.turned.on.in.telegram.settings.privacy.and.security")] + LockdownPolicy.localizedDisabledSummary.map { "–  \($0)" } //TODOLANG
            entries.block([SettingsRowSpec("lockdown", 0, icon: ("lock.shield.fill", SettingsColors.violet), title: L10n.tr("computerPage.lockdown.mode.is.on"), subtitle: lines.joined(separator: "\n"), bold: true)]) //TODOLANG
        }
        usage(&entries, controller)
        machine(&entries, controller, state, invalidate)
        diskCopies(&entries, controller)
        console(&entries, controller, state, invalidate)
        processes(&entries, controller, invalidate)
        software(&entries, controller, state, invalidate)
        evals(&entries, controller)
        entries.gap("bottom", 24)
    }

    @MainActor
    private static func usage(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let stats = controller.vmStats
        let cpu = stats.map { min(1, $0.load / Double(max($0.cpus, 1))) }
        let memory = stats.map { $0.memoryTotal > 0 ? 1 - Double($0.memoryAvailable) / Double($0.memoryTotal) : 0 }
        let disk = stats.map { $0.diskTotal > 0 ? 1 - Double($0.diskFree) / Double($0.diskTotal) : 0 }
        let rows: [(String, String, NSColor, String, Double?, String?)] = [
            ("cpu", "cpu.fill", SettingsColors.mint, "CPU", cpu, stats.map { L10n.tr("computerPage.1f.load.d.cores", $0.load, $0.cpus) }), //TODOLANG
            ("memory", "memorychip.fill", SettingsColors.violet, L10n.tr("computerPage.memory"), memory, stats.map { memoryDetail($0) }), //TODOLANG
            ("disk", "internaldrive.fill", SettingsColors.amber, L10n.tr("computerPage.disk"), disk, stats.map { L10n.tr("computerPage.of", L10n.argument(bytes($0.diskTotal - $0.diskFree)), L10n.argument(bytes($0.diskTotal))) }) //TODOLANG
        ]
        entries.caption("usageCaption", L10n.tr("computerPage.usage")) //TODOLANG
        entries.block(rows.map { id, symbol, color, title, value, detail in
            SettingsRowSpec("usage.\(id)", [value.map { Int($0 * 100) }, detail] as [AnyHashable?], icon: (symbol, color), title: title, subtitle: detail ?? "–", titleLines: 1, accessory: .meter(value, color))
        })
        if let error = controller.vmStatsError {
            entries.error("usageNote", error)
        } else if let stats {
            entries.note("usageNote", L10n.tr("computerPage.up.updates.every.5.seconds", L10n.argument(duration(stats.uptime)))) //TODOLANG
        }
    }

    @MainActor
    private static func machine(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, _ invalidate: @escaping () -> Void) {
        let limits = HarnessResources.limits
        let resources = state.resources
        let change = { (update: (inout HarnessResources) -> Void) in
            update(&state.resources)
            invalidate()
        }
        var rows = [
            SettingsRowSpec("vm", controller.diskUsedGB, icon: ("slider.horizontal.3", SettingsColors.mint), title: L10n.tr("computerPage.virtual.machine"), subtitle: controller.diskUsedGB > 0 ? L10n.tr("computerPage.the.disk.uses.gb.now.and.can.only", L10n.argument(String(format: "%.1f", controller.diskUsedGB))) : L10n.tr("computerPage.its.disk.can.only.grow.never.shrink"), bold: true), //TODOLANG
            SettingsRowSpec("cpus", resources.cpus, title: "CPUs", subtitle: L10n.tr("computerPage.of", L10n.argument(resources.cpus), L10n.argument(limits.cpus)), accessory: .stepper(resources.cpus, 1 ... limits.cpus, step: 1, { value in change { $0.cpus = value } })), //TODOLANG
            SettingsRowSpec("memoryGB", resources.memoryMB, title: L10n.tr("computerPage.memory"), subtitle: L10n.tr("computerPage.gb", L10n.argument(resources.memoryMB / 1024)), accessory: .stepper(Int(resources.memoryMB / 1024), 2 ... Int(limits.memoryMB / 1024), step: 1, { value in change { $0.memoryMB = UInt64(value) * 1024 } })), //TODOLANG
            SettingsRowSpec("diskGB", [resources.diskGB, controller.resources.diskGB], title: L10n.tr("computerPage.disk"), subtitle: L10n.tr("computerPage.gb", L10n.argument(resources.diskGB)), accessory: .stepper(Int(resources.diskGB), Int(controller.resources.diskGB) ... max(512, Int(controller.resources.diskGB)), step: 8, { value in change { $0.diskGB = UInt64(value) } })) //TODOLANG
        ]
        var storageButtons: [SettingsAccessory] = []
        let moving = controller.storageProgress != nil
        if controller.storage?.isExternal == true {
            storageButtons.append(.button(L10n.tr("computerPage.use.this.mac"), destructive: false, enabled: !moving, { controller.moveStorage(to: nil) })) //TODOLANG
        }
        storageButtons.append(.button(L10n.tr("computerPage.change"), destructive: false, enabled: !moving, { controller.chooseStorage() })) //TODOLANG
        let storage = storageDetail(controller)
        rows.append(SettingsRowSpec("storage", [storage, moving, controller.storage?.isExternal == true] as [AnyHashable], title: L10n.tr("computerPage.storage"), subtitle: storage, accessory: .group(storageButtons))) //TODOLANG
        if let progress = controller.storageProgress {
            rows.append(SettingsRowSpec("storageProgress", Int(progress * 1000), title: "", accessory: .progress(progress, SettingsColors.accent)))
        }
        if resources != controller.resources {
            rows.append(SettingsRowSpec("resourcesActions", "\(resources)", title: "", accessory: .group([
                .button(L10n.tr("computerPage.revert"), destructive: false, enabled: true, { //TODOLANG
                    state.resources = controller.resources
                    invalidate()
                }),
                .primary(L10n.tr("computerPage.apply.restart"), enabled: true, { controller.applyResources(resources) }) //TODOLANG
            ])))
        }
        entries.gap("vmGap", 8)
        entries.section("computer.vm", rows, summary: machineSummary(controller, resources), invalidate)
    }

    @MainActor
    private static func diskCopies(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let copies = controller.diskCopies
        guard !copies.isEmpty else {
            return
        }
        let busy = controller.diskCopyBusy || controller.storageProgress != nil || controller.removingVM
        let updating = controller.agentUpdateStep != nil
        let rows = copies.map { copy -> SettingsRowSpec in
            var buttons: [SettingsAccessory] = []
            if copy.canPutBack {
                buttons.append(.button(L10n.tr("computerPage.put.back"), destructive: false, enabled: !busy && !updating, { controller.putBackDiskCopy(copy) })) //TODOLANG
            }
            buttons.append(.button(L10n.tr("computerPage.remove.disk"), destructive: true, enabled: !busy && !(copy.kind == .beforeUpdate && updating), { controller.removeDiskCopy(copy) })) //TODOLANG
            return SettingsRowSpec("diskCopy.\(copy.url.lastPathComponent)", [copy, busy, updating] as [AnyHashable], icon: ("externaldrive.fill", SettingsColors.amber), title: diskCopyTitle(copy), subtitle: diskCopySubtitle(copy), accessory: .group(buttons))
        }
        entries.caption("diskCopiesCaption", L10n.tr("computerPage.saved.disks")) //TODOLANG
        entries.block(rows)
        entries.note("diskCopiesNote", L10n.tr("computerPage.when.the.agent.s.computer.can.t.start.dictator")) //TODOLANG
    }

    static func diskCopyTitle(_ copy: VMDiskCopy) -> String {
        switch copy.kind {
        case .beforeReset:
            return L10n.tr("computerPage.disk.from.before.a.reset") //TODOLANG
        case .beforeUpdate:
            return L10n.tr("computerPage.disk.from.before.an.agent.update") //TODOLANG
        case .other:
            return copy.url.lastPathComponent
        }
    }

    static func diskCopySubtitle(_ copy: VMDiskCopy) -> String {
        let saved = L10n.tr("computerPage.saved.on.disk", L10n.argument(HarnessController.diskCopyDate(copy.kept)), L10n.argument(VMStorage.bytes(copy.allocatedBytes))) //TODOLANG
        let removal: String
        switch copy.kind {
        case .beforeReset:
            removal = L10n.tr("computerPage.removed.automatically.on", L10n.argument(HarnessController.diskCopyDate(copy.removesAt ?? copy.kept))) //TODOLANG
        case .beforeUpdate:
            removal = L10n.tr("computerPage.removed.once.the.updated.agent.answers.or.on", L10n.argument(HarnessController.diskCopyDate(copy.removesAt ?? copy.kept))) //TODOLANG
        case .other:
            removal = L10n.tr("computerPage.not.removed.automatically") //TODOLANG
        }
        return saved + "\n" + removal
    }

    @MainActor
    private static func machineSummary(_ controller: HarnessController, _ resources: HarnessResources) -> String {
        if let progress = controller.storageProgress {
            return L10n.tr("computerPage.moving.its.files", L10n.argument(Int(progress * 100))) //TODOLANG
        }
        if case .missing = controller.storage?.availability {
            return storageDetail(controller)
        }
        let summary = L10n.tr("computerPage.gb.memory.gb.disk", L10n.argument(resources.cpus), L10n.argument(resources.cpus == 1 ? "CPU" : "CPUs"), L10n.argument(resources.memoryMB / 1024), L10n.argument(resources.diskGB)) //TODOLANG
        return resources == controller.resources ? summary : summary + L10n.tr("computerPage.not.applied.yet") //TODOLANG
    }

    @MainActor
    private static func storageDetail(_ controller: HarnessController) -> String {
        guard let storage = controller.storage else {
            return "…"
        }
        if case let .missing(volume) = storage.availability {
            return L10n.tr("computerPage.isn.t.connected", L10n.argument(volume), L10n.argument(storage.location.path)) //TODOLANG
        }
        let place = storage.isExternal ? (storage.volumeName ?? storage.location.path) : L10n.tr("computerPage.this.mac") //TODOLANG
        let free = storage.freeBytes.map { L10n.tr("computerPage.free", L10n.argument(VMStorage.bytes($0))) } ?? "" //TODOLANG
        return L10n.tr("computerPage.used", L10n.argument(place), L10n.argument(VMStorage.bytes(storage.usedBytes)), L10n.argument(free)) //TODOLANG
    }

    @MainActor
    private static func console(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, _ invalidate: @escaping () -> Void) {
        let busy = controller.consoleBusy
        let running = controller.isRunning
        var rows = [SettingsRowSpec("console", controller.console.isEmpty, icon: ("terminal.fill", .systemGray), title: L10n.tr("computerPage.take.over"), subtitle: L10n.tr("computerPage.run.commands.in.the.vm.as.the.agent"), bold: true, accessory: controller.console.isEmpty ? .none : .button(L10n.tr("computerPage.clear"), destructive: false, enabled: true, { controller.console = [] }))] //TODOLANG
        if !controller.console.isEmpty {
            let transcript = controller.console.map(transcript).joined(separator: "\n\n")
            rows.append(SettingsRowSpec("consoleLog", transcript, title: "", accessory: .log(transcript)))
        }
        rows.append(SettingsRowSpec("consoleInput", state.commandRevision, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("computerPage.command"), text: state.command, change: { state.command = $0 })], [SettingsInputButton(title: L10n.tr("computerPage.run")) { values in //TODOLANG
            guard !controller.consoleBusy, controller.isRunning, let command = values.first, !command.isEmpty else { return false }
            controller.runInVM(command)
            state.command = ""
            return true
        }])))
        rows.append(SettingsRowSpec("consoleSuggestions", 0, title: "", accessory: .chips(suggestions.map { suggestion in
            SettingsChip(title: suggestion, symbol: "terminal", on: false, help: suggestion) {
                state.command = suggestion
                state.commandRevision += 1
                invalidate()
            }
        })))
        entries.gap("consoleGap", 8)
        entries.section("computer.console", rows, invalidate)
    }

    @MainActor
    private static func processes(_ entries: inout SettingsEntries, _ controller: HarnessController, _ invalidate: @escaping () -> Void) {
        let all = controller.vmStats?.processes ?? []
        let list = Array(all.filter { !$0.isService }.prefix(12))
        let services = all.filter(\.isService)
        var rows = [SettingsRowSpec("processes", 0, icon: ("list.bullet.rectangle.fill", SettingsColors.accent), title: L10n.tr("computerPage.running.now"), bold: true, accessory: .text(L10n.tr("computerPage.processes.byCPU")))] //TODOLANG
        if list.isEmpty {
            rows.append(SettingsRowSpec("processesEmpty", controller.vmStats == nil, title: controller.vmStats == nil ? L10n.tr("computerPage.waiting.for.the.vm") : L10n.tr("computerPage.the.agent.isn.t.running.anything.of.its"))) //TODOLANG
        }
        for process in list {
            let detail = "\(L10n.percent(process.cpu / 100)) CPU · \(bytes(process.memory)) · \(duration(process.seconds))" //TODOLANG
            let stopping = controller.stoppingProcesses.contains(process.pid)
            rows.append(SettingsRowSpec("process.\(process.pid)", [process.command, detail, stopping] as [AnyHashable], title: process.command, subtitle: detail, titleLines: 1, accessory: stopping ? .spinner : .button(L10n.tr("computerPage.stop"), destructive: false, enabled: true, { controller.stopProcess(process.pid) }))) //TODOLANG
        }
        let summary: String
        if controller.vmStats == nil {
            summary = L10n.tr("computerPage.waiting.for.the.vm") //TODOLANG
        } else if list.isEmpty {
            summary = L10n.tr("computerPage.nothing.of.the.agent.s.own") //TODOLANG
        } else {
            summary = L10n.tr("computerPage.cpu", L10n.argument(L10n.tr("common.process.count", list.count)), L10n.argument(String(format: "%.0f%%", list.map(\.cpu).reduce(0, +))), L10n.argument(bytes(list.map(\.memory).reduce(0, +)))) //TODOLANG
        }
        entries.gap("processesGap", 8)
        entries.section("computer.processes", rows, summary: summary, invalidate)
        if !services.isEmpty, SettingsSections.isOpen("computer.processes") {
            entries.note("servicesNote", L10n.tr("computerPage.plus.dictator.services.cpu.use.restart.vm.to", L10n.argument(services.count), L10n.argument(String(format: "%.0f%%", services.map(\.cpu).reduce(0, +))), L10n.argument(bytes(services.map(\.memory).reduce(0, +))))) //TODOLANG
        }
    }

    @MainActor
    private static func software(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ComputerPageState, _ invalidate: @escaping () -> Void) {
        let added = controller.extras.apt.map { "\($0) (apt)" } + controller.extras.pip.map { "\($0) (pip)" }
        var rows = [SettingsRowSpec("software", 0, icon: ("shippingbox.fill", SettingsColors.violet), title: L10n.tr("computerPage.software"), subtitle: L10n.tr("computerPage.installed.into.the.vm.s.base.image.so"), bold: true)] //TODOLANG
        if !added.isEmpty {
            rows.append(SettingsRowSpec("softwareAdded", added, title: L10n.tr("computerPage.added"), subtitle: added.joined(separator: " · "))) //TODOLANG
        }
        rows.append(SettingsRowSpec("softwareKind", state.pip, title: L10n.tr("computerPage.packages.from"), accessory: .choice(["Debian", "Python"], selected: state.pip ? 1 : 0, { index in //TODOLANG
            state.pip = index == 1
            invalidate()
        })))
        rows.append(SettingsRowSpec("softwareInput", state.pip, title: "", accessory: .input([SettingsField(placeholder: state.pip ? L10n.tr("computerPage.e.g.yfinance.openai") : L10n.tr("computerPage.e.g.nodejs.sqlite3"), text: state.packages, change: { state.packages = $0 })], [SettingsInputButton(title: L10n.tr("computerPage.install")) { values in //TODOLANG
            let names = (values.first ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            guard !names.isEmpty else { return false }
            controller.installSoftware(names, pip: state.pip)
            state.packages = ""
            return true
        }])))
        entries.gap("softwareGap", 8)
        entries.section("computer.software", rows, summary: added.isEmpty ? L10n.tr("computerPage.add.debian.or.python.packages.to.the.vm") : L10n.tr("computer.software.added", added.count, added.joined(separator: " · ")), invalidate) //TODOLANG
        if SettingsSections.isOpen("computer.software") {
            entries.note("softwareNote", L10n.tr("computerPage.the.vm.restarts.once.the.agent.is.idle")) //TODOLANG
        }
    }

    @MainActor
    private static func evals(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        var lines: [String] = []
        if let run = controller.lastEval {
            lines.append(L10n.tr("computerPage.passed.median", L10n.argument(run.passed), L10n.argument(run.counted.count), L10n.argument(EvalRun.format(run.medianSeconds)), L10n.argument(run.date.formatted(date: .abbreviated, time: .shortened))))
            lines += run.counted.filter { !$0.passed }.map { "✗ \($0.id): \($0.failures.joined(separator: "; "))" } //TODOLANG
            lines += controller.evalRegressions.map { "↓ \($0)" } //TODOLANG
        } else {
            lines.append(L10n.tr("computerPage.run.a.fixed.set.of.read.only.tasks")) //TODOLANG
        }
        if let evaluating = controller.evaluating {
            lines.append(evaluating)
        }
        let subtitle = lines.joined(separator: "\n")
        let running = controller.evaluating != nil
        entries.gap("evalsGap", 8)
        entries.block([SettingsRowSpec("evals", [subtitle, running, controller.phase == .ready] as [AnyHashable], icon: ("checklist", SettingsColors.violet), title: L10n.tr("computerPage.evaluations"), subtitle: subtitle, bold: true, accessory: .button(running ? L10n.tr("computerPage.running") : L10n.tr("computerPage.run"), destructive: false, enabled: !running && controller.phase == .ready, { controller.runEvals() }))]) //TODOLANG
    }
}

final class ClickFocusTextView: NSTextView {
    override var acceptsFirstResponder: Bool {
        NSApp.currentEvent?.type == .leftMouseDown
    }
}

final class DiagnosticsSharer: NSObject, NSSharingServicePickerDelegate {
    static let shared = DiagnosticsSharer()

    func share(_ url: URL, from view: NSView?) {
        guard let view, view.window != nil else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any], proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        guard let url = items.first as? URL else {
            return proposedServices
        }
        let finder = NSSharingService(title: L10n.tr("computerPage.show.in.finder"), image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil) ?? NSImage(), alternateImage: nil) { //TODOLANG
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        return [finder] + proposedServices
    }
}
