import SwiftSignalKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import TelegramRust

public enum Translate {
    public enum Error {
        case generic
    }

    public struct Value {
        public let language: String
        public let localizationKey: String
        public let code: [String]
    }

    private static let table: (codes: [Value], supported: Set<String>) = {
        var answer = ask(7)
        let codes = (0 ..< (answer.count() ?? 0)).map { _ in
            Value(language: answer.string() ?? "", localizationKey: answer.string() ?? "", code: answer.strings())
        }
        return (codes, Set(answer.strings()))
    }()

    public static var codes: [Value] { table.codes }
    public static var supportedTranslationLanguages: Set<String> { table.supported }

    private static func ask(_ operation: UInt64, _ input: [UInt8] = []) -> TelegramRustReader {
        TelegramRustReader(telegram_speech_routing_codes(operation, input, input.count).bytes ?? [])
    }

    private static func known(_ code: String, in languages: [String] = []) -> (isListed: Bool, number: Int, normalized: String) {
        var input: [UInt8] = []
        input.append(counted: code.utf8)
        input.append(strings: languages)
        var answer = ask(8, input)
        return (answer.u8() == 1, answer.count() ?? 0, answer.string() ?? code)
    }

    public static func find(_ code: String) -> Value? {
        let number = known(code).number
        return number == 0 ? nil : codes[number - 1]
    }

    public static func normalizeLanguageCode(_ code: String) -> String { known(code).normalized }
    public static func canonicalLanguageCode(_ code: String) -> String { find(code)?.code.first ?? code }
    public static func isLanguage(_ code: String, in languages: [String]) -> Bool { known(code, in: languages).isListed }

    public static func detectLanguage(for text: String) -> String? {
        guard #available(macOS 10.14, *) else { return nil }
        let hypotheses = TextLanguageDetector.hypotheses(for: String(text.prefix(256)), maximum: 4)
        var input: [UInt8] = []
        input.append(littleEndian: UInt32(hypotheses.count))
        for (language, probability) in hypotheses {
            input.append(counted: language.rawValue.utf8)
            input.append(littleEndian: probability.bitPattern)
        }
        var answer = ask(9, input)
        return answer.string()
    }

    public static func translateText(text: String, from: String?, to: String) -> Signal<(detect: String?, result: String), Error> {
        return Signal { subscriber in
            var input: [UInt8] = []
            input.append(littleEndian: UInt32.random(in: 0 ... .max))
            for part in [text, from ?? "auto", to] { input.append(counted: part.utf8) }
            var question = ask(10, input)
            guard let address = question.string().flatMap(URL.init(string:)), let agent = question.string() else {
                subscriber.putError(.generic)
                return EmptyDisposable
            }
            var request = URLRequest(url: address)
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            let task = URLSession.shared.dataTask(with: request) { data, _, error in
                guard error == nil else { return subscriber.putError(.generic) }
                guard let data else { return }
                var answer = ask(11, [UInt8](data))
                guard let result = answer.string() else { return subscriber.putError(.generic) }
                subscriber.putNext((detect: answer.string(), result: result))
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }
}
