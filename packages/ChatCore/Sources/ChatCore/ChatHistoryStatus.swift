import Foundation
import InputDataUI
import LoomCore
import SwiftSignalKit

public enum ChatHistoryStatus {
    static let source = LoomScreenSource.bundled(id: "chat.history.status", bundle: ChatCoreBundle.bundle)

    private static func presentation(_ document: Document?) -> ChatPresentationDocument {
        ChatPresentationDocument(id: "chat.history.status", document: document, memoizePureResults: 512)
    }

    private static let loaded = Atomic(value: presentation(try? source.bundledDocument()))

    static func builtInMetrics(_ document: Document?) -> LoomRecord {
        guard case let .record(record)? = document?.state.first(where: { $0.name == "statusBuiltIn" })?.initial else { return LoomRecord() }
        return record
    }

    static func reload(_ document: Document) {
        _ = loaded.swap(presentation(document))
    }

    public static func plan(_ handler: String, _ facts: Value) -> LoomRecord? {
        guard case let .record(plan)? = loaded.with({ $0 }).value(handler, [facts], slot: "plan") else { return nil }
        return plan
    }

    public static func size(_ size: CGSize?) -> Value {
        size.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null
    }

    public static func rect(_ value: Value?) -> CGRect? {
        guard case let .record(r)? = value, let x = r["x"]?.asFiniteDouble, let y = r["y"]?.asFiniteDouble,
              let w = r["w"]?.asFiniteDouble, let h = r["h"]?.asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public static func frames(_ plan: LoomRecord) -> ChatCompactRowGeometry.RightFrames? {
        guard let width = plan["width"]?.asFiniteDouble else { return nil }
        return .init(date: rect(plan["date"]), state: rect(plan["state"]), read: rect(plan["read"]), sending: rect(plan["sending"]),
                     failed: rect(plan["failed"]), effect: rect(plan["effect"]), width: width)
    }
}
