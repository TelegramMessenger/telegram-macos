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
        let previousCount = activeCount
        switch input {
        case let .keyUp(code): held.keyCodes.removeAll { $0 == code }
        case let .mouseUp(button): held.otherMouse.removeAll { $0 == button }
        case let .modifierChanged(code, _, _) where held.modifierFlags.contains { $0.keyCode == code }:
            held.modifierFlags.removeAll { $0.keyCode == code }
        case .interrupted:
            defer { self = PushToTalkHold() }
            return isActive ? .ended(held, isCancelled: true) : nil
        case let .keyDown(code, isRepeat: false) where acceptsPresses && !held.keyCodes.contains(code):
            held.keyCodes.append(code)
        case let .mouseDown(button) where acceptsPresses && !held.otherMouse.contains(button):
            held.otherMouse.append(button)
        case let .modifierChanged(code, flags, isPressed: true) where acceptsPresses:
            held.modifierFlags.append(.init(keyCode: code, flag: flags))
        default: break
        }
        if !isActive, activeCount > previousCount, matches(binding) {
            isActive = true
            return .began
        }
        if isActive, activeCount < previousCount, binding == nil || !matches(binding) {
            isActive = false
            return .ended(previous, isCancelled: false)
        }
        return nil
    }

    private func matches(_ binding: PushToTalkValue?) -> Bool {
        guard let binding else { return true }
        guard !binding.keyCodes.isEmpty || !binding.otherMouse.isEmpty || !binding.modifierFlags.isEmpty else { return false }
        guard binding.keyCodes.allSatisfy(held.keyCodes.contains), binding.otherMouse.allSatisfy(held.otherMouse.contains) else { return false }
        var recorded: UInt = 0
        var pressed: UInt = 0
        for modifier in binding.modifierFlags {
            guard let match = held.modifierFlags.first(where: { $0.keyCode == modifier.keyCode }) else { return false }
            recorded |= modifier.flag
            pressed |= match.flag
        }
        return recorded == pressed
    }
}

struct PushToTalkCoordinator {
    private var activeSources: Set<Int> = []
    private var sharesSpace = false

    var isActive: Bool { !activeSources.isEmpty }

    mutating func reset(sharesSpace: Bool = false) {
        activeSources.removeAll()
        self.sharesSpace = sharesSpace
    }

    mutating func shouldToggle(_ change: PushToTalkHold.Change, from source: Int) -> Bool {
        switch change {
        case .began:
            activeSources.insert(source)
            return false
        case let .ended(_, isCancelled):
            guard activeSources.remove(source) != nil, !isCancelled else { return false }
            if sharesSpace { activeSources.removeAll() }
            return true
        }
    }

    mutating func apply(_ change: PushToTalkHold.Change, from source: Int) -> PushToTalkHold.Change? {
        switch change {
        case .began:
            let wasIdle = activeSources.isEmpty
            activeSources.insert(source)
            return wasIdle ? .began : nil
        case let .ended(value, isCancelled):
            guard activeSources.remove(source) != nil, activeSources.isEmpty else { return nil }
            return .ended(value, isCancelled: isCancelled)
        }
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
