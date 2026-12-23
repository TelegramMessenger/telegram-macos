import Foundation
import PlatformServices

package enum WidgetRole {
    case engine(features: String, backend: String)
    case validator(theme: String, shared: Bool, icons: Bool)
}

package enum WidgetEngineInput {
    case open(WidgetRole, client: Int)
    case message(WidgetEngineMessage<WidgetEngineConfiguration>)
    case call(id: Int, WidgetEngineCall)
    case answer(query: Int, String)
    case close

    private enum Tag: UInt8 {
        case engine = 1, validator, close, prewarm, start, event, activationEvent, frame, viewport, resize, theme, contentSafeArea, data, visible, press
        case stop, answer, collectGarbage, morph, evaluate, queryAnswer
    }
}

extension WidgetEngineInput: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        func put(_ tag: Tag, _ values: WidgetWireValue...) { writer.put([tag.rawValue] + values) }
        switch self {
        case let .open(.engine(features, backend), client): put(.engine, client, features, backend)
        case let .open(.validator(theme, shared, icons), client): put(.validator, client, theme, shared, icons)
        case .close: put(.close)
        case .message(.prewarm): put(.prewarm)
        case let .message(.start(html, configuration)): put(.start, html, configuration)
        case let .message(.event(json)): put(.event, json)
        case let .message(.activationEvent(json, gesture)): put(.activationEvent, json, gesture)
        case let .message(.frame(time)): put(.frame, time)
        case let .message(.viewport(width, height, dpr)): put(.viewport, width, height, dpr)
        case let .message(.resize(json)): put(.resize, json)
        case let .message(.theme(name, params)): put(.theme, name, params)
        case let .message(.contentSafeArea(values)): put(.contentSafeArea, values)
        case let .message(.data(chat, shared)): put(.data, chat, shared)
        case let .message(.visible(isVisible)): put(.visible, isVisible)
        case let .message(.press(began)): put(.press, began)
        case let .message(.stop(reason)): put(.stop, reason)
        case let .message(.answer(request, answered, result, failure)): put(.answer, request, answered, result, failure)
        case .message(.collectGarbage): put(.collectGarbage)
        case let .call(id, .morph(html)): put(.morph, id, html)
        case let .call(id, .evaluate(code)): put(.evaluate, id, code)
        case let .answer(query, json): put(.queryAnswer, query, json)
        }
    }

    init(_ reader: inout IsolatedReader) throws {
        self = try Self.read(&reader)
        if case let .message(message) = self { try reader.check(message.isAdmitted) }
    }

    private static func read(_ reader: inout IsolatedReader) throws -> Self {
        typealias Limits = WidgetEngineLimits
        switch try reader.tag(Tag.self) {
        case .engine:
            let client = try reader.number()
            return .open(.engine(features: try reader.string(maximum: Limits.field), backend: try reader.string(maximum: Limits.name)), client: client)
        case .validator:
            let client = try reader.number()
            return .open(.validator(theme: try reader.string(maximum: Limits.name), shared: try reader.bool(), icons: try reader.bool()), client: client)
        case .close: return .close
        case .prewarm: return .message(.prewarm)
        case .start: return .message(.start(html: try reader.string(maximum: Limits.page), config: try WidgetEngineConfiguration(&reader)))
        case .event: return .message(.event(try reader.string(maximum: Limits.message)))
        case .activationEvent: return .message(.activationEvent(try reader.string(maximum: Limits.message), gesture: try reader.number()))
        case .frame: return .message(.frame(try reader.double()))
        case .viewport: return .message(.viewport(width: try reader.double(), height: try reader.double(), dpr: try reader.double()))
        case .resize: return .message(.resize(try reader.string(maximum: Limits.message)))
        case .theme: return .message(.theme(try reader.string(maximum: Limits.name), params: try reader.strings()))
        case .contentSafeArea: return .message(.contentSafeArea(try reader.array(maximum: 6) { try $0.double() }))
        case .data: return .message(.data(chat: try reader.text(maximum: Limits.message), public: try reader.text(maximum: Limits.message)))
        case .visible: return .message(.visible(try reader.bool()))
        case .press: return .message(.press(began: try reader.bool()))
        case .stop: return .message(.stop(try reader.string(maximum: Limits.field)))
        case .answer:
            return .message(.answer(request: try reader.number(), answered: try reader.bool(), result: try reader.text(maximum: Limits.message),
                                    failure: try reader.text(maximum: Limits.name)))
        case .collectGarbage: return .message(.collectGarbage)
        case .morph: return .call(id: try reader.number(), .morph(try reader.string(maximum: Limits.page)))
        case .evaluate: return .call(id: try reader.number(), .evaluate(try reader.string(maximum: Limits.message)))
        case .queryAnswer: return .answer(query: try reader.number(), try reader.string(maximum: Limits.page))
        }
    }
}
