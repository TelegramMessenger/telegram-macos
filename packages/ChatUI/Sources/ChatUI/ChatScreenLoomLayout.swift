import Foundation
import LoomApp
import LoomUI
import LoomTelegram
import InputDataUI

struct ChatScreenFacts: LoomEncodableRecord {
    var w, h, windowHeight, shadowX, shadowWidth: CGFloat
    var overflow, barHeight, inset, border: CGFloat
    var panels: Value
    var animated: Bool
    var inputHeight: CGFloat
    var selecting, assistant, recording, blur, serviceBlur: Bool
}

extension LoomRecord {
    func rect(_ key: String) -> NSRect? { ChatScreenLoomLayout.rect(self[key]) }
    func record(_ key: String) -> LoomRecord { if case let .record(value)? = self[key] { value } else { [:] } }
    func number(_ key: String) -> CGFloat { CGFloat(self[key]?.asFiniteDouble ?? 0) }
}

final class ChatScreenLoomLayout {
    static func point(_ value: Value?) -> NSPoint? {
        guard let v = value?.asList, v.count == 2, let x = v[0].asFiniteDouble, let y = v[1].asFiniteDouble else { return nil }
        return NSPoint(x: x, y: y)
    }

    static func rectValue(_ rect: NSRect) -> Value {
        .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    static func rect(_ value: Value?) -> NSRect? {
        guard let v = value?.asList, v.count == 4, let x = v[0].asDouble, let y = v[1].asDouble,
              let w = v[2].asDouble, let h = v[3].asDouble, x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private weak var view: (any LoomPageView)?
    private let standalone: Rules?
    private var result: LoomRecord?

    static let presentationDocument = try? LoomScreenSource.bundled(id: "chat.screen", bundle: .module).bundledDocument()

    init?(view: (any LoomPageView)? = nil) {
        self.view = view
        if view != nil {
            standalone = nil
        } else {
            guard let document = Self.presentationDocument else { return nil }
            standalone = Rules(document: document, trust: .app)
            standalone?.onEmit = { [weak self] in _ = self?.receive($0, $1) }
        }
    }

    func receive(_ name: String, _ args: [Value]) -> Bool {
        guard name == "screenResult", case let .record(record)? = args.first else { return false }
        result = record
        return true
    }

    func request(_ name: String, _ arguments: [Value]) -> LoomRecord? {
        defer { result = nil }
        return (view?.dispatch(name, arguments) ?? standalone?.handle(name, arguments)) == true ? result : nil
    }
}
