import HarnessCore
import SwiftUI

@MainActor
final class DictationOnboardingState: ObservableObject {
    static let shared = DictationOnboardingState()

    @Published var shown = false

    func show() {
        shown = true
        SettingsWindow.route("dictation")
        DictationController.shared.resurvey()
    }
}

struct DictationOnboardingView: View {
    @ObservedObject var dictation: DictationController
    @ObservedObject var store: DictationSettingsStore
    @State private var step = DictationOnboardingStep.intro
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            Divider()
            HStack {
                Button(L10n.tr("dictationController.not.now")) { close() }
                Spacer()
                DictationOnboardingDots(step: step)
            }
            .padding(16)
        }
        .frame(width: 640, height: 560)
        .onAppear {
            step = store.settings.onboarding.step == .ready ? .intro : store.settings.onboarding.step
            store.appear()
        }
        .onDisappear {
            store.disappear()
            dictation.setTryingOut(false)
        }
        .onChange(of: step) { _, value in
            store.update { $0.onboarding.step = value }
            dictation.setTryingOut(value == .tryIt)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .intro:
            DictationIntroStep { step = .permissions }
        case .permissions:
            DictationPermissionsStep(store: store) { step = .speech }
        case .speech:
            DictationSpeechStep(store: store) { step = .tryIt }
        case .tryIt:
            DictationTryStep(dictation: dictation) { step = .ready }
        case .ready:
            DictationReadyStep(again: { step = .tryIt }, done: {
                dictation.finishOnboarding()
                close()
            })
        }
    }

    private func close() {
        dictation.setTryingOut(false)
        DictationOnboardingState.shared.shown = false
        dismiss()
    }
}

struct DictationOnboardingDots: View {
    let step: DictationOnboardingStep

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DictationOnboardingStep.allCases, id: \.self) { item in
                Circle()
                    .fill(item == step ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 6, height: 6)
            }
        }
    }
}

struct DictationStepHeader: View {
    let symbol: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Section.dictation.color)
            Text(title).font(.title.bold())
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 460)
    }
}

struct DictationIntroStep: View {
    let next: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            DictationStepHeader(symbol: "waveform", title: L10n.tr("dictationOnboardingView.dictate.in.any.app"), subtitle: L10n.tr("dictationOnboardingView.hold.and.talk.let.go.and.your.words"))
            Button(L10n.tr("dictationOnboardingView.set.up.dictation"), action: next)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Spacer()
        }
    }
}

struct DictationPermissionsStep: View {
    @ObservedObject var store: DictationSettingsStore
    let next: () -> Void

    private var granted: Bool {
        store.permissions.microphone == .ready && store.permissions.accessibility == .ready
    }

    var body: some View {
        VStack(spacing: 24) {
            DictationStepHeader(symbol: "hand.raised.fill", title: L10n.tr("dictationOnboardingView.let.dictator.hear.you.and.type.for.you"), subtitle: L10n.tr("dictationOnboardingView.macos.asks.once.you.can.change.these.any"))
            VStack(spacing: 12) {
                DictationGrantRow(title: L10n.tr("dictationOnboardingView.microphone"), symbol: "mic.fill", subtitle: store.permissions.microphone == .needsSettings ? L10n.tr("dictationOnboardingView.switch.on.in.system.settings", L10n.argument(AppName.listed())) : L10n.tr("dictationOnboardingView.hears.you.only.while.you.dictate"), state: store.permissions.microphone, stale: false, prominent: true) {
                    store.allow(.microphone)
                }
                DictationGrantRow(title: L10n.tr("dictationOnboardingView.accessibility"), symbol: "accessibility", subtitle: accessibilitySubtitle, state: store.permissions.accessibility, stale: store.accessibilityStale, prominent: store.permissions.microphone == .ready) {
                    store.allow(.accessibility)
                }
                if let speech = store.permissions.speechRecognition {
                    DictationGrantRow(title: L10n.tr("dictationOnboardingView.speech.recognition"), symbol: "text.bubble.fill", subtitle: L10n.tr("dictationOnboardingView.turns.your.speech.into.text.on.this.mac"), state: speech, stale: false, prominent: granted) {
                        store.allow(.speechRecognition)
                    }
                }
            }
            .frame(width: 440)
            Button(L10n.tr("dictationOnboardingView.continue"), action: next)
                .buttonStyle(.borderedProminent)
                .disabled(!granted)
        }
        .onChange(of: granted) { _, value in
            guard value else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                next()
            }
        }
    }

    private var accessibilitySubtitle: String {
        if store.accessibilityStale {
            return L10n.tr("dictationOnboardingView.an.older.entry.for.this.app.can.keep")
        }
        if store.permissions.accessibility == .needsRestart {
            return L10n.tr("dictationOnboardingView.turns.on.when.dictator.restarts")
        }
        return store.permissions.accessibility == .ready ? L10n.tr("dictationOnboardingView.notices.the.shortcut.and.pastes.your.words.in") : L10n.tr("dictationOnboardingView.switch.on.in.system.settings", L10n.argument(AppName.listed()))
    }
}

struct DictationGrantRow: View {
    let title: String
    let symbol: String
    let subtitle: String
    let state: DictationPermissionState
    let stale: Bool
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .frame(width: 24)
                .foregroundStyle(Section.dictation.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .ready:
            Label(L10n.tr("dictationOnboardingView.allowed"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .needsRestart:
            Text(L10n.tr("dictationOnboardingView.needs.a.restart")).font(.callout).foregroundStyle(.secondary)
        case .needsRequest, .needsSettings:
            if prominent {
                Button(stale ? L10n.tr("dictationOnboardingView.still.grey.fix.it") : L10n.tr("dictationOnboardingView.allow"), action: action)
                    .buttonStyle(.borderedProminent)
            } else {
                Button(stale ? L10n.tr("dictationOnboardingView.still.grey.fix.it") : L10n.tr("dictationOnboardingView.allow"), action: action)
            }
        }
    }
}

struct DictationSpeechStep: View {
    @ObservedObject var store: DictationSettingsStore
    var harness = HarnessController.shared
    let next: () -> Void

    private var status: String {
        if case .unavailable = store.status.engine, let progress = harness.installProgress(for: "whisper"), progress.isActive {
            if let fraction = progress.fraction {
                return L10n.tr("dictationOnboardingView.installing.whisper", L10n.argument(Int((fraction * 100).rounded()))) //TODOLANG
            }
            return L10n.tr("dictationOnboardingView.installing.whisper.49") //TODOLANG
        }
        switch store.status.engine {
        case .checking: return L10n.tr("dictationOnboardingView.checking")
        case .ready: return L10n.tr("dictationOnboardingView.ready")
        case .downloading(let progress): return L10n.tr("dictationOnboardingView.downloading.the.speech.model", L10n.argument(Int((progress * 100).rounded())))
        case .unsupported: return L10n.tr("dictationOnboardingView.this.mac.can.t.transcribe.this.language")
        case .unavailable(let reason): return reason
        case .whisperOnly: return L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm")
        }
    }

    private var usable: Bool {
        store.status.engine == .ready || store.status.engine == .whisperOnly
    }

    var body: some View {
        VStack(spacing: 24) {
            DictationStepHeader(symbol: "globe", title: L10n.tr("dictationOnboardingView.your.language"), subtitle: L10n.tr("dictationOnboardingView.speech.becomes.text.on.this.mac"))
            Form {
                Picker(L10n.tr("dictationOnboardingView.language"), selection: store.binding(\.locale)) {
                    Text(L10n.tr("dictationOnboardingView.automatic")).tag(String?.none)
                    ForEach(store.status.languages) { language in
                        Text(language.title).tag(String?.some(language.id))
                    }
                }
                LabeledContent(L10n.tr("dictationOnboardingView.status"), value: status)
                if case .downloading(let progress) = store.status.engine {
                    ProgressView(value: progress)
                }
                if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 {
                    Text(LegacySpeechRecognizer.dictationOff).font(.callout).foregroundStyle(.secondary)
                }
                DictationWhisperRow(store: store)
            }
            .formStyle(.grouped)
            .frame(width: 480, height: harness.installProgress(for: "whisper") == nil ? 230 : 290)
            Button(L10n.tr("dictationOnboardingView.continue"), action: next)
                .buttonStyle(.borderedProminent)
                .disabled(!usable)
        }
    }
}

struct DictationTryStep: View {
    @ObservedObject var dictation: DictationController
    let next: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var hint: String? {
        if dictation.pendingJobs > 0 {
            return DictationTryHint.typing.text
        }
        return dictation.lastOutcome.flatMap(DictationTryHint.from).map(\.text)
    }

    private var succeeded: Bool {
        !text.isEmpty && dictation.lastOutcome.flatMap(DictationTryHint.from) == .success
    }

    var body: some View {
        VStack(spacing: 24) {
            DictationStepHeader(symbol: succeeded ? "checkmark.circle.fill" : "mic.fill", title: succeeded ? L10n.tr("dictationOnboardingView.that.s.it") : L10n.tr("dictationOnboardingView.your.turn"), subtitle: succeeded ? DictationTryHint.success.text : L10n.tr("dictationOnboardingView.hold.and.say.anything", L10n.argument(dictation.settings.shortcut.display)))
            TextField(L10n.tr("dictationOnboardingView.hold.and.say.a.sentence", L10n.argument(dictation.settings.shortcut.display)), text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3 ... 5)
                .frame(width: 440)
                .focused($focused)
            Text(succeeded ? " " : hint ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button(L10n.tr("dictationOnboardingView.continue"), action: next)
                .buttonStyle(.borderedProminent)
                .disabled(!succeeded)
        }
        .onAppear { focused = true }
    }
}

struct DictationReadyStep: View {
    let again: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            DictationStepHeader(symbol: "checkmark.seal.fill", title: L10n.tr("dictationOnboardingView.dictation.is.ready"), subtitle: L10n.tr("dictationOnboardingView.hold.anywhere.then.talk"))
            Label(L10n.tr("dictationOnboardingView.lives.in.your.menu.bar"), systemImage: "menubar.rectangle")
                .foregroundStyle(.secondary)
            HStack {
                Button(L10n.tr("dictationOnboardingView.try.again"), action: again)
                Button(L10n.tr("dictationOnboardingView.start.dictating"), action: done)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            Spacer()
        }
    }
}

private struct DictationWhisperRow: View {
    @ObservedObject var store: DictationSettingsStore
    var harness = HarnessController.shared

    private var progress: PluginInstallProgress? {
        harness.installProgress(for: "whisper")
    }

    private var installing: Bool {
        progress?.isActive == true
    }

    private var starting: Bool {
        store.status.whisper == .agentStopped && harness.phase == .starting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(L10n.tr("dictationOnboardingView.whisper.backup"), symbol: "waveform.badge.mic", color: Palette.violet, subtitle: subtitle) {
                if installing {
                    EmptyView()
                } else if starting {
                    ProgressView().controlSize(.small)
                } else {
                    switch store.status.whisper {
                    case .installed:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.mint)
                    case .notInstalled:
                        Button(L10n.tr("dictationOnboardingView.install.whisper")) { store.providers.installWhisper() }
                            .disabled(!harness.isProvisioned || harness.installingPlugin != nil || harness.waitingToInstall != nil)
                    case .agentStopped:
                        Button(L10n.tr("dictationOnboardingView.start.agent")) { store.providers.startAgent() }
                    case .unknown:
                        EmptyView()
                    }
                }
            }
            if let progress, store.status.whisper != .installed {
                if progress.isActive {
                    if let fraction = progress.fraction {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    Text(progress.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if progress.stage == .failed || progress.stage == .cancelled {
                    HStack(spacing: 8) {
                        Text(progress.label).font(.caption).foregroundStyle(progress.stage == .failed ? Palette.rose : .secondary).lineLimit(2)
                        Spacer(minLength: 4)
                        Button(L10n.tr("dictationOnboardingView.retry")) { store.providers.installWhisper() }.controlSize(.small) //TODOLANG
                    }
                }
            }
        }
    }

    private var subtitle: String {
        if installing {
            return L10n.tr("dictationOnboardingView.installing.whisper.in.the.agent.s.vm") //TODOLANG
        }
        if starting {
            return L10n.tr("dictationOnboardingView.installed.starting.the.agent") //TODOLANG
        }
        switch store.status.whisper {
        case .installed: return L10n.tr("dictationOnboardingView.installed")
        case .notInstalled:
            if !harness.isProvisioned {
                return L10n.tr("dictationOnboardingView.set.up.the.agent.s.vm.in.computer") //TODOLANG
            }
            if let other = harness.installingPlugin ?? harness.waitingToInstall, other != "whisper" {
                return L10n.tr("dictationOnboardingView.waiting.for.another.plugin.to.finish.installing") //TODOLANG
            }
            return L10n.tr("dictationOnboardingView.transcribes.languages.this.mac.can.t.in.the")
        case .agentStopped: return L10n.tr("dictationOnboardingView.start.the.agent.to.use.whisper")
        case .unknown: return L10n.tr("dictationOnboardingView.checking")
        }
    }
}
