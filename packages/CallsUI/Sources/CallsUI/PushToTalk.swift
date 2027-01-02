import Foundation
import InAppSettings
import LoomCore
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramCallsCore

extension PushToTalkValue {
    static let empty = PushToTalkValue(keyCodes: [], otherMouse: [], modifierFlags: [], string: "")

    func windowShortcut(character: (UInt16) -> String? = Platform.current.input.latinCharacter(forKeyCode:)) -> KeyboardShortcut? {
        var held = PlatformModifierFlags(rawValue: modifierFlags.reduce(0) { $0 | $1.flag }).intersection(KeyboardShortcut.modifierMask)
        guard keyCodes.count == 1, otherMouse.isEmpty, held.rawValue.nonzeroBitCount == modifierFlags.count, let key = KeyboardKey(rawValue: keyCodes[0]) else { return nil }
        #if !os(macOS)
        guard held.remove(.command) == nil else { return nil }
        if held.remove(.control) != nil { held.insert(.command) }
        if KeyboardShortcut(key).menuKeyEquivalent != nil, let name = character(key.rawValue),
           let code = LoomKeyNames.code(of: name), let mapped = KeyboardKey(rawValue: code) { return KeyboardShortcut(mapped, held) }
        #endif
        return KeyboardShortcut(key, held)
    }
}

struct PushToTalkHold {
    enum Change: Equatable {
        case began
        case ended(PushToTalkValue, isCancelled: Bool)
    }

    private var held = PushToTalkValue.empty
    private var isActive = false

    var activeCount: Int { held.keyCodes.count + held.modifierFlags.count + held.otherMouse.count }

    mutating func apply(_ input: PlatformShortcutEvent, binding: PushToTalkValue?, acceptsPresses: Bool = true) -> Change? {
        let previous = held
        let (kind, code, flags): (UInt8, UInt64, UInt64) = switch input {
        case let .keyDown(code, isRepeat: false): (1, UInt64(code), 0)
        case .keyDown: (0, 0, 0)
        case let .keyUp(code): (2, UInt64(code), 0)
        case let .mouseDown(button): (3, UInt64(truncatingIfNeeded: button), 0)
        case let .mouseUp(button): (4, UInt64(truncatingIfNeeded: button), 0)
        case let .modifierChanged(code, flags, isPressed): (isPressed ? 5 : 6, UInt64(code), UInt64(flags))
        case .interrupted: (7, 0, 0)
        }
        var message: [UInt8] = [kind, acceptsPresses ? 1 : 0, isActive ? 1 : 0, binding == nil ? 0 : 1]
        message += littleEndian(code) + littleEndian(flags) + littleEndian(UInt16(activeCount))
        message += Self.records(held) + (binding.map(Self.records) ?? [])
        let reply = callRule(87, message)
        isActive = reply[1] == 1
        held = .empty
        for start in stride(from: 2, to: reply.count, by: 17) {
            let first = littleEndianWord(reply[start + 1 ..< start + 9])
            switch reply[start] {
            case 1: held.keyCodes.append(UInt16(first))
            case 2: held.otherMouse.append(Int(truncatingIfNeeded: first))
            default:
                let flag = UInt(littleEndianWord(reply[start + 9 ..< start + 17]))
                held.modifierFlags.append(.init(keyCode: UInt16(first), flag: flag))
            }
        }
        switch reply[0] {
        case 0: return nil
        case 1: return .began
        default: return .ended(previous, isCancelled: reply[0] == 3)
        }
    }

    private static func records(_ value: PushToTalkValue) -> [UInt8] {
        func record(_ tag: UInt8, _ first: UInt64, _ second: UInt64 = 0) -> [UInt8] {
            [tag] + littleEndian(first) + littleEndian(second)
        }
        return value.keyCodes.flatMap { record(1, UInt64($0)) }
            + value.otherMouse.flatMap { record(2, UInt64(truncatingIfNeeded: $0)) }
            + value.modifierFlags.flatMap { record(3, UInt64($0.keyCode), UInt64($0.flag)) }
    }
}

struct PushToTalkCoordinator {
    private var activeSources: UInt8 = 0
    private var sharesSpace = false

    var isActive: Bool { activeSources != 0 }

    mutating func reset(sharesSpace: Bool = false) {
        activeSources = 0
        self.sharesSpace = sharesSpace
    }

    mutating func shouldToggle(_ change: PushToTalkHold.Change, from source: Int) -> Bool {
        forwards(change, from: source, toggles: true)
    }

    mutating func apply(_ change: PushToTalkHold.Change, from source: Int) -> PushToTalkHold.Change? {
        forwards(change, from: source, toggles: false) ? change : nil
    }

    private mutating func forwards(_ change: PushToTalkHold.Change, from source: Int, toggles: Bool) -> Bool {
        let kind: UInt8 = switch change {
        case .began: 0
        case let .ended(_, isCancelled): isCancelled ? 2 : 1
        }
        let reply = callRule(88, [activeSources, sharesSpace ? 1 : 0, kind, UInt8(source), toggles ? 1 : 0])
        activeSources = reply[0]
        return reply[2] == 1
    }
}

final class KeyboardGlobalHandler {
    enum Mode {
        case local(PlatformWindow?, isTyping: () -> Bool)
        case global
    }

    static func hasPermission(askPermission: Bool = true) -> Bool {
        let input = Platform.current.input
        let result = input.hasMonitoringPermission
        if !result && askPermission { input.requestMonitoringPermission() }
        return result
    }

    static func getPermission() -> Signal<Bool, NoError> {
        deferred { .single(hasPermission(askPermission: false)) } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
    }

    private var monitors: [PlatformObservation?] = []
    private var binding: PushToTalkValue?
    private var handler: ((PushToTalkHold.Change) -> Void)?
    private var hold = PushToTalkHold()
    private let disposable = MetaDisposable()
    private let acceptsPresses: (Int) -> Bool

    init(mode: Mode) {
        switch mode {
        case .global:
            acceptsPresses = { _ in true }
            disposable.set(Self.getPermission().start(next: { [weak self] in self?.runListener(hasPermission: $0) }))
        case let .local(window, isTyping):
            acceptsPresses = { [weak window] in window?.windowNumber == $0 && !isTyping() }
            runListener(hasPermission: false, window: window)
        }
    }

    deinit {
        monitors.forEach { $0?.cancel() }
        disposable.dispose()
    }

    private func runListener(hasPermission: Bool, window: PlatformWindow? = nil) {
        let interrupt: () -> Void = { [weak self] in self?.apply(.interrupted) }
        monitors = [.willSleep, .screensDidSleep, .sessionDidResignActive, .screenDidLock].map { Platform.current.workspace.observe($0, interrupt) }
        let input = Platform.current.input
        if hasPermission, let global = input.monitorGlobalShortcuts({ [weak self] in self?.apply($0) }) {
            monitors.append(global)
            return
        }
        monitors.append(input.monitorLocalShortcuts { [weak self] in self?.process($0, windowNumber: $1) })
        let application = Platform.current.application
        monitors.append(NotificationCenter.default.observe([application.notification(.didResignActive)], interrupt))
        if let window {
            monitors.append(NotificationCenter.default.observe([application.notification(.windowDidResignKey)], object: window, interrupt))
        }
    }

    func process(_ input: PlatformShortcutEvent, windowNumber: Int) {
        apply(input, acceptsPresses: acceptsPresses(windowNumber))
    }

    private func apply(_ input: PlatformShortcutEvent, acceptsPresses: Bool = true) {
        hold.apply(input, binding: binding, acceptsPresses: acceptsPresses).map { handler?($0) }
    }

    func recordShortcut(_ completion: @escaping (PushToTalkValue?) -> Void) {
        setHandler(nil) { change in
            guard case let .ended(value, isCancelled) = change else { return }
            completion(isCancelled ? nil : value)
        }
    }

    func setHandler(_ binding: PushToTalkValue?, _ handler: ((PushToTalkHold.Change) -> Void)?) {
        self.binding = binding
        self.handler = handler
        hold = PushToTalkHold()
    }
}

func withKeyboardLayout(_ settings: Signal<VoiceCallSettings, NoError>) -> Signal<VoiceCallSettings, NoError> {
    let changes = Signal<Void, NoError> { subscriber in
        let observation = NotificationCenter.default.observe([Platform.current.input.keyboardSelectionDidChange]) { subscriber.putNext(()) }
        subscriber.putNext(())
        return ActionDisposable(action: observation.cancel)
    }
    return combineLatest(settings, changes) |> map { $0.0 } |> deliverOnMainQueue
}

final class PushToTalk {
    var update: (PushToTalkEvent) -> Void = { _ in }

    private let disposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let monitor: KeyboardGlobalHandler
    private let spaceMonitor: KeyboardGlobalHandler
    private let spaceEvent = PushToTalkValue(keyCodes: [KeyboardKey.Space.rawValue], otherMouse: [], modifierFlags: [], string: "⎵")
    private var coordinator = PushToTalkCoordinator()
    private var isSpeaking = false
    private var shortcut: KeyboardShortcut?

    init(settings: Signal<VoiceCallSettings, NoError>, monitor: KeyboardGlobalHandler, spaceMonitor: KeyboardGlobalHandler) {
        self.monitor = monitor
        self.spaceMonitor = spaceMonitor
        let bindings = settings |> distinctUntilChanged(isEqual: { $0.mode == $1.mode && $0.pushToTalk == $1.pushToTalk })
            |> deliverOnMainQueue |> afterNext { [weak self] in self?.updateSettings($0) }
        disposable.set(withKeyboardLayout(bindings).start(next: { [weak self] in
            self?.shortcut = $0.mode == .none ? nil : $0.pushToTalk?.windowShortcut()
        }))
        Shortcuts.shared.callKey = { [weak self] in self?.shortcut }
    }

    deinit {
        actionDisposable.dispose()
        disposable.dispose()
        stopSpeaking()
    }

    private func configure(_ handler: KeyboardGlobalHandler, mode: VoiceChatInputMode, event: PushToTalkValue?, source: Int) {
        guard let event, mode != .none else { return handler.setHandler(nil, nil) }
        handler.setHandler(event) { [weak self] change in
            guard let self else { return }
            if mode == .pushToTalk {
                coordinator.apply(change, from: source).map(process)
            } else if coordinator.shouldToggle(change, from: source) {
                update(.toggle)
            }
        }
    }

    private func updateSettings(_ settings: VoiceCallSettings) {
        stopSpeaking()
        coordinator.reset(sharesSpace: settings.pushToTalk?.keyCodes.contains(KeyboardKey.Space.rawValue) == true)
        configure(monitor, mode: settings.mode, event: settings.pushToTalk, source: 0)
        configure(spaceMonitor, mode: settings.pushToTalk == spaceEvent ? .none : settings.mode, event: spaceEvent, source: 1)
    }

    private func process(_ change: PushToTalkHold.Change) {
        switch change {
        case .began:
            actionDisposable.set(nil)
            isSpeaking = true
            update(.speaking)
        case .ended(_, isCancelled: true):
            stopSpeaking()
        case .ended:
            actionDisposable.set((Signal<NoValue, NoError>.complete() |> delay(0.15, queue: .mainQueue())).start(completed: { [weak self] in self?.stopSpeaking() }))
        }
    }

    private func stopSpeaking() {
        guard isSpeaking else { return }
        isSpeaking = false
        update(.waiting)
    }
}
