import Foundation
import PlatformServices

package enum WidgetEngineInput {
    case open(features: String, backend: String)
    case message(WidgetEngineMessage<WidgetEngineConfiguration>)
    case call(WidgetEngineCall)
}

private enum Tag: UInt8, WidgetWireValue {
    case open = 1, prewarm, start, event, activationEvent, frame, viewport, resize, theme, contentSafeArea, data, visible, press
    case stop, answer, collectGarbage, morph, evaluate

    func write(to writer: inout IsolatedWriter) { writer.put(rawValue) }
}

extension WidgetEngineInput: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        switch self {
        case let .open(features, backend): writer.put([Tag.open, features, backend])
        case let .message(message): message.write(to: &writer)
        case let .call(call): call.write(to: &writer)
        }
    }

    init?(_ row: inout WidgetRow) {
        guard let tag = UInt8(exactly: row.word()).flatMap(Tag.init(rawValue:)) else { return nil }
        switch tag {
        case .open: self = .open(features: row.text(), backend: row.text())
        case .prewarm: self = .message(.prewarm)
        case .start: self = .message(.start(html: row.text(), config: WidgetEngineConfiguration(&row)))
        case .event: self = .message(.event(row.text()))
        case .activationEvent: self = .message(.activationEvent(row.text(), gesture: row.number()))
        case .frame: self = .message(.frame(row.double()))
        case .viewport: self = .message(.viewport(width: row.double(), height: row.double(), dpr: row.double()))
        case .resize: self = .message(.resize(row.text()))
        case .theme: self = .message(.theme(row.text(), params: Dictionary(row.list { ($0.text(), $0.text()) }) { first, _ in first }))
        case .contentSafeArea: self = .message(.contentSafeArea((0 ..< 6).map { _ in row.double() }))
        case .data: self = .message(.data(chat: row.optional { $0.text() }, public: row.optional { $0.text() }))
        case .visible: self = .message(.visible(row.flag()))
        case .press: self = .message(.press(began: row.flag()))
        case .stop: self = .message(.stop(row.text()))
        case .answer:
            self = .message(.answer(request: row.number(), answered: row.flag(), result: row.optional { $0.text() }, failure: row.optional { $0.text() }))
        case .collectGarbage: self = .message(.collectGarbage)
        case .morph: self = .call(.morph(row.text()))
        case .evaluate: self = .call(.evaluate(row.text()))
        }
    }
}

extension WidgetEngineMessage: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        func put(_ tag: Tag, _ values: WidgetWireValue...) { writer.put([tag] + values) }
        switch self {
        case .prewarm: put(.prewarm)
        case let .start(html, config):
            put(.start, html, config as? WidgetEngineConfiguration ?? WidgetEngineConfiguration(width: 1, height: 1, scale: 1, theme: ""))
        case let .event(json): put(.event, json)
        case let .activationEvent(json, gesture): put(.activationEvent, json, gesture)
        case let .frame(time): put(.frame, time)
        case let .viewport(width, height, dpr): put(.viewport, width, height, dpr)
        case let .resize(json): put(.resize, json)
        case let .theme(name, params): put(.theme, name, params)
        case let .contentSafeArea(values): put(.contentSafeArea, values)
        case let .data(chat, shared): put(.data, chat, shared)
        case let .visible(isVisible): put(.visible, isVisible)
        case let .press(began): put(.press, began)
        case let .stop(reason): put(.stop, reason)
        case let .answer(request, answered, result, failure): put(.answer, request, answered, result, failure)
        case .collectGarbage: put(.collectGarbage)
        }
    }

    package var isAdmitted: Bool { WidgetEngineWire.admits(IsolatedWriter.payload([self])) }
}

extension WidgetEngineCall: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        switch self {
        case let .morph(html): writer.put([Tag.morph, html])
        case let .evaluate(code): writer.put([Tag.evaluate, code])
        }
    }

    package var isAdmitted: Bool { WidgetEngineWire.admits(IsolatedWriter.payload([self])) }
}
