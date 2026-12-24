import LoomCore

public struct PeerInfoHeaderPendingAction {
    let confirm: (@escaping (Bool) -> Void) -> Void
    let run: (LoomCall) -> Void
    public init(confirm: @escaping (@escaping (Bool) -> Void) -> Void, run: @escaping (LoomCall) -> Void) { self.confirm = confirm; self.run = run }
}

public typealias PeerInfoHeaderFolder = (title: String, included: Bool, enabled: Bool, pick: () -> Void)

public struct PeerInfoHeaderEffect {
    let run: () -> Void
    var pending: PeerInfoHeaderPendingAction?
    public init(run: @escaping () -> Void, pending: PeerInfoHeaderPendingAction? = nil) { self.run = run; self.pending = pending }
}

public struct PeerInfoHeaderActionSet {
    public static let empty = PeerInfoHeaderActionSet(buttons: [], effects: [:], tileHeight: nil, accent: "")

    public let buttons: [LoomRecord]
    let effects: [String: PeerInfoHeaderEffect]
    public let tileHeight: Value?
    public let accent: String
    var folders: ((@escaping ([PeerInfoHeaderFolder]) -> Void) -> Void)?
    var sharing: ((String, Bool?) -> Void)?

    public init(buttons: [LoomRecord], effects: [String: PeerInfoHeaderEffect], tileHeight: Value?, accent: String, folders: ((@escaping ([PeerInfoHeaderFolder]) -> Void) -> Void)? = nil, sharing: ((String, Bool?) -> Void)? = nil) {
        self.buttons = buttons; self.effects = effects; self.tileHeight = tileHeight; self.accent = accent; self.folders = folders; self.sharing = sharing
    }

    func effect(_ entry: LoomRecord?) -> PeerInfoHeaderEffect? { entry?["action"]?.asString.flatMap { effects[$0] } }
}

public final class PeerInfoHeaderActionState {
    private final class Request {
        let call: LoomCall
        init(_ call: LoomCall) { self.call = call }
    }

    private var profile: AnyHashable?
    private var folderRequest: Request?
    private var confirmationRequest: Request?
    private var folders: [PeerInfoHeaderFolder] = []
    private var actions = PeerInfoHeaderActionSet.empty
    private var menu: [(PeerInfoHeaderEffect?, String?)]?
    private var confirmed: (index: Int, action: PeerInfoHeaderPendingAction)?
    private let perform: (LoomCall, () -> Void) -> Void
    private let wait: (LoomCall, Int?) -> Void
    private let cancel: () -> Void
    private let opened: () -> Void
    private let selected: (String) -> Void

    public init(perform: @escaping (LoomCall, () -> Void) -> Void, wait: @escaping (LoomCall, Int?) -> Void, cancel: @escaping () -> Void, opened: @escaping () -> Void, selected: @escaping (String) -> Void) {
        self.perform = perform; self.wait = wait; self.cancel = cancel; self.opened = opened; self.selected = selected
    }

    public func record(_ actions: PeerInfoHeaderActionSet, layout: LoomRecord, profile: AnyHashable) -> Value {
        let changed = self.profile != profile
        self.profile = profile
        self.actions = actions
        if changed { invalidatePending() }
        return .record([
            "buttons": .list(actions.buttons.map(Value.record)), "columnWidth": layout["column"] ?? .null,
            "ink": layout["actionInk"] ?? .null, "accent": .string(actions.accent)
        ])
    }

    public func cancelPending() { invalidatePending(); cancel() }
    public func clear() {
        actions = .empty
        profile = nil
        invalidatePending()
    }

    private func invalidatePending() {
        let folder = folderRequest, confirmation = confirmationRequest
        folderRequest = nil
        confirmationRequest = nil
        folders = []
        menu = nil
        confirmed = nil
        folder?.call.reply(.list([]))
        confirmation?.call.reply(.bool(false))
    }
    private func button(_ index: Int) -> LoomRecord? { actions.buttons.indices.contains(index) ? actions.buttons[index] : nil }

    public func sharing(_ args: [Value]) {
        guard args.count == 2, let peer = args[0].asString else { return }
        if case let .bool(enabled) = args[1] { actions.sharing?(peer, enabled) }
        else if args[1] == .null { actions.sharing?(peer, nil) }
    }

    public func menuOpened(_ args: [Value]) {
        guard let index = args.first?.asInt, let button = self.button(index) else { return }
        self.menu = (button["subItems"]?.asList ?? []).map { value in
            guard case let .record(item) = value else { return (nil, nil) }
            return (self.actions.effect(item), item["analytics"]?.asString)
        }
        opened()
    }

    public func request(_ name: String, _ args: [Value], _ call: LoomCall) {
        switch name {
        case "headerFolders":
            let previous = folderRequest
            let request = Request(call)
            folderRequest = request
            folders = []
            previous?.call.reply(.list([]))
            guard folderRequest === request else { return }
            guard let load = actions.folders else {
                folderRequest = nil
                return call.reply(.list([]))
            }
            load { [weak self, weak request] choices in
                guard let self, let request, self.folderRequest === request else { return }
                self.folderRequest = nil
                guard !request.call.isCancelled else { return }
                self.folders = choices
                request.call.reply(.list(choices.map { .record(["title": .string($0.title), "included": .bool($0.included), "enabled": .bool($0.enabled)]) }))
            }
        case "headerFolderPick":
            let pick: (() -> Void)? = args.first.flatMap(\.asInt).flatMap { folders.indices.contains($0) ? folders[$0].pick : nil }
            let previous = folderRequest
            folderRequest = nil
            folders = []
            previous?.call.reply(.list([]))
            pick?()
            call.reply(.null)
        case "headerTap":
            guard let index = args.first?.asInt, let effect = self.actions.effect(self.button(index)) else { return call.reply(.null) }
            self.perform(call) { effect.run() }
        case "headerWait":
            wait(call, args.first?.asInt)
        case "confirmAction":
            guard let index = args.first?.asInt, let pending = actions.effect(button(index))?.pending else { return call.reply(.bool(false)) }
            self.confirmed = nil
            let previous = confirmationRequest
            let request = Request(call)
            confirmationRequest = request
            previous?.call.reply(.bool(false))
            guard confirmationRequest === request else { return }
            pending.confirm { [weak self, weak request] confirmed in
                guard let self, let request, self.confirmationRequest === request else { return }
                self.confirmationRequest = nil
                guard !request.call.isCancelled else { return }
                if confirmed { self.confirmed = (index, pending) }
                request.call.reply(.bool(confirmed))
            }
        case "runAction":
            guard let index = args.first?.asInt, let confirmed = self.confirmed, confirmed.index == index else {
                return call.fail(.string("failed"))
            }
            self.confirmed = nil
            confirmed.action.run(call)
        case "headerPick":
            guard let row = args.first?.asInt, let menu = self.menu, menu.indices.contains(row) else { return call.reply(.null) }
            let (effect, event) = menu[row]
            self.menu = nil
            if let event { selected(event) }
            self.perform(call) { effect?.run() }
        default: call.reply(.null)
        }
    }
}
