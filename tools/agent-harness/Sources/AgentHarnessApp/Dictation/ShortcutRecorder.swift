import AppKit
import HarnessCore
import SwiftUI

@MainActor
final class ShortcutRecorderModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording
        case saved
    }

    static let savedDuration: TimeInterval = 1

    @Published private(set) var phase = Phase.idle
    @Published private(set) var held: ShortcutModifiers?
    @Published private(set) var error: String?

    let role: ShortcutRole
    private var capture = ShortcutCapture()
    private var monitor: Any?
    private var savedReset: DispatchWorkItem?
    private var others: () -> [ShortcutBinding] = { [] }
    private var save: (ShortcutBinding) -> Void = { _ in }
    private var setActive: (Bool) -> Void = { _ in }

    init(role: ShortcutRole) {
        self.role = role
    }

    var buttonTitle: String {
        switch phase {
        case .idle: return L10n.tr("shortcutRecorder.change.shortcut")
        case .recording: return L10n.tr("shortcutRecorder.press.shortcut")
        case .saved: return L10n.tr("hUDLabView.saved")
        }
    }

    func toggle(others: @escaping () -> [ShortcutBinding], save: @escaping (ShortcutBinding) -> Void, setActive: @escaping (Bool) -> Void) {
        if phase == .recording {
            stop()
            return
        }
        self.others = others
        self.save = save
        self.setActive = setActive
        start()
    }

    func start() {
        savedReset?.cancel()
        capture = ShortcutCapture()
        held = nil
        error = nil
        phase = .recording
        setActive(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        held = nil
        if phase == .recording {
            phase = .idle
            setActive(false)
        }
    }

    private func handle(_ event: NSEvent) {
        let flags = UInt64(event.modifierFlags.rawValue)
        let result: ShortcutCaptureEvent?
        switch event.type {
        case .keyDown:
            result = capture.keyDown(code: event.keyCode, isRepeat: event.isARepeat, characters: event.charactersIgnoringModifiers, flags: flags)
        case .flagsChanged:
            result = capture.flagsChanged(flags)
        default:
            result = nil
        }
        switch result {
        case .held(let modifiers):
            held = modifiers
            error = nil
        case .captured(let binding):
            if let message = ShortcutValidation.error(for: binding, role: role, others: others()) {
                held = nil
                error = message
            } else {
                finish(binding)
            }
        case .rejected(let message):
            held = nil
            error = message
        case .cancelled:
            stop()
        case nil:
            break
        }
    }

    private func finish(_ binding: ShortcutBinding) {
        stop()
        save(binding)
        phase = .saved
        let reset = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                if self?.phase == .saved {
                    self?.phase = .idle
                }
            }
        }
        savedReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.savedDuration, execute: reset)
    }
}

struct Keycaps: View {
    let caps: [String]
    var dimmed = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(caps.enumerated()), id: \.offset) { item in
                Text(item.element)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
            }
        }
        .opacity(dimmed ? 0.55 : 1)
    }

    static func caps(_ binding: ShortcutBinding) -> [String] {
        binding.modifiers.keycaps + (binding.keyCode == nil ? [] : [binding.keyLabel])
    }
}

struct ShortcutRecorderRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    let binding: ShortcutBinding
    let others: [ShortcutBinding]
    let warnings: [String]
    let save: (ShortcutBinding) -> Void
    let setActive: (Bool) -> Void
    @StateObject private var model: ShortcutRecorderModel

    init(title: String, subtitle: String, symbol: String, color: Color, role: ShortcutRole, binding: ShortcutBinding, others: [ShortcutBinding], warnings: [String], save: @escaping (ShortcutBinding) -> Void, setActive: @escaping (Bool) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.color = color
        self.binding = binding
        self.others = others
        self.warnings = warnings
        self.save = save
        self.setActive = setActive
        _model = StateObject(wrappedValue: ShortcutRecorderModel(role: role))
    }

    private var caps: [String] {
        if model.phase == .recording {
            return model.held?.keycaps ?? []
        }
        return Keycaps.caps(binding)
    }

    private var note: String? {
        if let error = model.error {
            return error
        }
        return model.phase == .recording || warnings.isEmpty ? nil : warnings.joined(separator: "\n")
    }

    var body: some View {
        Group {
            SettingRow(title, symbol: symbol, color: color, subtitle: subtitle) {
                HStack(spacing: 10) {
                    Keycaps(caps: caps, dimmed: model.phase == .recording)
                    Button(model.buttonTitle) {
                        let others = others
                        model.toggle(others: { others }, save: save, setActive: setActive)
                    }
                    .disabled(model.phase == .saved)
                }
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(model.error == nil ? Palette.amber : Palette.rose)
            }
        }
        .onDisappear { model.stop() }
    }
}

struct ModifierSidePicker: View {
    let side: ModifierSide
    let set: (ModifierSide) -> Void

    var body: some View {
        Picker(L10n.tr("shortcutRecorder.side"), selection: Binding(get: { side }, set: set)) {
            Text(L10n.tr("shortcutRecorder.left")).tag(ModifierSide.left)
            Text(L10n.tr("shortcutRecorder.either")).tag(ModifierSide.either)
            Text(L10n.tr("shortcutRecorder.right")).tag(ModifierSide.right)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(minWidth: 220)
    }
}
