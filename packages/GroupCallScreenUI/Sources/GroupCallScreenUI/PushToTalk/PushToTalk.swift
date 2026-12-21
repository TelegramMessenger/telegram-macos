import PlatformMac
import Cocoa
import TelegramContext
import HotKey
import SwiftSignalKit
import LoomAppKit
import InAppSettings
import Strings
import TelegramCallsCore

final class GlobalKeyboardEventTap {
    static let shared = GlobalKeyboardEventTap()

    private let lock = NSLock()
    private var subscribers: [Int: (NSEvent) -> Void] = [:]
    private var nextSubscriber = 0
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscribers.count
    }

    func subscribe(_ process: @escaping (NSEvent) -> Void) -> Int? {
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
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.lock()
            let eventTap = self.eventTap
            lock.unlock()
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
        default:
            lock.lock()
            let processes = subscribers.sorted { $0.key < $1.key }.map { $0.value }
            lock.unlock()
            if !processes.isEmpty, let event = NSEvent(cgEvent: event) {
                for process in processes {
                    process(event)
                }
            }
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

    private struct Handler {
        let pushToTalkValue: PushToTalkValue?
        let success: (Result) -> Void
    }

    struct Result {
        let keyCodes: [UInt16]
        let otherMouse: [Int]
        let modifierFlags: [PushToTalkValue.ModifierFlag]
        let eventType: NSEvent.EventTypeMask
    }
    

    private var monitors: [PlatformObservation?] = []
    private var observers: [NSObjectProtocol] = []

    private var keyDownHandler: Handler?
    private var keyUpHandler: Handler?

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
        if hasPermission {
            globalSubscription = GlobalKeyboardEventTap.shared.subscribe { [weak self] event in
                self?.process(event)
            }
        } else {
            monitors.append(Platform.current.input.monitorLocal(matching: [.keyUp, .keyDown, .flagsChanged, .otherMouseUp, .otherMouseDown], handler: { [weak self] event in
                guard let `self` = self else {
                    return event
                }
                self.process(event)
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

    private var downStake: [NSEvent] = []
    private var otherMouseDownStake: [NSEvent] = []
    private var flagsStake: [NSEvent] = []
    private var currentDownStake: [NSEvent] = []
    private var currentOtherMouseDownStake: [NSEvent] = []
    private var currentFlagsStake: [NSEvent] = []

    var activeCount: Int {
        currentDownStake.count + currentFlagsStake.count + currentOtherMouseDownStake.count
    }

    private func releasesHeldInput(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyUp: return currentDownStake.contains { $0.keyCode == event.keyCode }
        case .otherMouseUp: return currentOtherMouseDownStake.contains { $0.buttonNumber == event.buttonNumber }
        case .flagsChanged: return currentFlagsStake.contains { $0.keyCode == event.keyCode }
        default: return false
        }
    }

    func releaseHeldInput() {
        guard activeCount > 0 else { return }
        currentDownStake.removeAll()
        currentFlagsStake.removeAll()
        currentOtherMouseDownStake.removeAll()
        applyStake(false)
        downStake.removeAll()
        flagsStake.removeAll()
        otherMouseDownStake.removeAll()
    }

    @discardableResult func process(_ event: NSEvent) -> Bool {
        if case let .local(window) = mode, window.window?.windowNumber != event.windowNumber, !releasesHeldInput(event) {
            return false
        }
        let oldActiveCount = activeCount
        switch event.type {
        case .keyUp:
            currentDownStake.removeAll { $0.keyCode == event.keyCode }
        case .keyDown:
            if !downStake.contains(where: { $0.keyCode == event.keyCode }) { downStake.append(event) }
            if !currentDownStake.contains(where: { $0.keyCode == event.keyCode }) { currentDownStake.append(event) }
        case .otherMouseDown:
            if !otherMouseDownStake.contains(where: { $0.buttonNumber == event.buttonNumber }) { otherMouseDownStake.append(event) }
            if !currentOtherMouseDownStake.contains(where: { $0.buttonNumber == event.buttonNumber }) { currentOtherMouseDownStake.append(event) }
        case .otherMouseUp:
            currentOtherMouseDownStake.removeAll { $0.buttonNumber == event.buttonNumber }
        case .flagsChanged:
            if !flagsStake.contains(where: { $0.keyCode == event.keyCode }) { flagsStake.append(event) }
            if !currentFlagsStake.contains(where: { $0.keyCode == event.keyCode }) {
                currentFlagsStake.append(event)
            } else {
                currentFlagsStake.removeAll { $0.keyCode == event.keyCode }
            }
        default:
            break
        }

        let newActiveCount = activeCount
        if oldActiveCount != newActiveCount {
            applyStake(oldActiveCount < newActiveCount)
        }
        if activeCount == 0 {
            downStake.removeAll()
            flagsStake.removeAll()
            otherMouseDownStake.removeAll()
        }
        return false
    }

    private var isDownSent = false
    private var isUpSent = false

    private func applyStake(_ isDown: Bool) {
        let result = Result(
            keyCodes: downStake.map(\.keyCode),
            otherMouse: otherMouseDownStake.map(\.buttonNumber),
            modifierFlags: flagsStake.map { PushToTalkValue.ModifierFlag(keyCode: $0.keyCode, flag: $0.modifierFlags.rawValue) },
            eventType: isDown ? .keyDown : .keyUp
        )

        let flags = currentFlagsStake.map { PushToTalkValue.ModifierFlag(keyCode: $0.keyCode, flag: $0.modifierFlags.rawValue) }
        let keyCodes = currentDownStake.map(\.keyCode)
        let otherMouses = currentOtherMouseDownStake.map(\.buttonNumber)
        let matches: (PushToTalkValue) -> Bool = {
            $0.keyCodes.allSatisfy(keyCodes.contains) && $0.otherMouse.allSatisfy(otherMouses.contains) && $0.modifierFlags.allSatisfy(flags.contains)
        }

        if isDown {
            isUpSent = false
            if let keyDown = keyDownHandler, keyDown.pushToTalkValue.map(matches) ?? true {
                keyDown.success(result)
                isDownSent = true
            }
        } else if let keyUp = keyUpHandler, (isDownSent || keyDownHandler == nil), !isUpSent,
                  keyUp.pushToTalkValue.map({ !matches($0) }) ?? true {
            keyUp.success(result)
            isUpSent = true
        }
        if activeCount == 0 { isDownSent = false }
    }

    func setKeyDownHandler(_ pushToTalkValue: PushToTalkValue?, success: @escaping (Result) -> Void) {
        keyDownHandler = Handler(pushToTalkValue: pushToTalkValue, success: success)
    }

    func setKeyUpHandler(_ pushToTalkValue: PushToTalkValue?, success: @escaping (Result) -> Void) {
        keyUpHandler = Handler(pushToTalkValue: pushToTalkValue, success: success)
    }

    func removeHandlers() {
        keyDownHandler = nil
        keyUpHandler = nil
    }
}

final class PushToTalk {
    var update: (PushToTalkEvent) -> Void = { _ in }

    private let disposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let monitor: KeyboardGlobalHandler
    private let spaceMonitor: KeyboardGlobalHandler
    private let spaceEvent = PushToTalkValue(keyCodes: [KeyboardKey.Space.rawValue], otherMouse: [], modifierFlags: [], string: "⎵")

    init(sharedContext: any SharedAccountContextProtocol, window: Window) {
        monitor = KeyboardGlobalHandler(mode: .global)
        spaceMonitor = KeyboardGlobalHandler(mode: .local(WindowAttachment(window: window)))
        disposable.set((voiceCallSettings(sharedContext.accountManager) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.updateSettings($0)
        }))
    }

    private func configure(_ handler: KeyboardGlobalHandler, mode: VoiceChatInputMode, event: PushToTalkValue?) {
        guard let event else { handler.removeHandlers(); return }
        switch mode {
        case .pushToTalk:
            handler.setKeyDownHandler(event) { [weak self] in self?.proccess($0.eventType) }
            handler.setKeyUpHandler(event) { [weak self] in self?.proccess($0.eventType) }
        case .always:
            handler.setKeyDownHandler(event) { _ in }
            handler.setKeyUpHandler(event) { [weak self] _ in self?.update(.toggle) }
        case .none:
            handler.removeHandlers()
        }
    }

    private func updateSettings(_ settings: VoiceCallSettings) {
        configure(monitor, mode: settings.mode, event: settings.pushToTalk)
        configure(spaceMonitor, mode: settings.pushToTalk == spaceEvent ? .none : settings.mode, event: spaceEvent)
    }

    private func proccess(_ eventType: NSEvent.EventTypeMask) {
        if eventType == .keyUp {
            actionDisposable.set((Signal<NoValue, NoError>.complete() |> delay(0.15, queue: .mainQueue())).start(completed: { [weak self] in
                self?.update(.waiting)
            }))
        } else if eventType == .keyDown {
            actionDisposable.set(nil)
            update(.speaking)
        }
    }

    deinit {
        actionDisposable.dispose()
        disposable.dispose()
    }
}
