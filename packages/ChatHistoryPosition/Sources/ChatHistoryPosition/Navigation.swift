enum AwaitedPlacement {
    case jump(Jump)
    case edge(Placement, animated: Bool)
}

enum NavigationPhase {
    case awaitingWindow(AwaitedPlacement)
    case gliding
}

enum LandingMode {
    case heldStrict(HoldReason)
    case pinned
    case reading
    case prompt(IntentId)
}

struct NavigationState {
    let id: IntentId
    var placement: Placement
    var phase: NavigationPhase
    var landing: LandingMode
    var targetLost = false
    var progressShown = false

    var isGliding: Bool {
        if case .gliding = phase { return true }
        return false
    }

    var isAwaiting: Bool {
        !isGliding
    }

    mutating func rescale(from old: PixelScale, to new: PixelScale) {
        func scaled(_ rect: FocusRect) -> FocusRect {
            FocusRect(minPx: old.rescale(rect.minPx, to: new), maxPx: old.rescale(rect.maxPx, to: new))
        }
        switch placement {
        case .top(let key, let gap):
            placement = .top(key, gapPx: old.rescale(gap, to: new))
        case .bottom(let key, let gap):
            placement = .bottom(key, gapPx: old.rescale(gap, to: new))
        case .rect(let key, let rect):
            placement = .rect(key, scaled(rect))
        case .newestEdge, .oldestEdge, .center, .minimalVisible, .keep:
            break
        }
        if case .awaitingWindow(.jump(var jump)) = phase {
            if case .top(let gap) = jump.placement {
                jump.placement = .top(gapPx: old.rescale(gap, to: new))
            }
            jump.rect = jump.rect.map(scaled)
            phase = .awaitingWindow(.jump(jump))
        }
    }
}

struct TrackingState {
    var kind: UserInputKind
    var serial: UInt64
    var pinnedNewestKey: RowKey?
    var pinReleased: Bool
}

struct TrackedPoints {
    let instantSource: InstantSource
    var instant: Anchor?
    var mode: Anchor?
    var viewport: Anchor?
    var navigationKey: RowKey?
    var navigationLost = false
    var pinNewestKey: RowKey?
    var modeHandedOver = false
    var instantHandedOver = false

    mutating func mapAnchors(_ transform: (Anchor) -> Anchor) {
        instant = instant.map(transform)
        mode = mode.map(transform)
        viewport = viewport.map(transform)
    }
}
