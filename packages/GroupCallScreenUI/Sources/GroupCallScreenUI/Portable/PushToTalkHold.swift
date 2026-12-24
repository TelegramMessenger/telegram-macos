struct PushToTalkBinding: Equatable {
    struct ModifierFlag: Equatable {
        let keyCode: UInt16
        let flag: UInt
    }
    var keyCodes: [UInt16]
    var otherMouse: [Int]
    var modifierFlags: [ModifierFlag]
    let string: String
    init(keyCodes: [UInt16], otherMouse: [Int], modifierFlags: [ModifierFlag], string: String = "") {
        self.keyCodes = keyCodes
        self.otherMouse = otherMouse
        self.modifierFlags = modifierFlags
        self.string = string
    }
    static let empty = PushToTalkBinding(keyCodes: [], otherMouse: [], modifierFlags: [])
}

enum PushToTalkInput {
    case keyDown(UInt16, isRepeat: Bool)
    case keyUp(UInt16)
    case mouseDown(Int)
    case mouseUp(Int)
    case modifierChanged(PushToTalkBinding.ModifierFlag, isPressed: Bool)
    case interrupted
}

struct PushToTalkHold {
    enum Change: Equatable {
        case began
        case ended(PushToTalkBinding, isCancelled: Bool)
    }

    private var held = PushToTalkBinding.empty
    private var isActive = false

    var activeCount: Int {
        held.keyCodes.count + held.modifierFlags.count + held.otherMouse.count
    }

    mutating func apply(_ input: PushToTalkInput, binding: PushToTalkBinding?, acceptsPresses: Bool = true) -> Change? {
        let previous = held
        let previousCount = activeCount
        switch input {
        case let .keyUp(code):
            held.keyCodes.removeAll { $0 == code }
        case let .mouseUp(button):
            held.otherMouse.removeAll { $0 == button }
        case let .modifierChanged(modifier, _) where held.modifierFlags.contains { $0.keyCode == modifier.keyCode }:
            held.modifierFlags.removeAll { $0.keyCode == modifier.keyCode }
        case .interrupted:
            defer { self = PushToTalkHold() }
            return isActive ? .ended(held, isCancelled: true) : nil
        case let .keyDown(code, isRepeat: false) where acceptsPresses && !held.keyCodes.contains(code):
            held.keyCodes.append(code)
        case let .mouseDown(button) where acceptsPresses && !held.otherMouse.contains(button):
            held.otherMouse.append(button)
        case let .modifierChanged(modifier, isPressed: true) where acceptsPresses:
            held.modifierFlags.append(modifier)
        default:
            break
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

    private func matches(_ binding: PushToTalkBinding?) -> Bool {
        guard let binding else { return true }
        guard !binding.keyCodes.isEmpty || !binding.otherMouse.isEmpty || !binding.modifierFlags.isEmpty else { return false }
        return binding.keyCodes.allSatisfy(held.keyCodes.contains)
            && binding.otherMouse.allSatisfy(held.otherMouse.contains)
            && matchesModifiers(binding.modifierFlags)
    }

    private func matchesModifiers(_ required: [PushToTalkBinding.ModifierFlag]) -> Bool {
        var recordedFlags: UInt = 0
        var pressedFlags: UInt = 0
        for modifier in required {
            guard let pressed = held.modifierFlags.first(where: { $0.keyCode == modifier.keyCode }) else { return false }
            recordedFlags |= modifier.flag
            pressedFlags |= pressed.flag
        }
        return recordedFlags == pressedFlags
    }
}

struct PushToTalkCoordinator {
    private var activeSources: Set<Int> = []
    private var sharesSpace = false

    var isActive: Bool {
        !activeSources.isEmpty
    }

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
            guard activeSources.remove(source) != nil else {
                return nil
            }
            guard activeSources.isEmpty else {
                return nil
            }
            return .ended(value, isCancelled: isCancelled)
        }
    }
}
