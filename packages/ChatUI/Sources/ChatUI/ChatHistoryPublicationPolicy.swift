import InputDataUI
import LoomCore

enum ChatHistoryPublicationPolicy {
    struct Selection: OptionSet {
        let rawValue: Int
        static let changed = Self(rawValue: 1)
        static let animates = Self(rawValue: 4)
    }

    struct Route: OptionSet {
        let rawValue: Int
        static let publishesWithoutIdentityCheck = Self(rawValue: 1)
        static let triesSignalClear = Self(rawValue: 2)
    }

    struct Signal: OptionSet {
        let rawValue: Int
        static let insert = Self(rawValue: 1)
        static let morph = Self(rawValue: 2)
        static let schedulesClear = Self(rawValue: 4)
        fileprivate static let readsMorph = Self(rawValue: 8)
    }

    static let prewarmDelay = document.meta["prewarmDelay"]?.asFiniteDouble ?? 0
    static let createMargin = document.meta.dimension("createMargin")
    static let keepMargin = document.meta.dimension("keepMargin")

    static let sizing = LoomTableSizing(document.meta)
    private static let document: Document = {
        guard let document = try? LoomScreenSource.bundled(id: "chat.history.publication-policy", bundle: .module).bundledDocument() else {
            preconditionFailure("Missing bundled history publication policy")
        }
        return document
    }()
    private static let selectionReads = table("selectionReads", count: 8) { $0.isTruthy }
    private static let selections = table("selectionDirectives", count: 18) { $0.asInt.map(Selection.init(rawValue:)) }
    private static let routes = table("publicationDirectives", count: 32) { $0.asInt.map(Route.init(rawValue:)) }
    private static let signals = table("rowSignalDirectives", count: 8) { $0.asInt.map(Signal.init(rawValue:)) }
    private static let clears = table("clearDirectives", count: 8) { $0.isTruthy }

    private static func table<Element>(_ name: String, count: Int, decode: (Value) -> Element?) -> [Element] {
        let values = document.state.first { $0.name == name }?.initial.asList?.compactMap(decode) ?? []
        guard values.count == count else { preconditionFailure("Invalid bundled history publication policy table \(name)") }
        return values
    }

    private static func selectionIndex(_ value: Bool?) -> Int {
        switch value {
        case nil: return 0
        case false?: return 1
        case true?: return 2
        }
    }

    static func selection(previous: Bool?, isEmpty: Bool, refresh: Bool, animated: Bool, read: () -> Bool?) -> (value: Bool?, directive: Selection) {
        let readIndex = (isEmpty ? 1 : 0) | (refresh ? 2 : 0) | (previous == nil ? 4 : 0)
        let next = selectionReads[readIndex] ? read() : previous
        let index = selectionIndex(previous) + 3 * selectionIndex(next) + (animated ? 9 : 0)
        return (next, selections[index])
    }

    static func route(contextChanged: Bool, selectionChanged: Bool, hasRefreshKeys: Bool, hasSignals: Bool, clearOnly: Bool) -> Route {
        routes[(contextChanged ? 1 : 0) | (selectionChanged ? 2 : 0) | (hasRefreshKeys ? 4 : 0) | (hasSignals ? 8 : 0) | (clearOnly ? 16 : 0)]
    }

    static func signal(flightReturned: Bool, inserted: @autoclosure () -> Bool, morphing: @autoclosure () -> Bool) -> Signal {
        let index = flightReturned ? 1 : inserted() ? 2 : 0
        let directive = signals[index]
        if directive.contains(.readsMorph) {
            return morphing() ? signals[index | 4] : []
        }
        return directive
    }

    static func clearsNow(hasPendingPublication: Bool, hasOwner: Bool, hasWidth: Bool) -> Bool {
        clears[(hasPendingPublication ? 1 : 0) | (hasOwner ? 2 : 0) | (hasWidth ? 4 : 0)]
    }
}
