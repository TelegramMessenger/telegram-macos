import Foundation
import LoomApp

public final class PreviewSenderPolicy {
    public struct Rows: Equatable {
        public enum Kind: String {
            case archive, album, single
        }

        public let kind: Kind
        public let parts: [Range<Int>]
        public let previewWidth: CGFloat
        public let maxHeight: CGFloat?
        public let showsRenderingPreview: Bool

        public func row(of item: Int) -> Int? { parts.firstIndex { $0.contains(item) } }
    }

    private let runtime: Rules

    public init(_ document: Document) { runtime = Rules(document: document, trust: .app) }

    private func decide(_ name: String, _ arguments: Value...) -> Value {
        runtime.run(name, arguments, reading: "decision") ?? .null
    }

    private static func optional(_ height: CGFloat?) -> Value { height.map { .double(Double($0)) } ?? .null }

    public func initial(asMedia: Bool, onlyMedia: Bool, canCollage: Bool, wantsCollage: Bool, slowMode: Bool, count: Int) -> PreviewSenderSendingState? {
        guard case let .record(start) = decide("initialMode", .bool(asMedia), .bool(onlyMedia), .bool(canCollage), .bool(wantsCollage), .bool(slowMode), .int(count)) else { return nil }
        return PreviewSenderSendingState(mode: start["mode"]?.asString.flatMap(PreviewSenderSendingState.Mode.init) ?? .file, isCollage: start["grouped"] == .bool(true))
    }

    public func reconciled(_ state: PreviewSenderSendingState, canCollage: @autoclosure () -> Bool, onlyMedia: Bool) -> PreviewSenderSendingState {
        var result = state
        result.isCollage = state.wantsCollage && decide("reconcileCollage", .string(state.mode.rawValue), .bool(state.mode != .archive && canCollage()), .bool(onlyMedia)) == .bool(true)
        return result
    }

    public func delivery(_ state: PreviewSenderSendingState, count: Int, firstTakesCaption: Bool = false, slowMode: PreviewSenderDelivery.SlowMode? = nil,
                         typedLength: Int = 0, hasText: Bool = false, price: Int64? = nil, balance: Int64? = nil, commentParts: Int = 1) -> PreviewSenderDelivery? {
        let plan = decide("delivery", .string(state.mode.rawValue), .bool(state.isCollage), .int(count), .bool(state.payAmount != nil), .bool(state.captionAbove),
                          .bool(firstTakesCaption), slowMode.map { .string($0.rawValue) } ?? .null, .int(typedLength), .bool(hasText),
                          price.map { .int(Int($0)) } ?? .null, balance.map { .int(Int($0)) } ?? .null, .int(commentParts))
        return PreviewSenderDelivery(plan, count: count, isPaid: state.payAmount != nil, hasPrice: price != nil)
    }

    public func rows(_ state: PreviewSenderSendingState, standalone: [Int], count: Int, urls: Int, windowHeight: CGFloat?, composerHeight: CGFloat, singlePreview: Bool) -> Rows? {
        let plan = decide("planRows", .string(state.mode.rawValue), .bool(state.isCollage), .list(standalone.map(Value.int)), .int(count), .int(urls), Self.optional(windowHeight), .double(Double(composerHeight)), .bool(singlePreview))
        guard case let .record(plan) = plan, let kind = plan["kind"]?.asString.flatMap(Rows.Kind.init), let count = plan["count"]?.asInt, let bounds = plan["starts"]?.asList.map({ $0.compactMap(\.asInt) + [count] }), bounds[0] == 0, zip(bounds, bounds.dropFirst()).allSatisfy(<) else { return nil }
        return Rows(kind: kind, parts: zip(bounds, bounds.dropFirst()).map { $0 ..< $1 }, previewWidth: plan["previewWidth"]?.asDouble.map { CGFloat($0) } ?? 320,
                    maxHeight: plan["maxHeight"]?.asDouble.map { CGFloat($0) }, showsRenderingPreview: plan["showsRenderingPreview"] == .bool(true))
    }

    public func singleHeight(windowHeight: CGFloat?, composerHeight: CGFloat) -> CGFloat? {
        decide("singleHeight", Self.optional(windowHeight), .double(Double(composerHeight))).asDouble.map { CGFloat($0) }
    }

    public func composerHeight(caption: CGFloat, current: CGFloat) -> CGFloat? {
        decide("measureCaption", .double(Double(caption)), .double(Double(current))).asFiniteDouble.map { CGFloat($0) }
    }
}
