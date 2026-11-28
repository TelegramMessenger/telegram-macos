import Foundation

public enum DictationInput: Equatable, Sendable {
    case flags(UInt64)
    case key(code: UInt16, down: Bool, flags: UInt64)
    case physicalKeyDown(code: UInt16)
    case mouseDown
    case tapDisabled

    var eventFlags: UInt64? {
        switch self {
        case .flags(let flags), .key(code: _, down: _, flags: let flags):
            return flags
        case .physicalKeyDown, .mouseDown, .tapDisabled:
            return nil
        }
    }

    var keyCode: UInt16? {
        switch self {
        case .key(code: let code, down: _, flags: _), .physicalKeyDown(code: let code):
            return code
        case .flags, .mouseDown, .tapDisabled:
            return nil
        }
    }
}

public enum DictationDiscardCause: String, Sendable {
    case key
    case hidKey = "hid-key"
    case mouse
    case extraModifier = "extra-modifier"
}

public enum DictationGestureAction: Equatable, Sendable {
    case start
    case finish
    case discard(DictationDiscardCause)
    case cancel
    case cancelShortcut
}

public struct DictationPhysicalKeyboard {
    public var flags: () -> UInt64
    public var keyDown: (UInt16) -> Bool

    public init(flags: @escaping () -> UInt64, keyDown: @escaping (UInt16) -> Bool) {
        self.flags = flags
        self.keyDown = keyDown
    }

    public static let neutral = DictationPhysicalKeyboard(flags: { 0 }, keyDown: { _ in false })
}

public struct DictationGesture {
    public static let minimumHold = 300 * DictationClock.millisecond
    public static let doubleTapWindow = minimumHold
    public static let bothSidesWindow = 80 * DictationClock.millisecond
    public static let chordGrace = 40 * DictationClock.millisecond
    public static let staleKeyNeutral = 100 * DictationClock.millisecond
    public static let trackedKeyRepeatTimeout = 5 * DictationClock.second
    public static let globeKeyCode: UInt16 = 179
    static let physicalHistoryLimit = 8

    public struct Configuration: Equatable, Sendable {
        public var binding: ShortcutBinding
        public var mode: DictationShortcutMode
        public var tapOrHold: Bool
        public var cancel: ShortcutBinding?

        public init(binding: ShortcutBinding = .option, mode: DictationShortcutMode = .holdOrDoubleTap, tapOrHold: Bool = false, cancel: ShortcutBinding? = .cancelDefault) {
            self.binding = binding
            self.mode = mode
            self.tapOrHold = tapOrHold
            self.cancel = cancel
        }
    }

    public enum State: Equatable, Sendable {
        case idle(lastRelease: UInt64?)
        case firstTapPressed
        case awaitingSecondTap(releasedAt: UInt64)
        case secondTapPressed(firstReleasedAt: UInt64)
        case recording(startedAt: UInt64, previousRelease: UInt64?)
        case locked
        case dirty

        public var isIdle: Bool {
            if case .idle = self {
                return true
            }
            return false
        }

        public var isPendingGesture: Bool {
            switch self {
            case .firstTapPressed, .awaitingSecondTap, .secondTapPressed:
                return true
            default:
                return false
            }
        }
    }

    struct ModifierHistory {
        var flags: UInt64 = 0
        var flagsAt: UInt64
        var sinceNeutral: UInt64 = 0
        var neutralAt: UInt64?

        init(at: UInt64) {
            flagsAt = at
        }
    }

    public static func keepsClip(pressedAt: UInt64, releasedAt: UInt64) -> Bool {
        DictationClock.elapsed(releasedAt, since: pressedAt).map { $0 >= minimumHold } ?? false
    }

    public private(set) var state: State
    public private(set) var configuration: Configuration
    public private(set) var chordBreakDeadline: UInt64?
    public var physical: DictationPhysicalKeyboard
    private var pending: Configuration?
    private var binding: ShortcutBinding
    private var toggle = false
    private var doubleTapEnabled = true
    private var doubleTapOnly = false
    private var tapOrHold = false
    private var cancel: ShortcutBinding?
    private var pressedKeys = Set<UInt16>()
    private var keyDownAt: [UInt16: UInt64] = [:]
    private var sideDownAt: [UInt64: UInt64] = [:]
    private var functionModifier: (at: UInt64, held: Bool?) = (0, nil)
    private var physicalKeyDowns: [(at: UInt64, code: UInt16)] = []
    private var modifierHistory = ModifierHistory(at: 0)
    private var ignoreBefore: UInt64?
    private var staleKeysNeutralSince: UInt64?
    private var recoveryIgnoreThrough: UInt64?
    private var recoveryUpdatedKeys = Set<UInt16>()

    public init(configuration: Configuration = Configuration(), triggerHeld: Bool = false, physical: DictationPhysicalKeyboard = .neutral) {
        self.configuration = configuration
        self.binding = configuration.binding
        self.physical = physical
        self.state = triggerHeld ? .dirty : .idle(lastRelease: nil)
        install(configuration)
    }

    public var isRecording: Bool {
        switch state {
        case .recording, .locked:
            return true
        default:
            return false
        }
    }

    public var isLocked: Bool {
        state == .locked
    }

    public var hasPendingConfiguration: Bool {
        pending != nil
    }

    public var needsStaleKeyPoll: Bool {
        switch state {
        case .dirty:
            return true
        case .idle, .locked:
            return !pressedKeys.isEmpty
        default:
            return false
        }
    }

    public mutating func apply(_ configuration: Configuration) {
        if state.isIdle || state.isPendingGesture {
            pending = nil
            install(configuration)
        } else {
            pending = configuration
        }
    }

    private mutating func installPendingIfIdle() {
        if let pending, state.isIdle || state.isPendingGesture {
            self.pending = nil
            install(pending)
        }
    }

    private mutating func install(_ configuration: Configuration) {
        self.configuration = configuration
        if configuration.binding != binding {
            binding = configuration.binding
            state = .idle(lastRelease: nil)
        }
        toggle = configuration.mode.toggle
        tapOrHold = configuration.tapOrHold
        cancel = configuration.cancel
        doubleTapEnabled = configuration.mode.doubleTapLock
        if !doubleTapEnabled, state.isIdle {
            state = .idle(lastRelease: nil)
        }
        doubleTapOnly = configuration.mode.doubleTapOnly && binding.keyCode != nil && doubleTapEnabled
        if !doubleTapOnly && state.isPendingGesture {
            state = .idle(lastRelease: nil)
        }
    }

    public mutating func suspend(at now: UInt64) -> DictationGestureAction? {
        let wasRecording = isRecording
        functionModifier = (now, nil)
        modifierHistory = ModifierHistory(at: now)
        state = .idle(lastRelease: nil)
        pressedKeys.removeAll()
        keyDownAt.removeAll()
        sideDownAt.removeAll()
        staleKeysNeutralSince = nil
        chordBreakDeadline = nil
        installPendingIfIdle()
        return wasRecording ? .cancel : nil
    }

    public mutating func waitForRelease(at now: UInt64, flags: UInt64, bindingKeyDown: Bool) {
        _ = suspend(at: now)
        ignoreBefore = now
        if bindingKeyDown, let code = binding.keyCode {
            pressedKeys.insert(code)
        }
        if flags & ShortcutFlags.modifiers != 0 || !pressedKeys.isEmpty {
            state = .dirty
        }
    }

    public mutating func lock() -> Bool {
        guard state.isIdle || state.isPendingGesture else {
            return false
        }
        state = .locked
        pressedKeys.removeAll()
        keyDownAt.removeAll()
        staleKeysNeutralSince = nil
        chordBreakDeadline = nil
        return true
    }

    public mutating func stopRecording() -> Bool {
        switch state {
        case .locked:
            state = .idle(lastRelease: nil)
        case .recording:
            state = .dirty
        default:
            return false
        }
        chordBreakDeadline = nil
        installPendingIfIdle()
        return true
    }

    public mutating func recoverStaleKeys(now: () -> UInt64, flags: () -> UInt64, keyDown: (UInt16) -> Bool) {
        guard needsStaleKeyPoll else {
            staleKeysNeutralSince = nil
            return
        }
        let mask = functionModifier.held == false ? ShortcutFlags.modifiers & ~ShortcutFlags.function : ShortcutFlags.modifiers
        if flags() & mask != 0
            || (!pressedKeys.isEmpty && pressedKeys.allSatisfy(keyDown))
            || (0..<UInt16(128)).contains(where: keyDown)
            || flags() & mask != 0 {
            staleKeysNeutralSince = nil
            return
        }
        let sampledThrough = now()
        guard let neutralSince = staleKeysNeutralSince else {
            staleKeysNeutralSince = sampledThrough
            return
        }
        if DictationClock.saturating(sampledThrough, since: neutralSince) < Self.staleKeyNeutral {
            return
        }
        let locked = state == .locked
        pressedKeys.removeAll()
        keyDownAt.removeAll()
        if !locked {
            state = .idle(lastRelease: nil)
        }
        chordBreakDeadline = nil
        staleKeysNeutralSince = nil
        recoveryIgnoreThrough = sampledThrough
        recoveryUpdatedKeys.removeAll()
        installPendingIfIdle()
    }

    public mutating func trackKeyState(_ input: DictationInput, at: UInt64) -> Bool? {
        if let code = input.keyCode, isOwnGlobeKey(code) {
            return nil
        }
        staleKeysNeutralSince = nil
        let fenced = (ignoreBefore.map { at < $0 } ?? false) || (recoveryIgnoreThrough.map { at <= $0 } ?? false)
        if case .flags(let flags) = input {
            for mask in ShortcutFlags.sides {
                if flags & mask == 0 {
                    sideDownAt[mask] = nil
                } else if sideDownAt[mask] == nil {
                    sideDownAt[mask] = at
                }
            }
        } else if input == .tapDisabled {
            sideDownAt.removeAll()
        }
        if case .flags(let flags) = input, at >= functionModifier.at {
            functionModifier = (at, flags & ShortcutFlags.function != 0)
        } else if input == .tapDisabled {
            functionModifier = (at, nil)
            modifierHistory = ModifierHistory(at: at)
        }
        if case .flags(let flags) = input, !fenced, at >= modifierHistory.flagsAt {
            modifierHistory.flags = flags
            modifierHistory.flagsAt = at
            if flags & ShortcutFlags.modifiers == 0 {
                modifierHistory.sinceNeutral = 0
                modifierHistory.neutralAt = at
            } else {
                modifierHistory.sinceNeutral |= flags & ShortcutFlags.modifiers
            }
        }
        if case .key(code: let code, down: _, flags: _) = input, let fence = recoveryIgnoreThrough {
            if at <= fence && recoveryUpdatedKeys.contains(code) {
                return nil
            }
            if at > fence {
                recoveryUpdatedKeys.insert(code)
            }
        }
        guard case .key(code: let code, down: let down, flags: _) = input else {
            return false
        }
        if down {
            keyDownAt[code] = max(keyDownAt[code] ?? at, at)
            return pressedKeys.insert(code).inserted
        }
        pressedKeys.remove(code)
        keyDownAt[code] = nil
        return false
    }

    public mutating func process(_ input: DictationInput, at now: UInt64) -> DictationGestureAction? {
        installPendingIfIdle()
        let wasLocked = isLocked
        let action = processEvent(input, at: now)
        trackChordBreak(input, at: now, action: action, wasLocked: wasLocked)
        installPendingIfIdle()
        return action
    }

    public mutating func takeChordBreak(at now: UInt64) -> Bool {
        guard let due = chordBreakDeadline, now >= due else {
            return false
        }
        chordBreakDeadline = nil
        return true
    }

    public func chordBreakApplies(physicalFlags: UInt64) -> Bool {
        binding.keyCode == nil && !binding.modifiers.fn && binding.exactModifiers(physicalFlags)
    }

    private mutating func trackChordBreak(_ input: DictationInput, at now: UInt64, action: DictationGestureAction?, wasLocked: Bool) {
        if binding.keyCode != nil || binding.modifiers.fn {
            chordBreakDeadline = nil
            return
        }
        let released: Bool
        switch input {
        case .flags(let flags), .key(code: _, down: _, flags: let flags):
            released = !binding.requiredModifiersDown(flags)
        case .tapDisabled:
            released = true
        case .physicalKeyDown, .mouseDown:
            released = false
        }
        switch action {
        case .start?:
            if case .recording = state {
                chordBreakDeadline = now + (toggle ? Self.chordGrace : Self.minimumHold)
            } else {
                chordBreakDeadline = nil
            }
        case .finish? where wasLocked && !released:
            chordBreakDeadline = now
        case .some:
            chordBreakDeadline = nil
        case nil where released:
            chordBreakDeadline = nil
        case nil:
            break
        }
    }

    private mutating func processEvent(_ input: DictationInput, at now: UInt64) -> DictationGestureAction? {
        staleKeysNeutralSince = nil
        if input == .tapDisabled {
            let wasRecording = isRecording
            functionModifier = (now, nil)
            modifierHistory = ModifierHistory(at: now)
            state = .dirty
            return wasRecording ? .cancel : nil
        }
        if let ignoreBefore, now < ignoreBefore {
            return nil
        }
        let prior = modifierHistory
        guard let freshKeyDown = trackKeyState(input, at: now) else {
            return nil
        }
        let bindingPress = isBindingPress(input, freshKeyDown: freshKeyDown, priorFlags: prior.flags)

        if let through = recoveryIgnoreThrough, now <= through {
            let neutral = input.eventFlags.map { $0 & ShortcutFlags.modifiers == 0 && pressedKeys.isEmpty } ?? false
            if !neutral && (state.isIdle || state == .dirty) {
                state = .dirty
            }
            return nil
        }

        if freshKeyDown, toggle, isRecording, case .key(code: let code, down: true, flags: let flags) = input,
           let cancel, cancel.matchesKeyPress(code: code, flags: flags) {
            state = .dirty
            return .cancelShortcut
        }

        if bindingPress {
            _ = resyncStalePress(at: now)
        }
        let triggerPressed = isTriggerPressed(input, freshKeyDown: freshKeyDown)
        if case .physicalKeyDown(code: let code) = input, binding.keyCode != code {
            if physicalKeyDowns.count == Self.physicalHistoryLimit {
                physicalKeyDowns.removeFirst()
            }
            physicalKeyDowns.append((now, code))
        }
        if triggerPressed {
            var overtakable = state.isIdle
            if case .awaitingSecondTap = state {
                overtakable = true
            }
            let overtaken = physicalKeyDowns.contains { evidence in
                guard let after = DictationClock.elapsed(evidence.at, since: now) else {
                    return false
                }
                return after > 0 && after < Self.minimumHold
            }
            if overtakable && overtaken {
                state = .dirty
                return nil
            }
        }
        let flags = input.eventFlags
        let triggerDown = flags.map { flags in
            binding.requiredModifiersDown(flags) && (binding.keyCode.map { pressedKeys.contains($0) } ?? true)
        } ?? false
        let triggerReleased = flags != nil && !triggerDown
        let unrelatedKeyDown: Bool
        switch input {
        case .key(code: let code, down: true, flags: _), .physicalKeyDown(code: let code):
            unrelatedKeyDown = binding.keyCode != code
        default:
            unrelatedKeyDown = false
        }
        let extraModifiers = flags.map { binding.requiredModifiersDown($0) && !binding.exactModifiers($0) } ?? false
        let chordKeyDown = unrelatedKeyDown && input.keyCode != ShortcutKeys.escape
        let mouseDown = input == .mouseDown
        let isPhysical: Bool
        if case .physicalKeyDown = input {
            isPhysical = true
        } else {
            isPhysical = false
        }

        switch state {
        case .idle where doubleTapOnly && !toggle && triggerPressed:
            state = .firstTapPressed
            return nil
        case .firstTapPressed where triggerReleased:
            state = .awaitingSecondTap(releasedAt: now)
            return nil
        case .awaitingSecondTap(let releasedAt) where triggerPressed && DictationClock.saturating(now, since: releasedAt) < Self.doubleTapWindow:
            state = .secondTapPressed(firstReleasedAt: releasedAt)
            return nil
        case .secondTapPressed(let firstReleasedAt) where triggerReleased && DictationClock.saturating(now, since: firstReleasedAt) < Self.doubleTapWindow:
            state = .locked
            return .start
        case .secondTapPressed where triggerReleased:
            state = .idle(lastRelease: nil)
            return nil
        case let pendingGesture where pendingGesture.isPendingGesture && (unrelatedKeyDown || extraModifiers || mouseDown):
            state = .dirty
            return nil
        case .awaitingSecondTap(let releasedAt) where DictationClock.saturating(now, since: releasedAt) >= Self.doubleTapWindow:
            state = triggerPressed ? .firstTapPressed : .idle(lastRelease: nil)
            return nil
        case .locked where triggerPressed:
            state = .dirty
            return .finish
        case .idle(let lastRelease) where triggerPressed:
            let previousRelease = lastRelease.flatMap { released in
                doubleTapEnabled && DictationClock.saturating(now, since: released) < Self.doubleTapWindow ? released : nil
            }
            state = .recording(startedAt: now, previousRelease: previousRelease)
            return .start
        case .recording(let startedAt, _) where triggerReleased && toggle && (DictationClock.saturating(now, since: startedAt) < Self.minimumHold || !tapOrHold):
            state = .locked
            return nil
        case .recording(_, let previousRelease?) where triggerReleased && DictationClock.saturating(now, since: previousRelease) < Self.doubleTapWindow:
            state = .locked
            return nil
        case .recording where triggerReleased:
            state = .idle(lastRelease: doubleTapEnabled ? now : nil)
            return .finish
        case .recording(let startedAt, _) where !(isPhysical && now < startedAt)
            && ((DictationClock.saturating(now, since: startedAt) < Self.minimumHold && (chordKeyDown || mouseDown || extraModifiers))
                || (chordKeyDown && binding.keyCode == nil && !toggle)):
            state = .dirty
            if isPhysical {
                return .discard(.hidKey)
            }
            if chordKeyDown {
                return .discard(.key)
            }
            return .discard(mouseDown ? .mouse : .extraModifier)
        case .dirty where (flags.map { $0 & ShortcutFlags.modifiers == 0 } ?? false) && pressedKeys.isEmpty:
            state = .idle(lastRelease: nil)
            return nil
        default:
            return nil
        }
    }

    private func isBindingPress(_ input: DictationInput, freshKeyDown: Bool, priorFlags: UInt64) -> Bool {
        if binding.keyCode != nil {
            return isTriggerPressed(input, freshKeyDown: freshKeyDown)
        }
        guard case .flags(let flags) = input else {
            return false
        }
        return binding.exactModifiers(flags)
            && !binding.modifiers.isEmpty
            && !binding.requiredModifiersDown(priorFlags)
            && bothSidesWentDownTogether()
    }

    private func isTriggerPressed(_ input: DictationInput, freshKeyDown: Bool) -> Bool {
        if let keyCode = binding.keyCode {
            guard freshKeyDown, case .key(code: let code, down: true, flags: let flags) = input else {
                return false
            }
            return code == keyCode && binding.exactModifiers(flags)
        }
        guard case .flags(let flags) = input else {
            return false
        }
        return binding.exactModifiers(flags)
            && !binding.modifiers.isEmpty
            && pressedKeys.isEmpty
            && bothSidesWentDownTogether()
    }

    private func bothSidesWentDownTogether() -> Bool {
        binding.bothSidesMasks.allSatisfy { masks in
            guard let left = sideDownAt[masks.left], let right = sideDownAt[masks.right] else {
                return false
            }
            return max(left, right) - min(left, right) <= Self.bothSidesWindow
        }
    }

    private func isOwnGlobeKey(_ code: UInt16) -> Bool {
        code == Self.globeKeyCode && binding.modifiers.fn && binding.keyCode != code
    }

    @discardableResult
    private mutating func resyncStalePress(at now: UInt64) -> String? {
        let bindingKey = binding.keyCode
        let stale: (UInt16) -> Bool = { $0 != bindingKey }
        let hasStale = pressedKeys.contains(where: stale)
        switch state {
        case .dirty where hasStale:
            break
        case .dirty:
            return "waiting for a neutral keyboard"
        case .idle where hasStale && bindingKey == nil, .locked where hasStale && bindingKey == nil:
            break
        default:
            return nil
        }
        let history = modifierHistory
        let downs = keyDownAt
        let neutralSinceDown: (UInt16) -> Bool = { code in
            guard let neutral = history.neutralAt, let down = downs[code] else {
                return false
            }
            return neutral > down
        }
        if !pressedKeys.filter(stale).allSatisfy(neutralSinceDown) {
            return "no neutral keyboard since the tracked keys went down"
        }
        let bindingMask = binding.modifiers.mask
        if history.sinceNeutral & ~bindingMask != 0 {
            return "another modifier went down since the keyboard was neutral"
        }
        let silent: (UInt16) -> Bool = { code in
            guard let down = downs[code], let age = DictationClock.elapsed(now, since: down) else {
                return false
            }
            return age >= Self.trackedKeyRepeatTimeout
        }
        let isDown = physical.keyDown
        let held = pressedKeys.filter(stale).filter(isDown)
        if !held.allSatisfy(silent) {
            return "a tracked key is physically down"
        }
        var others = ShortcutFlags.modifiers & ~bindingMask
        if functionModifier.held == false {
            others &= ~ShortcutFlags.function
        }
        if physical.flags() & others != 0 {
            return "another modifier is physically down"
        }
        pressedKeys = pressedKeys.filter { !stale($0) }
        keyDownAt = keyDownAt.filter { pressedKeys.contains($0.key) }
        if state != .locked {
            state = .idle(lastRelease: nil)
        }
        staleKeysNeutralSince = nil
        recoveryIgnoreThrough = now > 0 ? now - 1 : nil
        recoveryUpdatedKeys = Set([bindingKey].compactMap { $0 }.filter { pressedKeys.contains($0) })
        return nil
    }
}
