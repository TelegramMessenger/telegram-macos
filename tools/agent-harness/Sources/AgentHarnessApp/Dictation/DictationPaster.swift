import AppKit
import ApplicationServices
import Carbon.HIToolbox
import HarnessCore
import os

struct DictationFocus: Equatable, Sendable {
    var role: String?
    var subrole: String?

    var secure: Bool {
        subrole == DictationPasteRules.secureSubrole
    }
}

final class DictationPressTarget: @unchecked Sendable {
    let app: DictationPasteApp?
    fileprivate let inspected = DispatchGroup()
    private let focusValue = OSAllocatedUnfairLock<DictationFocus?>(initialState: nil)
    private let lock = NSLock()
    private var elementValue: AXUIElement?
    private var keyboardValue: DictationKeyboardFocus?

    init(app: DictationPasteApp?) {
        self.app = app
    }

    var focus: DictationFocus? {
        _ = inspected.wait(timeout: .now() + DictationPaster.focusTimeout)
        return focusValue.withLock { $0 }
    }

    fileprivate func setFocus(_ focus: DictationFocus?) {
        focusValue.withLock { $0 = focus }
    }

    var element: AXUIElement? {
        _ = inspected.wait(timeout: .now() + DictationPaster.focusTimeout)
        return lock.withLock { elementValue }
    }

    fileprivate func setElement(_ element: AXUIElement?) {
        lock.withLock { elementValue = element }
    }

    var keyboard: DictationKeyboardFocus? {
        _ = inspected.wait(timeout: .now() + DictationPaster.focusTimeout)
        return lock.withLock { keyboardValue }
    }

    fileprivate func setKeyboard(_ keyboard: DictationKeyboardFocus?) {
        lock.withLock { keyboardValue = keyboard }
    }
}

struct DictationCaret: @unchecked Sendable {
    let rect: CGRect
    let font: NSFont?
    var lineStart: CGFloat? = nil
    var right: CGFloat? = nil
    var bottom: CGFloat? = nil
}

struct DictationKeyboardFocus {
    let pid: pid_t
    let element: AXUIElement
}

struct DictationPasterEnvironment: Sendable {
    var revision: @Sendable () -> UInt64 = { 0 }
    var isAgentDesktopKey: @Sendable () -> Bool = { false }
    var post: @Sendable (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var flags: @Sendable (CGEventSourceStateID) -> UInt64 = { CGEventSource.flagsState($0).rawValue }
    var trusted: @Sendable () -> Bool = { AXIsProcessTrusted() }
    var log: @Sendable (String) -> Void = { _ in }
    var trace: @Sendable (String) -> Void = { _ in }
    var fly: @Sendable ([String], DictationCaret?) -> [Double] = { _, _ in [] }
}

final class DictationKeyLayoutCache: @unchecked Sendable {
    static let shared = DictationKeyLayoutCache()

    private let commandV = OSAllocatedUnfairLock<UInt16>(initialState: DictationKeystrokes.defaultVKeyCode)
    @MainActor private var observer: NSObjectProtocol?

    var commandVKeyCode: UInt16 {
        commandV.withLock { $0 }
    }

    @MainActor
    func start() {
        rebuild()
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                DictationKeyLayoutCache.shared.rebuild()
            }
        }
    }

    @MainActor
    func rebuild() {
        let code = Self.currentLayout().commandV
        commandV.withLock { $0 = code }
    }

    @MainActor
    static func currentLayout() -> DictationKeyLayout {
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        let asciiData = ascii.flatMap(layoutData)
        guard let data = current.flatMap(layoutData) ?? asciiData else {
            return DictationKeyLayout()
        }
        return DictationKeyLayout.build(layoutData: data, asciiCapableData: asciiData, keyboardType: UInt32(LMGetKbdType()))
    }

    static func layoutData(_ source: TISInputSource) -> Data? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        return Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    }
}

final class DictationPaster: @unchecked Sendable {
    static let shared = DictationPaster()
    static let focusTimeout: TimeInterval = 0.25

    let queue = DispatchQueue(label: "org.telegram.agent-harness.dictation.output", qos: .userInitiated)
    private let inspector = DispatchQueue(label: "org.telegram.agent-harness.dictation.focus", qos: .userInitiated, attributes: .concurrent)
    private let typist = DispatchQueue(label: "org.telegram.agent-harness.dictation.typist", qos: .userInteractive)
    private var typedBy = DispatchTime.now()
    private let typingLock = NSLock()
    private var typing = DictationTypistQueue<TypedPiece>()

    private struct TypedPiece {
        let piece: String
        let events: [CGEvent]
        let trusted: Bool
        var edit: (@Sendable () -> Void)? = nil
    }

    private enum LiveMode {
        case edit
        case append
    }

    private struct LiveEdit {
        var plan: DictationLiveEdit
        let editor: DictationFieldEditor
        var earlier: DictationContinuation?
    }
    private let environmentValue = OSAllocatedUnfairLock(initialState: DictationPasterEnvironment())
    private let lastText = OSAllocatedUnfairLock<String?>(initialState: nil)
    private let pasteboard = NSPasteboard.general
    private var restore = DictationClipboardRestore()
    private var prepared: DictationPreparedClipboard?
    private var continuation: DictationContinuation?
    private var live: [UInt64: DictationLiveTyping] = [:]
    private var modes: [UInt64: LiveMode] = [:]
    private var edits: [UInt64: LiveEdit] = [:]
    private var closed: Set<UInt64> = []

    var environment: DictationPasterEnvironment {
        get { environmentValue.withLock { $0 } }
        set { environmentValue.withLock { $0 = newValue } }
    }

    var hasLastDictation: Bool {
        lastText.withLock { $0 != nil }
    }

    @MainActor
    func captureTarget(firstTap: DictationPressTarget? = nil) -> DictationPressTarget {
        let target = DictationPressTarget(app: NSWorkspace.shared.frontmostApplication.map(Self.app))
        guard let pid = target.app?.pid, environment.trusted() else {
            return target
        }
        let trace = environment.trace
        inspector.async(group: target.inspected) {
            target.setFocus(Self.focus(pid: pid))
            target.setElement(Self.focusedElement(pid: pid))
            let keyboard = firstTap?.keyboard ?? Self.keyboardFocus()
            target.setKeyboard(keyboard)
            trace("dictation target: \(Self.name(pid)), keyboard in \(Self.name(keyboard?.pid))\(firstTap == nil ? "" : " at the first tap")")
        }
        return target
    }

    func prepareClipboard() {
        queue.async { [self] in
            let changeCount = pasteboard.changeCount
            guard prepared?.changeCount != changeCount else { return }
            prepared = nil
            do {
                let snapshot = try DictationClipboard.capture(pasteboardNamed: pasteboard.name.rawValue, slow: slowFlavor)
                prepared = DictationPreparedClipboard(changeCount: changeCount, snapshot: snapshot)
            } catch {
                environment.log("dictation clipboard capture failed: \(HarnessMessage.diagnostic(error))")
            }
        }
    }

    func paste(_ text: String, target: DictationPressTarget?, mode: DictationPasteMode, keepOnClipboard: Bool, session: UInt64? = nil, commit: @escaping @Sendable () -> Bool, completion: @escaping @Sendable (DictationPasteOutcome) -> Void) {
        queue.async { [self] in
            if let session {
                close(session)
            }
            if let session, let state = edits.removeValue(forKey: session), mode == .continue {
                completion(finishEdit(state, text: text, target: target, keep: keepOnClipboard, commit: commit))
                return
            }
            if let session, let state = live.removeValue(forKey: session), !state.typed.isEmpty, mode == .continue {
                completion(finishLive(state, text: text, target: target, keep: keepOnClipboard, commit: commit))
                return
            }
            completion(run(text, target: target, mode: mode, keep: keepOnClipboard, commit: commit))
        }
    }

    func typeLive(session: UInt64, heard: String, stable: String?, target: DictationPressTarget?, commit: @escaping @Sendable () -> Bool) {
        queue.async { [self] in
            let environment = environment
            guard !closed.contains(session) else { return }
            if modes[session] == nil {
                guard !DictationText.clean(heard).isEmpty, commit(), liveAllowed(target, environment: environment) else { return }
                let field = environment.trusted() ? target?.element.flatMap(DictationField.editable) : nil
                modes[session] = field == nil ? .append : .edit
                if let field {
                    edits[session] = LiveEdit(plan: DictationLiveEdit(), editor: DictationFieldEditor(field: field))
                }
                environment.trace("dictation live: \(field == nil ? "typing words once they are sure" : "editing the field in place") in \(Self.name(target?.app?.pid))")
            }
            switch modes[session] {
            case .edit:
                typeEditing(session: session, heard: heard, target: target, commit: commit, environment: environment)
            case .append:
                if let stable {
                    typeAppending(session: session, committed: stable, target: target, commit: commit)
                }
            case nil:
                break
            }
        }
    }

    private func typeEditing(session: UInt64, heard: String, target: DictationPressTarget?, commit: () -> Bool, environment: DictationPasterEnvironment) {
        guard var state = edits[session], !state.editor.halted, commit() else { return }
        guard !edits.keys.contains(where: { $0 < session }) else { return }
        guard liveAllowed(target, environment: environment) else {
            if !state.plan.region.isEmpty {
                state.editor.halt("the field lost the keyboard")
            }
            return
        }
        if !state.plan.started {
            state.plan.started = true
            if DictationPasteRules.resetsContinuation(press: target?.app, front: Self.frontApp()) {
                continuation = nil
            }
            state.earlier = continuation
            state.plan.previous = DictationContinuation.previous(continuation, mode: .continue, revision: environment.revision()) ?? Self.precedingText()
        }
        let before = state.plan.region
        let steps = state.plan.plan(heard)
        edits[session] = state
        guard !steps.isEmpty else { return }
        schedule(steps, before: before, editor: state.editor, environment: environment)
        continuation = DictationContinuation(revision: environment.revision(), inserted: state.plan.region)
    }

    private func schedule(_ steps: [DictationLiveEditStep], before: String, editor: DictationFieldEditor, environment: DictationPasterEnvironment) {
        var region = before
        for step in steps {
            switch step {
            case let .append(text):
                let pieces = DictationFlight.pieces(text)
                let words = pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let landings = words.contains(where: \.isEmpty) ? [] : environment.fly(pieces, Self.caret())
                let now = DispatchTime.now()
                for (index, piece) in pieces.enumerated() {
                    let prior = region
                    region += piece
                    let after = region
                    let delay = landings.isEmpty ? 0 : landings[min(index, landings.count - 1)]
                    enqueue(edit: { editor.apply(.append(piece), before: prior, after: after) }, piece: piece, at: max(now + delay, typedBy), environment: environment)
                }
            case .replace:
                let prior = region
                region = DictationLiveEdit.applying(step, to: region)
                let after = region
                enqueue(edit: { editor.apply(step, before: prior, after: after) }, piece: "", at: max(DispatchTime.now(), typedBy), environment: environment)
            }
        }
    }

    private func enqueue(edit: @escaping @Sendable () -> Void, piece: String, at deadline: DispatchTime, environment: DictationPasterEnvironment) {
        typedBy = deadline
        typingLock.withLock { typing.add(TypedPiece(piece: piece, events: [], trusted: true, edit: edit), due: deadline.uptimeNanoseconds) }
        typist.asyncAfter(deadline: deadline) { [self] in
            postDue(environment: environment, force: false)
        }
    }

    private func finishEdit(_ state: LiveEdit, text: String, target: DictationPressTarget?, keep: Bool, commit: () -> Bool) -> DictationPasteOutcome {
        var state = state
        let environment = environment
        if !state.editor.halted, commit(), liveAllowed(target, environment: environment) {
            if !state.plan.started {
                state.plan.started = true
                state.earlier = continuation
                state.plan.previous = DictationContinuation.previous(continuation, mode: .continue, revision: environment.revision()) ?? Self.precedingText()
            }
            let before = state.plan.region
            let steps = state.plan.plan(text)
            schedule(steps, before: before, editor: state.editor, environment: environment)
            drainTypist()
            if !state.editor.halted {
                environment.trace("dictation live: the field holds the final \(state.plan.region.count) characters, edited in place")
                lastText.withLock { $0 = text }
                continuation = DictationContinuation(revision: environment.revision(), inserted: state.plan.region)
                if keep {
                    restore.keep()
                    try? Self.write(text, transient: false, to: pasteboard)
                }
                return .typed
            }
        } else {
            drainTypist()
        }
        let confirmed = state.editor.confirmed
        environment.trace("dictation live: stopped editing in place (\(state.editor.reason ?? "dictation ended elsewhere")), \(confirmed.count) characters stay")
        continuation = confirmed.isEmpty ? state.earlier : DictationContinuation(revision: environment.revision(), inserted: confirmed)
        guard !DictationText.clean(confirmed).isEmpty else {
            let outcome = run(text, target: target, mode: .continue, keep: keep, commit: commit)
            lastText.withLock { $0 = text }
            return outcome
        }
        return finishLive(DictationLiveTyping(previous: state.plan.previous, consumed: DictationText.clean(confirmed), typed: confirmed), text: text, target: target, keep: keep, commit: commit)
    }

    private func close(_ session: UInt64) {
        modes[session] = nil
        closed.insert(session)
        closed = closed.filter { $0 + 64 > session }
    }

    func cancelLive(session: UInt64) {
        queue.async { [self] in
            close(session)
            live[session] = nil
            guard var state = edits.removeValue(forKey: session), !state.editor.halted, !state.plan.region.isEmpty else { return }
            let environment = environment
            let before = state.plan.region
            let steps = state.plan.plan("")
            schedule(steps, before: before, editor: state.editor, environment: environment)
            drainTypist()
            environment.trace("dictation live: no dictation to keep, \(state.editor.halted ? "the words could not be taken back" : "the words were taken back")")
            if !state.editor.halted {
                continuation = state.earlier
            }
        }
    }

    private func typeAppending(session: UInt64, committed: String, target: DictationPressTarget?, commit: () -> Bool) {
        var state = live[session] ?? DictationLiveTyping()
        guard state.adds(committed), commit() else { return }
        let environment = environment
        guard liveAllowed(target, environment: environment) else {
            if !state.typed.isEmpty {
                state.halt()
                live[session] = state
            }
            return
        }
        if !state.started {
            state.started = true
            if DictationPasteRules.resetsContinuation(press: target?.app, front: Self.frontApp()) {
                continuation = nil
            }
            state.previous = DictationContinuation.previous(continuation, mode: .continue, revision: environment.revision()) ?? (environment.trusted() ? Self.precedingText() : nil)
        }
        guard let chunk = state.chunk(committed: committed) else {
            live[session] = state
            return
        }
        guard DictationKeystrokes.typingEvents(chunk) != nil else {
            live[session] = state
            return
        }
        typeFlying(chunk, environment: environment)
        environment.trace("dictation live: typed \(chunk.count) characters into \(Self.name(Self.frontApp()?.pid))")
        live[session] = state
        continuation = DictationContinuation(revision: environment.revision(), inserted: state.typed)
    }

    func endLive(session: UInt64) {
        queue.async { [self] in
            close(session)
            live[session] = nil
            edits[session] = nil
        }
    }

    private func liveAllowed(_ target: DictationPressTarget?, environment: DictationPasterEnvironment) -> Bool {
        let trusted = environment.trusted()
        let front = Self.frontApp()
        let moved = keyboardMoved(target, trusted: trusted)
        let route = DictationPasteRules.route(mode: .continue, press: target?.app, front: front, secureAtPress: target?.focus?.secure == true, secureNow: trusted && Self.secure(front), trusted: trusted, agentDesktopKey: environment.isAgentDesktopKey(), secureInput: DictationEventTap.secureEventInputEnabled, keyboardMoved: moved)
        let same: Bool
        if let pid = front?.pid, let pressed = target?.element, let now = Self.focusedElement(pid: pid) {
            same = CFEqual(pressed, now)
        } else {
            same = false
        }
        return DictationLiveTyping.allows(route: route, press: target?.app, front: front, sameElement: same)
    }

    private func finishLive(_ state: DictationLiveTyping, text: String, target: DictationPressTarget?, keep: Bool, commit: () -> Bool) -> DictationPasteOutcome {
        var state = state
        let environment = environment
        let rest = state.remainder(final: text)
        environment.trace("dictation live: \(state.typed.count) characters typed live, \(DictationText.clean(rest).count) left to add")
        guard !DictationText.clean(rest).isEmpty else {
            lastText.withLock { $0 = text }
            continuation = DictationContinuation(revision: environment.revision(), inserted: state.typed)
            if keep {
                restore.keep()
                try? Self.write(text, transient: false, to: pasteboard)
            }
            return .typed
        }
        guard liveAllowed(target, environment: environment) else {
            let outcome = run(DictationText.clean(rest), target: target, mode: .standalone, keep: keep, commit: commit)
            lastText.withLock { $0 = text }
            return outcome
        }
        let pastes = DictationLiveTyping.pastes(rest)
        if pastes {
            waitForModifiers(environment)
        }
        flyBeforePaste(rest, environment: environment)
        let result = outcome(of: {
            if pastes {
                try pasteThroughClipboard(rest, mode: .continue, keep: keep, commit: commit)
            } else {
                try type(rest, mode: .continue, keep: false, commit: commit)
            }
        }, success: pastes ? .pasted : .typed, text: text)
        if result == .pasted || result == .typed {
            continuation = DictationContinuation(revision: environment.revision(), inserted: state.typed)
            if keep && !pastes {
                restore.keep()
                try? Self.write(text, transient: false, to: pasteboard)
            }
        }
        return result
    }

    func pasteLast(keepOnClipboard: Bool, completion: @escaping @Sendable (DictationPasteOutcome) -> Void) {
        guard let text = lastText.withLock({ $0 }) else {
            return
        }
        paste(text, target: nil, mode: .standalone, keepOnClipboard: keepOnClipboard, commit: { true }, completion: completion)
    }

    func flushRestore() {
        queue.sync {
            restoreNow(generation: restore.generation)
        }
    }

    private func run(_ text: String, target: DictationPressTarget?, mode: DictationPasteMode, keep: Bool, commit: () -> Bool) -> DictationPasteOutcome {
        let environment = environment
        let trusted = environment.trusted()
        let press = target?.app
        var front = Self.frontApp()
        var route = DictationPasteRules.route(mode: mode, press: press, front: front, secureAtPress: target?.focus?.secure == true, secureNow: trusted && Self.secure(front), trusted: trusted, agentDesktopKey: environment.isAgentDesktopKey(), secureInput: DictationEventTap.secureEventInputEnabled, keyboardMoved: keyboardMoved(target, trusted: trusted))
        if case .reactivate(let app) = route {
            if reactivate(app) {
                front = Self.frontApp()
                let moved = keyboardMoved(target, trusted: trusted)
                route = Self.secure(front) ? .secureField : moved.map { .copy(DictationPasteRules.keyboardMovedMessage(to: $0.app)) } ?? .paste
            } else {
                route = .copy(DictationPasteRules.copiedMessage)
            }
        }
        if route != .paste {
            environment.trace("dictation paste: route \(Self.name(route)) for \(Self.name(front?.pid)), pressed in \(Self.name(press?.pid))")
        }
        switch route {
        case .secureField:
            return .secureField
        case .copy(let message):
            return outcome(of: { try copyOnly(text, commit: commit) }, success: .copied(message), text: text)
        case .paste, .reactivate:
            if DictationPasteRules.resetsContinuation(press: press, front: front) {
                continuation = nil
            }
            waitForModifiers(environment)
            let revision = environment.revision()
            let joined = DictationPasteRules.text(text, continuing: DictationContinuation.previous(continuation, mode: mode, revision: revision) ?? (trusted ? Self.precedingText() : nil))
            let typing = front?.bundleURL.map { DictationChromium.hasClipboardRace(bundle: $0) } ?? false
            flyBeforePaste(joined, environment: environment)
            environment.trace("dictation paste: \(joined.count) characters through \(typing ? "typing" : "the clipboard") into \(Self.name(front?.pid)), pressed in \(Self.name(press?.pid))")
            let result = outcome(of: {
                if typing {
                    try type(joined, mode: mode, keep: keep, commit: commit)
                } else {
                    try pasteThroughClipboard(joined, mode: mode, keep: keep, commit: commit)
                }
            }, success: typing ? .typed : .pasted, text: text)
            if result == .pasted || result == .typed {
                continuation = mode == .standalone ? nil : DictationContinuation(revision: revision, inserted: joined)
            }
            return result
        }
    }

    private func outcome(of action: () throws -> Void, success: DictationPasteOutcome, text: String) -> DictationPasteOutcome {
        do {
            try action()
            lastText.withLock { $0 = text }
            return success
        } catch DictationPasteError.cancelled {
            return .cancelled
        } catch {
            environment.log("dictation paste failed: \(HarnessMessage.diagnostic(error))")
            return .failed(error.localizedDescription)
        }
    }

    private func copyOnly(_ text: String, commit: () -> Bool) throws {
        try DictationClipboard.commitPrepared(prepare: {}, commit: commit) { (_: Void) in
            prepared = nil
            restore.keep()
            try Self.write(text, transient: false, to: pasteboard)
        }
    }

    private func type(_ text: String, mode: DictationPasteMode, keep: Bool, commit: () -> Bool) throws {
        try DictationClipboard.commitPrepared(prepare: {}, commit: commit) { (_: Void) in
            if mode == .standalone {
                continuation = nil
            }
            guard let events = DictationKeystrokes.typingEvents(text) else {
                throw DictationPasteError.event
            }
            let post = environment.post
            events.forEach(post)
            if keep {
                restore.keep()
                try? Self.write(text, transient: false, to: pasteboard)
            }
        }
    }

    private func pasteThroughClipboard(_ text: String, mode: DictationPasteMode, keep: Bool, commit: () -> Bool) throws {
        let name = pasteboard.name.rawValue
        let generation = try DictationClipboard.commitPrepared(prepare: { () throws -> (snapshot: DictationClipboardSnapshot, changeCount: Int) in
            let taken = prepared
            prepared = nil
            return try DictationClipboard.snapshotForPaste(prepared: taken, changeCount: { pasteboard.changeCount }, capture: {
                try DictationClipboard.capture(pasteboardNamed: name, slow: slowFlavor)
            })
        }, commit: commit) { previous -> UInt64? in
            if mode == .standalone {
                continuation = nil
            }
            do {
                try Self.write(text, transient: !keep, to: pasteboard)
            } catch {
                if let restorable = previous.snapshot.restorable {
                    try? DictationClipboard.restore(restorable, pasteboardNamed: name)
                }
                throw error
            }
            if keep {
                restore.keep()
                return nil
            }
            return restore.register(previous: previous.snapshot.restorable, previousChangeCount: previous.changeCount, insertedChangeCount: pasteboard.changeCount)
        }
        let post = environment.post
        let vKey = DictationKeyLayoutCache.shared.commandVKeyCode
        let trusted = environment.trusted()
        let log = environment.log
        try DictationClipboard.complete(post: {
            if trusted, let app = Self.insertedOffKey(text) {
                log("dictation keys would reach another window of \(app); inserted \(text.count) characters through Accessibility")
                return
            }
            guard let events = DictationKeystrokes.pasteEvents(vKeyCode: vKey) else {
                throw DictationPasteError.event
            }
            events.forEach(post)
            environment.trace("dictation paste: ⌘V posted (key \(vKey)), modifiers held \(String(environment.flags(.combinedSessionState), radix: 16))")
        }, scheduleRestore: {
            guard let generation else { return }
            queue.asyncAfter(deadline: DictationClock.dispatchTime(DictationClock.now() + DictationClipboard.restoreDelay)) { [self] in
                restoreNow(generation: generation)
            }
        }, wait: { delay in
            Thread.sleep(forTimeInterval: Double(delay) / Double(DictationClock.second))
        })
    }

    private func restoreNow(generation: UInt64) {
        guard let snapshot = restore.take(generation: generation, changeCount: pasteboard.changeCount) else {
            return
        }
        do {
            try DictationClipboard.restore(snapshot, pasteboardNamed: pasteboard.name.rawValue)
        } catch {
            environment.log("dictation clipboard restore failed: \(HarnessMessage.diagnostic(error))")
        }
    }

    private func reactivate(_ app: DictationPasteApp) -> Bool {
        guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated else {
            return false
        }
        running.activate(options: [])
        let deadline = DictationClock.now() + DictationPasteRules.activationLimit
        while Self.frontApp()?.pid != app.pid {
            guard DictationClock.now() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: Double(DictationPasteRules.activationPoll) / Double(DictationClock.second))
        }
        Thread.sleep(forTimeInterval: Double(DictationPasteRules.activationSettle) / Double(DictationClock.second))
        return Self.frontApp()?.pid == app.pid
    }

    private func keyboardMoved(_ target: DictationPressTarget?, trusted: Bool) -> DictationKeyboardMove? {
        guard trusted, let pressed = target?.keyboard, let now = Self.keyboardFocus() else {
            return nil
        }
        guard DictationPasteRules.keyboardMoved(atPress: pressed.pid, pressApp: target?.app?.pid, now: now.pid) else {
            return nil
        }
        environment.trace("dictation keyboard moved from \(Self.name(pressed.pid)) to \(Self.name(now.pid))")
        return DictationKeyboardMove(pid: now.pid, app: NSRunningApplication(processIdentifier: now.pid)?.localizedName)
    }

    private func typeFlying(_ text: String, environment: DictationPasterEnvironment) {
        let pieces = DictationFlight.pieces(text)
        let words = pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let landings = words.contains(where: \.isEmpty) ? [] : environment.fly(pieces, environment.trusted() ? Self.caret() : nil)
        let now = DispatchTime.now()
        let trusted = environment.trusted()
        for (index, piece) in pieces.enumerated() {
            let delay = landings.isEmpty ? 0 : landings[min(index, landings.count - 1)]
            let deadline = max(now + delay, typedBy)
            typedBy = deadline
            guard let events = DictationKeystrokes.typingEvents(piece) else { continue }
            typingLock.withLock { typing.add(TypedPiece(piece: piece, events: events, trusted: trusted), due: deadline.uptimeNanoseconds) }
            let environment = environment
            typist.asyncAfter(deadline: deadline) { [self] in
                postDue(environment: environment, force: false)
            }
        }
    }

    private func postDue(environment: DictationPasterEnvironment, force: Bool) {
        while let next = typingLock.withLock({ typing.next(now: force ? .max : DispatchTime.now().uptimeNanoseconds) }) {
            if let edit = next.edit {
                edit()
                continue
            }
            if next.trusted, let app = Self.insertedOffKey(next.piece) {
                environment.log("dictation keys would reach another window of \(app); inserted \(next.piece.count) characters through Accessibility")
                continue
            }
            next.events.forEach(environment.post)
        }
    }

    private func drainTypist() {
        let now = DispatchTime.now()
        if typedBy > now {
            Thread.sleep(forTimeInterval: Double(typedBy.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9)
        }
        let environment = environment
        typist.sync { [self] in
            postDue(environment: environment, force: true)
        }
    }

    private func flyBeforePaste(_ text: String, environment: DictationPasterEnvironment) {
        drainTypist()
        let pieces = DictationFlight.pieces(text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let last = environment.fly(pieces, environment.trusted() ? Self.caret() : nil).last else { return }
        Thread.sleep(forTimeInterval: last)
    }

    private func waitForModifiers(_ environment: DictationPasterEnvironment) {
        let deadline = DictationClock.now() + DictationPasteRules.modifierLimit
        while DictationKeystrokes.modifiersHeld(environment.flags(.combinedSessionState)) || DictationKeystrokes.modifiersHeld(environment.flags(.hidSystemState)) {
            guard DictationClock.now() < deadline else {
                return
            }
            Thread.sleep(forTimeInterval: Double(DictationPasteRules.modifierPoll) / Double(DictationClock.second))
        }
    }

    private func slowFlavor(_ type: String, _ seconds: TimeInterval) {
        environment.log("dictation clipboard format \(type) took \(Int(seconds * 1000)) ms")
    }

    static func write(_ text: String, transient: Bool, to pasteboard: NSPasteboard) throws {
        let item = NSPasteboardItem()
        if transient {
            for marker in DictationClipboard.markers where !item.setData(Data(), forType: NSPasteboard.PasteboardType(marker)) {
                throw DictationPasteError.write
            }
        }
        guard item.setString(text, forType: .string) else {
            throw DictationPasteError.write
        }
        if transient {
            pasteboard.prepareForNewContents(with: .currentHostOnly)
        } else {
            pasteboard.clearContents()
        }
        guard pasteboard.writeObjects([item]) else {
            throw DictationPasteError.write
        }
    }

    static func name(_ route: DictationPasteRoute) -> String {
        switch route {
        case .paste: return "paste"
        case .reactivate(let app): return "reactivate \(app.bundleIdentifier ?? "\(app.pid)")"
        case .copy: return "copy"
        case .secureField: return "secure field"
        }
    }

    static func caretProbe() -> [String: Any] {
        guard let focus = textFocus() else {
            return ["error": "no focused element"]
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focus.element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return ["error": "no selected range"]
        }
        var range = CFRange()
        AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range)
        var result: [String: Any] = ["pid": focus.pid, "range": [range.location, range.length], "primaryHeight": CGDisplayBounds(CGMainDisplayID()).height]
        let end = range.location + range.length
        for (name, query) in [("empty", CFRange(location: end, length: 0)), ("previous", CFRange(location: max(end - 1, 0), length: end > 0 ? 1 : 0))] {
            var argument = query
            guard let parameter = AXValueCreate(.cfRange, &argument) else { continue }
            var bounds: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(focus.element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &bounds) == .success, let bounds, CFGetTypeID(bounds) == AXValueGetTypeID() else {
                result[name] = "none"
                continue
            }
            var rect = CGRect.zero
            AXValueGetValue(unsafeDowncast(bounds, to: AXValue.self), .cgRect, &rect)
            result[name] = [rect.minX, rect.minY, rect.width, rect.height]
        }
        result["caret"] = caretRect().map { [$0.minX, $0.minY, $0.width, $0.height] } ?? "none"
        result["font"] = textFont(focus.element).map { "\($0.fontName) \($0.pointSize)" } ?? "none"
        return result
    }

    static func insertedOffKey(_ text: String) -> String? {
        guard let focus = textFocus(), DictationKeyRouting.misrouted(focusedWindow: focusedWindow(pid: focus.pid), elementWindow: window(of: focus.element), equal: { CFEqual($0, $1) }) else {
            return nil
        }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(focus.element, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue else {
            return nil
        }
        let before = characterCount(focus.element)
        guard AXUIElementSetAttributeValue(focus.element, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
            return nil
        }
        guard DictationKeyRouting.inserted(before: before, after: characterCount(focus.element), text: text) else {
            return nil
        }
        return name(focus.pid)
    }

    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Float(focusTimeout))
        return element(application, kAXFocusedWindowAttribute)
    }

    static func window(of element: AXUIElement) -> AXUIElement? {
        self.element(element, kAXWindowAttribute)
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func characterCount(_ element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    static func precedingText() -> String? {
        guard let focus = textFocus(), Self.focus(pid: focus.pid)?.secure != true else {
            return nil
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focus.element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range), range.location > 0 else {
            return nil
        }
        let length = min(range.location, 3)
        var query = CFRange(location: range.location - length, length: length)
        guard let parameter = AXValueCreate(.cfRange, &query) else {
            return nil
        }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(focus.element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text) == .success, let string = text as? String, !string.isEmpty else {
            return nil
        }
        return string
    }

    static func caret() -> DictationCaret? {
        guard let rect = caretRect() else {
            return nil
        }
        guard let focus = textFocus() else {
            return DictationCaret(rect: rect, font: nil)
        }
        let primary = CGDisplayBounds(CGMainDisplayID()).height
        let field = frame(focus.element).map { DictationFlight.appKitRect(fromAccessibility: $0, primaryHeight: primary) }
        let first = bounds(focus.element, CFRange(location: 0, length: 1)).map { DictationFlight.appKitRect(fromAccessibility: $0, primaryHeight: primary) }
        let lineStart = first.flatMap { rect in field.map { $0.minX - 1 <= rect.minX && rect.minX < $0.maxX } ?? true ? rect.minX : nil } ?? rect.minX
        return DictationCaret(rect: rect, font: textFont(focus.element), lineStart: lineStart, right: field.map { $0.maxX - 4 }, bottom: field?.minY)
    }

    static func textFont(_ element: AXUIElement) -> NSFont? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range), range.location + range.length > 0 else {
            return nil
        }
        var query = CFRange(location: range.location + range.length - 1, length: 1)
        guard let parameter = AXValueCreate(.cfRange, &query) else {
            return nil
        }
        var attributed: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXAttributedStringForRangeParameterizedAttribute as CFString, parameter, &attributed) == .success, let string = attributed as? NSAttributedString, string.length > 0 else {
            return nil
        }
        guard let font = string.attribute(NSAttributedString.Key("AXFont"), at: 0, effectiveRange: nil) as? [String: Any], let size = (font["AXFontSize"] as? NSNumber).map({ CGFloat($0.doubleValue) }), size > 4, size < 80 else {
            return nil
        }
        let name = font["AXFontName"] as? String
        return name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
    }

    static func caretRect() -> CGRect? {
        guard let focus = textFocus() else {
            return nil
        }
        let element = focus.element
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range) else {
            return nil
        }
        let end = range.location + range.length
        let primary = CGDisplayBounds(CGMainDisplayID()).height
        let queries = end > 0 ? [CFRange(location: end - 1, length: 1), CFRange(location: end, length: 0)] : [CFRange(location: 0, length: 0)]
        for query in queries {
            guard var rect = bounds(element, query) else {
                continue
            }
            if query.length == 1 {
                rect = CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height)
            } else if let frame = frame(element) {
                rect = DictationFlight.insideField(rect, field: frame)
            }
            let flipped = DictationFlight.appKitRect(fromAccessibility: rect, primaryHeight: primary)
            if DictationFlight.plausibleCaret(flipped) {
                return flipped
            }
        }
        return nil
    }

    static func bounds(_ element: AXUIElement, _ query: CFRange) -> CGRect? {
        var argument = query
        guard let parameter = AXValueCreate(.cfRange, &argument) else {
            return nil
        }
        var bounds: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &bounds) == .success, let bounds, CFGetTypeID(bounds) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        guard AXValueGetValue(unsafeDowncast(bounds, to: AXValue.self), .cgRect, &rect) else {
            return nil
        }
        return rect
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success, let position, CFGetTypeID(position) == AXValueGetTypeID(),
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success, let size, CFGetTypeID(size) == AXValueGetTypeID() else {
            return nil
        }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin), AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else {
            return nil
        }
        return CGRect(origin: origin, size: extent)
    }

    static func textFocus() -> DictationKeyboardFocus? {
        guard let focus = keyboardFocus(), DictationKeyRouting.canReachText(pid: focus.pid, own: getpid(), onMain: Thread.isMainThread) else {
            return nil
        }
        return focus
    }

    static func keyboardFocus() -> DictationKeyboardFocus? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Float(focusTimeout))
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(value, to: AXUIElement.self)
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else {
            return nil
        }
        return DictationKeyboardFocus(pid: pid, element: element)
    }

    static func name(_ pid: pid_t?) -> String {
        guard let pid else {
            return "nothing"
        }
        return "\(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid") \(pid)"
    }

    static func frontApp() -> DictationPasteApp? {
        NSWorkspace.shared.frontmostApplication.map(app)
    }

    static func app(_ running: NSRunningApplication) -> DictationPasteApp {
        DictationPasteApp(pid: running.processIdentifier, bundleIdentifier: running.bundleIdentifier, bundleURL: running.bundleURL, isTeleharness: running.processIdentifier == ProcessInfo.processInfo.processIdentifier)
    }

    static func secure(_ app: DictationPasteApp?) -> Bool {
        guard let app else {
            return false
        }
        return focus(pid: app.pid)?.secure == true
    }

    static func focus(pid: pid_t) -> DictationFocus? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Float(focusTimeout))
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeDowncast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, Float(focusTimeout))
        return DictationFocus(role: attribute(element, kAXRoleAttribute), subrole: attribute(element, kAXSubroleAttribute))
    }

    static func focusedElement(pid: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Float(focusTimeout))
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
