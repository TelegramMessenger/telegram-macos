import AppKit
import HarnessCore
import TGUIKit

@MainActor
final class DictationPageState {
    var moreOptions = false
    var showsLog = false
    var ticks = false
    let shortcut = ShortcutRecorderModel(role: .dictation)
    let cancel = ShortcutRecorderModel(role: .cancel)
}

enum DictationSettingsPage {
    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: DictationPageState, _ invalidate: @escaping () -> Void) {
        let store = DictationSettingsStore.shared
        let dictation = DictationController.shared
        let settings = store.settings
        if controller.focusTarget?.hasPrefix("dictation.microphone") == true {
            state.moreOptions = true
        }
        entries.header(L10n.tr("dictationPage.dictation"), L10n.tr("dictationPage.hold.a.shortcut.in.any.app.speak.and")) //TODOLANG
        var top: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)] = []
        top.append(("enabled", settings.enabled, ("waveform", Section.dictation.nsColor), L10n.tr("dictationPage.dictate.anywhere"), L10n.tr("dictationPage.hold.the.shortcut.in.any.app.then.talk"), .toggle(settings.enabled, enabled: true, { dictation.setEnabled($0) }))) //TODOLANG
        if !settings.onboarding.complete {
            top.append(("setup", "setup", ("sparkles", SettingsColors.accent), L10n.tr("dictationOnboardingView.set.up.dictation"), L10n.tr("dictationPage.a.short.tour.permissions.your.language.and.a"), .button(L10n.tr("dictationPage.set.up"), destructive: false, enabled: true, { DictationOnboardingState.shared.show() }))) //TODOLANG
        }
        if dictation.listenerFailed {
            top.append(("reopen", "reopen", ("exclamationmark.triangle.fill", SettingsColors.rose), L10n.tr("dictationPage.dictator.s.shortcut.didn.t.start"), L10n.tr("dictationPage.reopening.dictator.usually.fixes.it"), .button(L10n.tr("dictationPage.reopen.dictator"), destructive: false, enabled: true, { dictation.reopen() }))) //TODOLANG
        }
        block(&entries, top)

        let permissions = store.permissions
        var missing: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)] = []
        if permissions.microphone != .ready {
            missing.append(permission("microphone", L10n.tr("dictationOnboardingView.microphone"), "mic.fill", L10n.tr("dictationPage.dictator.can.t.record.dictation.until.microphone.access"), permissions.microphone, guided: false, stale: false) { store.allow(.microphone) }) //TODOLANG
        }
        if permissions.accessibility != .ready {
            missing.append(permission("accessibility", L10n.tr("dictationOnboardingView.accessibility"), "accessibility", store.accessibilityStale ? L10n.tr("dictationPage.an.older.entry.for.this.app.can.keep") : L10n.tr("dictationPage.dictator.can.t.notice.the.dictation.shortcut.or"), permissions.accessibility, guided: true, stale: store.accessibilityStale) { store.allow(.accessibility) }) //TODOLANG
        }
        if let speech = permissions.speechRecognition, speech != .ready {
            missing.append(permission("speech", L10n.tr("dictationOnboardingView.speech.recognition"), "text.bubble.fill", L10n.tr("dictationPage.turns.your.speech.into.text.on.this.mac"), speech, guided: false, stale: false) { store.allow(.speechRecognition) }) //TODOLANG
        }
        if !missing.isEmpty {
            entries.caption("permissionsCaption", L10n.tr("dictationPage.permissions.needed")) //TODOLANG
            block(&entries, missing)
        }

        entries.caption("shortcutCaption", L10n.tr("dictationPage.shortcut")) //TODOLANG
        var shortcut: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)] = []
        let warnings = ShortcutValidation.warnings(for: settings.shortcut, systemShortcuts: store.systemShortcuts)
        shortcut.append(recorder("shortcut", L10n.tr("dictationPage.shortcut"), "keyboard", Section.dictation.nsColor, L10n.tr("dictationPage.works.in.every.app"), state.shortcut, settings.shortcut, warnings: warnings, others: { store.settings.mode.toggle ? [store.settings.cancel] : [] }, save: { binding in store.update { $0.shortcut = binding } })) //TODOLANG
        if let side = settings.shortcut.standaloneSide, side != .both {
            let sides: [ModifierSide] = [.left, .either, .right]
            shortcut.append(("side", side.rawValue, ("arrow.left.and.right", .systemGray), L10n.tr("shortcutRecorder.side"), L10n.tr("dictationPage.which.key.starts.dictation", L10n.argument(settings.shortcut.display)), .choice([L10n.tr("shortcutRecorder.left"), L10n.tr("shortcutRecorder.either"), L10n.tr("shortcutRecorder.right")], selected: sides.firstIndex(of: side) ?? 1, { index in //TODOLANG
                store.update { $0.shortcut.setStandaloneSide(sides[index]) }
            })))
        }
        let modes = DictationShortcutMode.allCases
        shortcut.append(("mode", settings.mode.rawValue, ("hand.tap.fill", SettingsColors.violet), L10n.tr("dictationPage.shortcut.mode"), settings.mode.unavailableReason(for: settings.shortcut) ?? settings.mode.caption, .menu(modes.map(\.title), selected: modes.firstIndex(of: settings.mode) ?? 0, { index in //TODOLANG
            store.update { $0.mode = modes[index] }
        })))
        if settings.effectiveMode.toggle {
            shortcut.append(recorder("cancel", L10n.tr("hUDLabView.cancel"), "xmark.circle.fill", SettingsColors.rose, L10n.tr("dictationPage.discards.the.recording"), state.cancel, settings.cancel, warnings: [], others: { [store.settings.shortcut] }, save: { binding in store.update { $0.cancel = binding } })) //TODOLANG
            if settings.cancel != .cancelDefault {
                shortcut.append(("cancelDefault", "default", ("arrow.uturn.backward", .systemGray), L10n.tr("dictationPage.cancel.shortcut"), L10n.tr("dictationPage.changed.from.the.default"), .button(L10n.tr("dictationPage.restore.default"), destructive: false, enabled: true, { store.update { $0.cancel = .cancelDefault } }))) //TODOLANG
            }
        }
        block(&entries, shortcut)

        entries.caption("speechCaption", L10n.tr("dictationPage.speech")) //TODOLANG
        let engines: [DictationEngineChoice] = [.automatic, .apple, .whisper, .tinyasr]
        let engineDescription = engineStatus(store)
        entries.block([
            .init("engine", [settings.engine.rawValue, engineDescription], icon: ("text.bubble.fill", SettingsColors.mint), title: L10n.tr("dictationPage.engine"), subtitle: engineDescription, accessory: .menu([L10n.tr("dictationOnboardingView.automatic"), L10n.tr("dictationPage.apple.on.this.mac"), L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm"), L10n.tr("dictationPage.tinyasr.in.the.agent.s.vm")], selected: engines.firstIndex(of: settings.engine) ?? 0, { index in //TODOLANG
                store.update { $0.engine = engines[index] }
            })),
            languageRow(store),
            whisper(store, controller),
            tinyasr(store, controller)
        ])
        state.ticks = false
        let installs: [(String, () -> Void)] = [("whisper", { store.providers.installWhisper() }), (HarnessPlugins.tinyasrId, { store.providers.retryTiny() })]
        for (id, retry) in installs {
            guard let progress = controller.installProgress(for: id) else { continue }
            state.ticks = state.ticks || progress.isActive
            var kept: String?
            if id == HarnessPlugins.tinyasrId, case .ready = store.status.tiny {
                kept = L10n.tr("dictationPage.the.version.you.have.keeps.working") //TODOLANG
            }
            let rows = PluginsSettingsPage.installRows(id, progress, showsLog: state.showsLog, failureNote: kept, toggleLog: {
                state.showsLog.toggle()
                invalidate()
            }, cancel: { controller.cancelInstall() }, retry: retry)
            if !rows.isEmpty {
                entries.gap("\(id)ProgressGap", 8)
                entries.block(rows)
            }
        }

        entries.caption("cleanUpCaption", L10n.tr("dictationPage.after.you.speak")) //TODOLANG
        let cleanUpRoute = cleanUpRoute(controller)
        entries.block([
            .init("cleanUp", [settings.cleanUp ? "on" : "off", cleanUpRoute], icon: ("wand.and.stars", SettingsColors.violet), title: L10n.tr("dictationPage.clean.up.with.ai"), subtitle: L10n.tr("dictationPage.a.model.fixes.grammar.punctuation.and.misheard.words") + cleanUpRoute, accessory: .toggle(settings.cleanUp, enabled: true, { value in //TODOLANG
                store.update { $0.cleanUp = value }
            }))
        ])

        entries.gap("moreGap")
        entries.row("more", "more", icon: ("ellipsis", .systemGray), title: L10n.tr("dictationPage.more.options"), subtitle: L10n.tr("dictationPage.microphone.sounds.and.pasting"), position: .single, disclosure: state.moreOptions, action: { //TODOLANG
            state.moreOptions.toggle()
            invalidate()
        })
        if state.moreOptions {
            microphone(&entries, store)
            feedback(&entries, store)
            entries.caption("pastingCaption", L10n.tr("dictationPage.pasting")) //TODOLANG
            block(&entries, [
                ("typeAsYouSpeak", [settings.typesAsYouSpeak, settings.cleanUp], ("character.cursor.ibeam", SettingsColors.accent), L10n.tr("dictationPage.type.as.you.speak"), settings.cleanUp ? L10n.tr("dictationPage.words.appear.where.you.type.while.you.talk") : L10n.tr("dictationPage.words.appear.where.you.type.while.you.talk.372"), .toggle(settings.typesAsYouSpeak, enabled: true, { value in store.update { $0.typeAsYouSpeak = value } })), //TODOLANG
                ("restoreClipboard", settings.restoreClipboard, ("doc.on.clipboard", SettingsColors.violet), L10n.tr("dictationPage.restore.the.clipboard.after.pasting"), L10n.tr("dictationPage.what.you.copied.comes.back.a.moment.after"), .toggle(settings.restoreClipboard, enabled: true, { value in store.update { $0.restoreClipboard = value } })), //TODOLANG
                ("copyOnly", settings.copyOnly, ("doc.on.doc", .systemGray), L10n.tr("dictationPage.copy.instead.of.pasting"), L10n.tr("dictationPage.your.words.go.to.the.clipboard.and.you"), .toggle(settings.copyOnly, enabled: true, { value in store.update { $0.copyOnly = value } })) //TODOLANG
            ])
            entries.note("pastingNote", L10n.tr("dictationPage.speech.becomes.text.on.this.mac.and.audio")) //TODOLANG
        }
    }

    @MainActor
    private static func cleanUpRoute(_ controller: HarnessController) -> String {
        let fast = controller.fastModel.isEmpty ? controller.model : controller.fastModel
        let cloud = fast.isEmpty ? L10n.tr("dictationPage.the.agent.s.model") : fast //TODOLANG
        if OnDeviceAI.modelStatus == "available" {
            return L10n.tr("dictationPage.it.tries.this.mac.first.when.apple.intelligence", L10n.argument(cloud)) //TODOLANG
        }
        return L10n.tr("dictationPage.the.text.goes.to.so.the.agent.has", L10n.argument(cloud)) //TODOLANG
    }

    private static func block(_ entries: inout SettingsEntries, _ rows: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)]) {
        for (index, row) in rows.enumerated() {
            entries.row(row.0, row.1, icon: row.2, title: row.3, subtitle: row.4.isEmpty ? nil : row.4, accessory: row.5, position: .of(index, in: rows.count))
        }
    }

    private static func permission(_ id: String, _ title: String, _ symbol: String, _ subtitle: String, _ state: DictationPermissionState, guided: Bool, stale: Bool, _ action: @escaping () -> Void) -> (String, AnyHashable, (String, NSColor), String, String, SettingsAccessory) {
        if state == .needsRestart {
            return ("permission.\(id)", [subtitle, "restart"], (symbol, SettingsColors.amber), title, subtitle + L10n.tr("dictationPage.needs.a.restart"), .none) //TODOLANG
        }
        let button = stale ? L10n.tr("dictationOnboardingView.still.grey.fix.it") : (state == .needsRequest || guided ? L10n.tr("dictationOnboardingView.allow") : L10n.tr("dictationPage.open.system.settings")) //TODOLANG
        return ("permission.\(id)", [subtitle, button], (symbol, SettingsColors.amber), title, subtitle, .button(button, destructive: false, enabled: true, action))
    }

    @MainActor
    private static func recorder(_ id: String, _ title: String, _ symbol: String, _ color: NSColor, _ subtitle: String, _ model: ShortcutRecorderModel, _ binding: ShortcutBinding, warnings: [String], others: @escaping () -> [ShortcutBinding], save: @escaping (ShortcutBinding) -> Void) -> (String, AnyHashable, (String, NSColor), String, String, SettingsAccessory) {
        let caps = model.phase == .recording ? (model.held?.keycaps ?? []) : Keycaps.caps(binding)
        let note = model.error ?? (model.phase == .recording || warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
        let text = [subtitle, note].compactMap { $0 }.joined(separator: "\n")
        let store = DictationSettingsStore.shared
        return (id, [caps.joined(), model.buttonTitle, text], (symbol, color), title, text, .recorder(caps: caps, button: model.buttonTitle, enabled: model.phase != .saved, {
            model.toggle(others: others, save: save, setActive: store.setRecorderActive)
        }))
    }

    @MainActor
    private static func languageRow(_ store: DictationSettingsStore) -> SettingsRowSpec {
        let selected = store.settings.locale ?? ""
        let automatic = L10n.tr("dictationOnboardingView.automatic") //TODOLANG
        let languages = store.status.languages
        let options = [SettingsPickerController.Option(id: "", title: automatic)] + languages.map { .init(id: $0.id, title: $0.title) }
        let title = L10n.tr("dictationOnboardingView.language") //TODOLANG
        let value = options.first { $0.id == selected }?.title ?? automatic
        return .init("language", [selected, options] as [AnyHashable], icon: ("globe", SettingsColors.accent), title: title, accessory: .group([.text(value), .chevron]), action: {
            let copy = SettingsPickerController.Copy(
                searchPlaceholder: L10n.tr("dictationPage.search.languages"), //TODOLANG
                emptyTitle: L10n.tr("dictationPage.no.languages.found"), //TODOLANG
                emptySubtitle: L10n.tr("dictationPage.try.a.language.name.or.a.code.like") //TODOLANG
            )
            let picker = SettingsPickerController(title: title, options: options, selectedID: selected, copy: copy) { id in
                guard id.isEmpty || store.status.languages.contains(where: { $0.id == id }) else { return }
                store.update { $0.locale = id.isEmpty ? nil : id }
            }
            showModal(with: picker, for: SettingsWindow.present())
        })
    }

    @MainActor
    private static func engineStatus(_ store: DictationSettingsStore) -> String {
        switch store.status.engine {
        case .checking: return L10n.tr("dictationOnboardingView.checking") //TODOLANG
        case .ready: return store.status.engineLanguages ?? L10n.tr("dictationOnboardingView.ready")
        case .downloading(let progress): return L10n.tr("dictationPage.downloading", L10n.argument(Int((progress * 100).rounded()))) //TODOLANG
        case .unsupported(let language): return L10n.tr("dictationPage.this.mac.can.t.transcribe", L10n.argument(language.isEmpty ? L10n.tr("common.yourLanguage") : language)) //TODOLANG
        case .unavailable(let reason): return DictationRecognitionError.localizedReason(reason)
        case .whisperOnly: return L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm") //TODOLANG
        }
    }

    @MainActor
    private static func whisper(_ store: DictationSettingsStore, _ controller: HarnessController) -> SettingsRowSpec {
        let progress = controller.installProgress(for: "whisper")
        let installing = progress?.isActive == true
        let starting = store.status.whisper == .agentStopped && controller.phase == .starting
        let subtitle: String
        let accessory: SettingsAccessory
        if installing {
            subtitle = L10n.tr("dictationOnboardingView.installing.whisper.in.the.agent.s.vm") //TODOLANG
            accessory = .spinner
        } else if starting {
            subtitle = L10n.tr("dictationOnboardingView.installed.starting.the.agent") //TODOLANG
            accessory = .spinner
        } else {
            switch store.status.whisper {
            case .installed:
                subtitle = L10n.tr("dictationOnboardingView.installed") //TODOLANG
                accessory = .mark("checkmark.circle.fill", SettingsColors.mint)
            case .notInstalled:
                if !controller.isProvisioned {
                    subtitle = L10n.tr("dictationOnboardingView.set.up.the.agent.s.vm.in.computer") //TODOLANG
                } else if let other = controller.installingPlugin ?? controller.waitingToInstall, other != "whisper" {
                    subtitle = L10n.tr("dictationOnboardingView.waiting.for.another.plugin.to.finish.installing") //TODOLANG
                } else {
                    subtitle = L10n.tr("dictationOnboardingView.transcribes.languages.this.mac.can.t.in.the") //TODOLANG
                }
                accessory = .button(L10n.tr("dictationOnboardingView.install.whisper"), destructive: false, enabled: controller.isProvisioned && controller.installingPlugin == nil && controller.waitingToInstall == nil, { store.providers.installWhisper() }) //TODOLANG
            case .agentStopped:
                subtitle = L10n.tr("dictationOnboardingView.start.the.agent.to.use.whisper") //TODOLANG
                accessory = .button(L10n.tr("dictationOnboardingView.start.agent"), destructive: false, enabled: true, { store.providers.startAgent() }) //TODOLANG
            case .unknown:
                subtitle = L10n.tr("dictationOnboardingView.checking") //TODOLANG
                accessory = .none
            }
        }
        return .init("whisper", [subtitle, "\(store.status.whisper)", installing, starting] as [AnyHashable], icon: ("waveform.badge.mic", SettingsColors.violet), title: L10n.tr("dictationOnboardingView.whisper.backup"), subtitle: subtitle, accessory: accessory) //TODOLANG
    }

    @MainActor
    private static func tinyasr(_ store: DictationSettingsStore, _ controller: HarnessController) -> SettingsRowSpec {
        let progress = controller.installProgress(for: HarnessPlugins.tinyasrId)
        let installing = progress?.isActive == true
        let busy = controller.installingPlugin != nil || controller.waitingToInstall != nil
        let subtitle: String
        let accessory: SettingsAccessory
        if installing {
            subtitle = L10n.tr("dictationPage.building.tinyasr.in.the.agent.s.vm") //TODOLANG
            accessory = .spinner
        } else {
            switch store.status.tiny {
            case .ready(let commit):
                subtitle = L10n.tr("dictationPage.installed.version.automatic.uses.it.for.russian.and", L10n.argument(commit.prefix(7))) //TODOLANG
                accessory = .button(L10n.tr("dictationPage.update.to.latest"), destructive: false, enabled: !busy, { store.providers.installTiny(true) }) //TODOLANG
            case .starting:
                subtitle = L10n.tr("dictationPage.installed.starting") //TODOLANG
                accessory = .spinner
            case .unavailable:
                subtitle = L10n.tr("dictationPage.installed.but.it.doesn.t.answer") //TODOLANG
                accessory = .button(L10n.tr("dictationPage.reinstall"), destructive: false, enabled: !busy, { store.providers.installTiny(false) }) //TODOLANG
            case .notInstalled:
                if !controller.isProvisioned {
                    subtitle = L10n.tr("dictationOnboardingView.set.up.the.agent.s.vm.in.computer") //TODOLANG
                } else if busy {
                    subtitle = L10n.tr("dictationOnboardingView.waiting.for.another.plugin.to.finish.installing") //TODOLANG
                } else {
                    subtitle = L10n.tr("dictationPage.sharper.dictation.in.russian.and.ukrainian.built.from", L10n.argument(HarnessPlugins.tinyasr().downloadMB)) //TODOLANG
                }
                accessory = .button(L10n.tr("dictationPage.install.tinyasr"), destructive: false, enabled: controller.isProvisioned && !busy, { store.providers.installTiny(false) }) //TODOLANG
            case .agentStopped:
                subtitle = L10n.tr("dictationPage.start.the.agent.to.use.tinyasr") //TODOLANG
                accessory = .button(L10n.tr("dictationOnboardingView.start.agent"), destructive: false, enabled: true, { store.providers.startAgent() }) //TODOLANG
            case .unknown:
                subtitle = L10n.tr("dictationOnboardingView.checking") //TODOLANG
                accessory = .none
            }
        }
        return .init("tinyasr", [subtitle, "\(store.status.tiny)", installing, busy] as [AnyHashable], icon: ("waveform", SettingsColors.accent), title: "tinyasr", subtitle: subtitle, accessory: accessory) //TODOLANG
    }

    @MainActor
    private static func microphone(_ entries: inout SettingsEntries, _ store: DictationSettingsStore) {
        let settings = store.settings
        let devices = store.status.microphones
        let ids: [String?] = [nil] + devices.map { Optional($0.id) }
        let release = settings.releaseMicrophoneWhileIdle
        entries.caption("microphoneCaption", L10n.tr("dictationOnboardingView.microphone")) //TODOLANG
        block(&entries, [
            ("device", [settings.microphone ?? "", devices.map(\.id), devices.map(\.title)] as [AnyHashable], ("mic.fill", SettingsColors.rose), L10n.tr("dictationPage.device"), "", .menu([L10n.tr("dictationPage.system.default")] + devices.map(\.title), selected: ids.firstIndex(of: settings.microphone) ?? 0, { index in //TODOLANG
                store.update { $0.microphone = ids[index] }
            })),
            ("avoidBluetooth", settings.avoidBluetoothMicrophone, ("headphones", SettingsColors.accent), L10n.tr("dictationPage.use.the.mac.s.microphone.instead.of.bluetooth"), L10n.tr("dictationPage.bluetooth.headsets.sound.worse.while.their.mic.is"), .toggle(settings.avoidBluetoothMicrophone, enabled: true, { value in store.update { $0.avoidBluetoothMicrophone = value } })), //TODOLANG
            ("microphoneUse", release, (release ? "mic.badge.xmark" : "mic.circle.fill", release ? SettingsColors.mint : SettingsColors.amber), L10n.tr("dictationPage.microphone.is.on"), release ? L10n.tr("dictationPage.only.while.you.dictate.it.opens.when.you") : L10n.tr("dictationPage.all.the.time.so.the.first.word.is"), .menu([L10n.tr("dictationPage.only.while.dictating"), L10n.tr("dictationPage.always")], selected: release ? 0 : 1, { index in //TODOLANG
                store.update { $0.releaseMicrophoneWhileIdle = index == 0 }
            }))
        ])
    }

    @MainActor
    private static func feedback(_ entries: inout SettingsEntries, _ store: DictationSettingsStore) {
        let settings = store.settings
        let positions: [(DictationHUDPosition, String)] = [(.top, L10n.tr("dictationPage.top")), (.bottom, L10n.tr("dictationPage.bottom")), (.hidden, L10n.tr("dictationPage.off"))] //TODOLANG
        let base: [(DictationHUDPlacement, String)] = [(.below, L10n.tr("dictationPage.below.the.menu.bar")), (.menuBar, L10n.tr("dictationPage.in.the.menu.bar"))] //TODOLANG
        let placements = store.status.notched || settings.hudPlacement == .notch ? base + [(.notch, L10n.tr("dictationPage.from.the.notch"))] : base //TODOLANG
        let looks: [(DictationProcessingLook, String)] = [(.flow, L10n.tr("dictationPage.flow")), (.pulse, L10n.tr("dictationPage.pulse")), (.sweep, L10n.tr("dictationPage.sweep"))] //TODOLANG
        entries.caption("feedbackCaption", L10n.tr("dictationPage.feedback")) //TODOLANG
        var rows: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)] = [
            ("sounds", settings.sounds, ("speaker.wave.2.fill", SettingsColors.mint), L10n.tr("dictationPage.sounds"), L10n.tr("dictationPage.a.soft.tone.when.dictation.starts.stops.and"), .toggle(settings.sounds, enabled: true, { value in store.update { $0.sounds = value } })), //TODOLANG
            ("volume", settings.sounds, ("speaker.fill", .systemGray), L10n.tr("dictationPage.volume"), "", .slider(settings.soundVolume, enabled: settings.sounds, { value in store.update { $0.soundVolume = value } })), //TODOLANG
            ("muteOtherAudio", settings.muteOtherAudio, ("speaker.slash.fill", .systemGray), L10n.tr("dictationPage.mute.other.sounds"), L10n.tr("dictationPage.music.and.videos.go.quiet.while.you.dictate"), .toggle(settings.muteOtherAudio, enabled: true, { value in store.update { $0.muteOtherAudio = value } })), //TODOLANG
            ("hudPosition", "\(settings.hudPosition)", ("rectangle.topthird.inset.filled", SettingsColors.accent), L10n.tr("dictationPage.indicator.position"), "", .menu(positions.map(\.1), selected: positions.firstIndex { $0.0 == settings.hudPosition } ?? 0, { index in store.update { $0.hudPosition = positions[index].0 } })) //TODOLANG
        ]
        if settings.hudPosition == .top {
            rows.append(("hudPlacement", ["\(settings.hudPlacement)", placements.map(\.1)] as [AnyHashable], ("menubar.rectangle", SettingsColors.violet), L10n.tr("hUDLabView.placement"), "", .menu(placements.map(\.1), selected: placements.firstIndex { $0.0 == settings.hudPlacement } ?? 0, { index in store.update { $0.hudPlacement = placements[index].0 } }))) //TODOLANG
        }
        rows.append(("processingLook", "\(settings.processingLook)", ("circle.grid.3x3.fill", Section.dictation.nsColor), L10n.tr("dictationPage.processing.look"), "", .menu(looks.map(\.1), selected: looks.firstIndex { $0.0 == settings.processingLook } ?? 0, { index in store.update { $0.processingLook = looks[index].0 } }))) //TODOLANG
        block(&entries, rows)
    }
}
