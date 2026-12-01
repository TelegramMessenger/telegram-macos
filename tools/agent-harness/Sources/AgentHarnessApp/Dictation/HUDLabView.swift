#if DEBUG
import AppKit
import HarnessCore
import SwiftUI

@MainActor
final class HUDLabModel: ObservableObject {
    static let groups: [HUDLabGroup] = [
        HUDLabGroup(title: L10n.tr("hUDLabView.field"), keys: ["dot-columns", "dot-rows", "dot-spacing", "dot-width", "dot-processing-width", "dot-height", "dot-island-spread"]),
        HUDLabGroup(title: L10n.tr("hUDLabView.braid"), keys: ["dot-braid-speed", "dot-helix"]),
        HUDLabGroup(title: L10n.tr("hUDLabView.response"), keys: ["dot-gain", "dot-auto-release", "dot-noise-floor", "dot-response", "dot-release", "dot-history", "dot-phosphor"]),
        HUDLabGroup(title: L10n.tr("hUDLabView.light"), keys: ["dot-glow", "dot-saturation", "dot-shimmer-pass", "dot-shimmer"]),
        HUDLabGroup(title: L10n.tr("hUDLabView.transition"), keys: ["dot-transition", "dot-bounce"])
    ]

    @Published private(set) var tuning: DotScopeTuning
    @Published var copied = false
    @Published var saved = false
    @Published var sounds = true {
        didSet { demo.sounds = sounds ? DictationSoundPlayer.shared : nil }
    }
    let demo: DictationHUDDemo

    init() {
        tuning = DictationHUD.shared.tuning
        demo = DictationHUDDemo(hud: DictationHUD.shared, sounds: DictationSoundPlayer.shared)
    }

    func update(_ change: (inout DotScopeTuning) -> Void) {
        var next = tuning
        change(&next)
        next = next.clamped()
        guard next != tuning else { return }
        tuning = next
        copied = false
        saved = false
        DictationHUD.shared.handle(.configure(next))
    }

    func value(_ knob: DotScopeKnob) -> Double {
        Double(knob.fraction(tuning))
    }

    func setValue(_ knob: DotScopeKnob, _ fraction: Double) {
        update { knob.setFraction(&$0, Float(fraction)) }
    }

    func reset() {
        update { $0 = DotScopeTuning() }
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tuning.json, forType: .string)
        copied = true
    }

    func save() {
        saved = (try? tuning.save(to: DictationHUD.tuningFile)) != nil
    }

    func load() {
        let loaded = DotScopeTuning.load(from: DictationHUD.tuningFile)
        update { $0 = loaded }
        saved = true
    }
}

struct HUDLabGroup: Identifiable {
    let title: String
    let keys: [String]

    var id: String { title }

    var knobs: [DotScopeKnob] {
        keys.compactMap { key in DotScopeKnob.all.first { $0.key == key } }
    }
}

struct HUDLabView: View {
    @StateObject private var lab = HUDLabModel()

    var body: some View {
        Form {
            SwiftUI.Section {
                HUDLabStates(lab: lab)
            } header: {
                PageHeader(title: L10n.tr("hUDLabView.hud.lab"), subtitle: L10n.tr("hUDLabView.tunes.the.dictation.hud.live.on.the.real")).padding(.bottom, 8)
            } footer: {
                FormNote(L10n.tr("hUDLabView.save.writes.dot.scope.json.which.the.hud"))
            }
            SwiftUI.Section(L10n.tr("hUDLabView.look")) {
                HUDLabChoices(lab: lab)
            }
            ForEach(HUDLabModel.groups) { group in
                SwiftUI.Section(group.title) {
                    ForEach(group.knobs, id: \.key) { knob in
                        HUDLabKnobRow(knob: knob, lab: lab)
                    }
                }
            }
            SwiftUI.Section {
                HUDLabActions(lab: lab)
            }
        }
        .formStyle(.grouped)
        .onDisappear { lab.demo.stop() }
    }
}

struct HUDLabStates: View {
    @ObservedObject var lab: HUDLabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(L10n.tr("hUDLabView.recording")) { lab.demo.show(.recording) }
                Button(L10n.tr("dictationHUD.transcribing")) { lab.demo.show(.transcribing) }
                Button(L10n.tr("hUDLabView.processing")) { lab.demo.show(.processing) }
            }
            HStack {
                Button(L10n.tr("hUDLabView.done")) { lab.demo.finish(.done) }
                Button(L10n.tr("hUDLabView.failed")) { lab.demo.finish(.failed) }
                Button(L10n.tr("hUDLabView.cancel")) { lab.demo.finish(.cancelled) }
                Button(L10n.tr("hUDLabView.hide")) { lab.demo.stop() }
            }
            HStack {
                Button(L10n.tr("hUDLabView.play.demo")) { lab.demo.play(.done) }
                    .buttonStyle(.borderedProminent)
                Button(L10n.tr("hUDLabView.play.a.failure")) { lab.demo.play(.failed) }
                Button(L10n.tr("hUDLabView.play.a.cancel")) { lab.demo.play(.cancelled) }
            }
            Toggle(L10n.tr("hUDLabView.play.sounds"), isOn: $lab.sounds)
        }
        .padding(.vertical, 4)
    }
}

struct HUDLabChoices: View {
    @ObservedObject var lab: HUDLabModel

    var body: some View {
        Picker(L10n.tr("hUDLabView.processing"), selection: processing) {
            ForEach(DotScopeProcessing.allCases, id: \.self) { look in
                Text(look.label).tag(look)
            }
        }
        Picker(L10n.tr("hUDLabView.placement"), selection: placement) {
            ForEach(DotScopePlacement.allCases, id: \.self) { place in
                Text(place.label).tag(place)
            }
        }
        Toggle(L10n.tr("hUDLabView.pretend.notch"), isOn: flag(\.pretendNotch))
        Toggle(L10n.tr("hUDLabView.auto.level"), isOn: flag(\.autoLevel))
    }

    private var processing: Binding<DotScopeProcessing> {
        Binding(get: { lab.tuning.processing }, set: { value in lab.update { $0.processing = value } })
    }

    private var placement: Binding<DotScopePlacement> {
        Binding(get: { lab.tuning.placement }, set: { value in lab.update { $0.placement = value } })
    }

    private func flag(_ path: WritableKeyPath<DotScopeTuning, Bool>) -> Binding<Bool> {
        Binding(get: { lab.tuning[keyPath: path] }, set: { value in lab.update { $0[keyPath: path] = value } })
    }
}

struct HUDLabKnobRow: View {
    let knob: DotScopeKnob
    @ObservedObject var lab: HUDLabModel

    var body: some View {
        LabeledContent(knob.label) {
            HStack(spacing: 10) {
                Slider(value: fraction)
                    .frame(width: 240)
                Text(knob.display(lab.tuning))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .trailing)
            }
        }
    }

    private var fraction: Binding<Double> {
        Binding(get: { lab.value(knob) }, set: { lab.setValue(knob, $0) })
    }
}

struct HUDLabActions: View {
    @ObservedObject var lab: HUDLabModel

    var body: some View {
        HStack {
            Button(L10n.tr("hUDLabView.reset")) { lab.reset() }
            Button(lab.copied ? L10n.tr("dictationHUD.copied") : L10n.tr("hUDLabView.copy.values")) { lab.copy() }
            Button(L10n.tr("hUDLabView.load")) { lab.load() }
            Spacer()
            Button(lab.saved ? L10n.tr("hUDLabView.saved") : L10n.tr("hUDLabView.save")) { lab.save() }
                .buttonStyle(.borderedProminent)
        }
    }
}
#endif
