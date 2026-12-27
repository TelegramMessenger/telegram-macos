import Foundation
import PlatformServices
import SwiftSignalKit
import InAppSettings
import Strings
import TelegramCallsCore

extension PushToTalkValue {
    fileprivate var portableBinding: PushToTalkBinding {
        PushToTalkBinding(keyCodes: keyCodes, otherMouse: otherMouse, modifierFlags: modifierFlags.map { .init(keyCode: $0.keyCode, flag: $0.flag) }, string: string)
    }

    var windowShortcut: KeyboardShortcut? {
        var held = PlatformModifierFlags(rawValue: modifierFlags.reduce(0) { $0 | $1.flag }).intersection(KeyboardShortcut.modifierMask)
        guard keyCodes.count == 1, otherMouse.isEmpty, held.rawValue.nonzeroBitCount == modifierFlags.count, let key = KeyboardKey(rawValue: keyCodes[0]) else { return nil }
        #if !os(macOS)
        guard held.remove(.command) == nil else { return nil }
        if held.remove(.control) != nil { held.insert(.command) }
        #endif
        return KeyboardShortcut(key, held)
    }
}

private extension PushToTalkBinding {
    var inAppSettingsValue: PushToTalkValue {
        PushToTalkValue(keyCodes: keyCodes, otherMouse: otherMouse, modifierFlags: modifierFlags.map { .init(keyCode: $0.keyCode, flag: $0.flag) }, string: string)
    }
}

final class KeyboardGlobalHandler {
    static func hasPermission(askPermission: Bool = true) -> Bool {
        let input = Platform.current.input
        let result = input.hasMonitoringPermission
        if !result && askPermission { input.requestMonitoringPermission() }
        return result
    }

    private var monitors: [PlatformObservation?] = []
    private var observers: [NSObjectProtocol] = []

    private var binding: PushToTalkBinding?
    private var handler: ((PushToTalkHold.Change) -> Void)?
    private var hold = PushToTalkHold()

    static func getPermission() -> Signal<Bool, NoError> {
        Signal { subscriber in
            subscriber.putNext(KeyboardGlobalHandler.hasPermission(askPermission: false))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
    }

    private let disposable = MetaDisposable()

    enum Mode {
        case local(PlatformWindow?, isTyping: () -> Bool)
        case global
    }

    private let acceptsPresses: (Int) -> Bool

    init(mode: Mode) {
        switch mode {
        case .global:
            acceptsPresses = { _ in true }
            disposable.set(KeyboardGlobalHandler.getPermission().start(next: { [weak self] in self?.runListener(hasPermission: $0) }))
        case let .local(window, isTyping):
            acceptsPresses = { [weak window] in window?.windowNumber == $0 && !isTyping() }
            runListener(hasPermission: false, window: window)
        }
    }

    private func runListener(hasPermission: Bool, window: PlatformWindow? = nil) {
        let interrupt: () -> Void = { [weak self] in self?.apply(.interrupted) }
        monitors = [.willSleep, .screensDidSleep, .sessionDidResignActive, .screenDidLock].map {
            Platform.current.workspace.observe($0, interrupt)
        }
        let input = Platform.current.input
        if hasPermission, let global = input.monitorGlobalShortcuts({ [weak self] in self?.apply($0) }) {
            monitors.append(global)
            return
        }
        monitors.append(input.monitorLocalShortcuts { [weak self] in self?.process($0, windowNumber: $1) })
        let application = Platform.current.application
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: application.notification(.didResignActive), object: nil, queue: .main) { _ in interrupt() })
        if let window {
            observers.append(center.addObserver(forName: application.notification(.windowDidResignKey), object: window, queue: .main) { _ in interrupt() })
        }
    }

    deinit {
        monitors.forEach { $0?.cancel() }
        observers.forEach(NotificationCenter.default.removeObserver)
        disposable.dispose()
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
            completion(isCancelled ? nil : value.inAppSettingsValue)
        }
    }

    func setHandler(_ binding: PushToTalkValue?, _ handler: ((PushToTalkHold.Change) -> Void)?) {
        self.binding = binding?.portableBinding
        self.handler = handler
        hold = PushToTalkHold()
    }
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
        disposable.set((settings |> distinctUntilChanged(isEqual: { $0.mode == $1.mode && $0.pushToTalk == $1.pushToTalk }) |> deliverOnMainQueue).start(next: { [weak self] in self?.updateSettings($0) }))
        Shortcuts.shared.callKey = { [weak self] in self?.shortcut }
    }

    private enum HoldSource: Int {
        case binding
        case space
    }

    private func configure(_ handler: KeyboardGlobalHandler, mode: VoiceChatInputMode, event: PushToTalkValue?, source: HoldSource) {
        guard let event, mode != .none else { return handler.setHandler(nil, nil) }
        handler.setHandler(event) { [weak self] in self?.receive($0, mode: mode, source: source) }
    }

    private func receive(_ change: PushToTalkHold.Change, mode: VoiceChatInputMode, source: HoldSource) {
        if mode == .pushToTalk {
            coordinator.apply(change, from: source.rawValue).map(process)
        } else if coordinator.shouldToggle(change, from: source.rawValue) {
            update(.toggle)
        }
    }

    private func updateSettings(_ settings: VoiceCallSettings) {
        stopSpeaking()
        shortcut = settings.mode == .none ? nil : settings.pushToTalk?.windowShortcut
        coordinator.reset(sharesSpace: settings.pushToTalk?.keyCodes.contains(KeyboardKey.Space.rawValue) == true)
        configure(monitor, mode: settings.mode, event: settings.pushToTalk, source: .binding)
        configure(spaceMonitor, mode: settings.pushToTalk == spaceEvent ? .none : settings.mode, event: spaceEvent, source: .space)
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

    deinit {
        actionDisposable.dispose()
        disposable.dispose()
        stopSpeaking()
    }
}
