import PlatformMac
import Carbon
import Cocoa
import HotKey
import SwiftSignalKit
import LoomAppKit
import LoomUI
import InAppSettings
import Strings
import TelegramCallsCore

private extension NSEvent {
    var isModifierPressed: Bool {
        switch KeyboardKey(rawValue: keyCode) {
        case .Shift, .RightShift: return modifierFlags.contains(.shift)
        case .Control, .RightControl: return modifierFlags.contains(.control)
        case .Option, .RightOption: return modifierFlags.contains(.option)
        case .Command: return modifierFlags.contains(.command)
        case .CapsLock: return modifierFlags.contains(.capsLock)
        case .Function: return modifierFlags.contains(.function)
        case nil where Int(keyCode) == kVK_RightCommand: return modifierFlags.contains(.command)
        default: return true
        }
    }

    var pushToTalkInput: PushToTalkInput? {
        switch type {
        case .keyDown: return .keyDown(keyCode, isRepeat: isARepeat)
        case .keyUp: return .keyUp(keyCode)
        case .otherMouseDown: return .mouseDown(buttonNumber)
        case .otherMouseUp: return .mouseUp(buttonNumber)
        case .flagsChanged: return .modifierChanged(.init(keyCode: keyCode, flag: modifierFlags.rawValue), isPressed: isModifierPressed)
        default: return nil
        }
    }
}

final class GlobalKeyboardEventTap {
    static let shared = GlobalKeyboardEventTap()

    private let lock = NSLock()
    private var subscribers: [Int: (PushToTalkInput) -> Void] = [:]
    private var nextSubscriber = 0
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscribers.count
    }

    func subscribe(_ process: @escaping (PushToTalkInput) -> Void) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        if eventTap == nil {
            let eventMask: Int32 = (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.otherMouseDown.rawValue) |
                (1 << CGEventType.otherMouseUp.rawValue) |
                (1 << CGEventType.keyUp.rawValue) |
                (1 << CGEventType.flagsChanged.rawValue)
            guard let eventTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(eventMask), callback: { _, type, event, _ in
                GlobalKeyboardEventTap.shared.handle(type: type, event: event)
                return nil
            }, userInfo: nil) else {
                return nil
            }
            let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: eventTap, enable: true)
            self.eventTap = eventTap
            self.runLoopSource = runLoopSource
            self.runLoop = runLoop
        }
        nextSubscriber += 1
        subscribers[nextSubscriber] = process
        return nextSubscriber
    }

    func unsubscribe(_ id: Int) {
        lock.lock()
        defer { lock.unlock() }
        subscribers.removeValue(forKey: id)
        guard subscribers.isEmpty, let eventTap else {
            return
        }
        CGEvent.tapEnable(tap: eventTap, enable: false)
        if let runLoopSource, let runLoop {
            CFRunLoopRemoveSource(runLoop, runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(eventTap)
        self.eventTap = nil
        self.runLoopSource = nil
        self.runLoop = nil
    }

    func handle(type: CGEventType, event: CGEvent) {
        lock.lock()
        let eventTap = self.eventTap
        let processes = subscribers.sorted { $0.key < $1.key }.map { $0.value }
        lock.unlock()
        let input: PushToTalkInput?
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            input = .interrupted
        default:
            input = processes.isEmpty ? nil : NSEvent(cgEvent: event)?.pushToTalkInput
        }
        if let input {
            processes.forEach { $0(input) }
        }
    }
}

final class KeyboardGlobalHandler {
    private static func checkPermission(prompt: Bool) -> Bool {
        if #available(macOS 10.15, *) {
            return PermissionsManager.checkInputMonitoring(withPrompt: prompt)
        }
        return PermissionsManager.checkAccessibility(withPrompt: prompt)
    }

    static func hasPermission(askPermission: Bool = true) -> Bool {
        let result = checkPermission(prompt: false)
        if !result && askPermission { requestPermission() }
        return result
    }

    static func requestPermission() { _ = checkPermission(prompt: true) }

    private var monitors: [PlatformObservation?] = []
    private var observers: [NSObjectProtocol] = []

    private var binding: PushToTalkValue?
    private var handler: ((PushToTalkHold.Change) -> Void)?
    private var hold = PushToTalkHold()

    private var globalSubscription: Int?
    
    static func getPermission() -> Signal<Bool, NoError> {
        Signal { subscriber in
            subscriber.putNext(KeyboardGlobalHandler.hasPermission(askPermission: false))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) |> deliverOnMainQueue
    }

    private let disposable = MetaDisposable()

    enum Mode {
        case local(WindowAttachment)
        case global
    }
    private let mode: Mode

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .global:
            disposable.set(KeyboardGlobalHandler.getPermission().start(next: { [weak self] in self?.runListener(hasPermission: $0) }))
        case .local:
            runListener(hasPermission: false)
        }
    }
    
    private func runListener(hasPermission: Bool) {
        monitors = [.willSleep, .screensDidSleep, .sessionDidResignActive].map {
            Platform.current.workspace.observe($0) { [weak self] in self?.releaseHeldInput() }
        }
        if hasPermission {
            globalSubscription = GlobalKeyboardEventTap.shared.subscribe { [weak self] input in
                self?.apply(input)
            }
        } else {
            monitors.append(Platform.current.input.monitorLocal(matching: [.keyUp, .keyDown, .flagsChanged, .otherMouseUp, .otherMouseDown], handler: { [weak self] event in
                self?.process(event)
                return event
            }))
            observers.append(NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didResignActive), object: nil, queue: .main, using: { [weak self] _ in
                self?.releaseHeldInput()
            }))
            if case let .local(window) = mode, let window = window.window {
                observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: { [weak self] _ in
                    self?.releaseHeldInput()
                }))
            }
        }
    }
    
    deinit {
        monitors.forEach { $0?.cancel() }
        observers.forEach(NotificationCenter.default.removeObserver)
        if let globalSubscription { GlobalKeyboardEventTap.shared.unsubscribe(globalSubscription) }
        disposable.dispose()
    }

    func releaseHeldInput() {
        apply(.interrupted)
    }

    func process(_ event: NSEvent) {
        guard let input = event.pushToTalkInput else { return }
        if case let .local(window) = mode {
            let isTyping = window.window?.hasEditableTextResponder == true
            apply(input, acceptsPresses: !isTyping && window.window?.windowNumber == event.windowNumber)
        } else {
            apply(input)
        }
    }

    private func apply(_ input: PushToTalkInput, acceptsPresses: Bool = true) {
        if let change = hold.apply(input, binding: binding, acceptsPresses: acceptsPresses) {
            handler?(change)
        }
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

final class PushToTalk {
    var update: (PushToTalkEvent) -> Void = { _ in }

    private let disposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let monitor: KeyboardGlobalHandler
    private let spaceMonitor: KeyboardGlobalHandler
    private let spaceEvent = PushToTalkValue(keyCodes: [KeyboardKey.Space.rawValue], otherMouse: [], modifierFlags: [], string: "⎵")
    private var coordinator = PushToTalkCoordinator()
    private var isSpeaking = false

    init(settings: Signal<VoiceCallSettings, NoError>, monitor: KeyboardGlobalHandler, spaceMonitor: KeyboardGlobalHandler) {
        self.monitor = monitor
        self.spaceMonitor = spaceMonitor
        disposable.set((settings |> distinctUntilChanged(isEqual: { $0.mode == $1.mode && $0.pushToTalk == $1.pushToTalk }) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.updateSettings($0)
        }))
    }

    private enum HoldSource: Int {
        case binding
        case space
    }

    private func configure(_ handler: KeyboardGlobalHandler, mode: VoiceChatInputMode, event: PushToTalkValue?, source: HoldSource) {
        guard let event, mode != .none else { return handler.setHandler(nil, nil) }
        handler.setHandler(event) { [weak self] change in
            self?.receive(change, mode: mode, source: source)
        }
    }

    private func receive(_ change: PushToTalkHold.Change, mode: VoiceChatInputMode, source: HoldSource) {
        if mode == .pushToTalk {
            if let change = coordinator.apply(change, from: source.rawValue) {
                process(change)
            }
        } else if case .ended(_, isCancelled: false) = change {
            update(.toggle)
        }
    }

    private func updateSettings(_ settings: VoiceCallSettings) {
        stopSpeaking()
        coordinator.reset()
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
            actionDisposable.set((Signal<NoValue, NoError>.complete() |> delay(0.15, queue: .mainQueue())).start(completed: { [weak self] in
                self?.stopSpeaking()
            }))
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
