public struct PlatformLanguage: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
}

public protocol PlatformLanguageRecognition: AnyObject {
    var languages: [PlatformLanguage] { get }
    func sentences(in text: String) -> [String]
    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double]
    func probabilityOfAnotherLanguage(in text: String, than isTarget: (PlatformLanguage) -> Bool) -> Double
}

public extension PlatformLanguageRecognition {
    func probabilityOfAnotherLanguage(in text: String, than isTarget: (PlatformLanguage) -> Bool) -> Double {
        guard let best = hypotheses(for: text, maximum: 1).first, !isTarget(best.key) else { return 0 }
        return best.value
    }
}

public extension PlatformServicing {
    var languageRecognition: PlatformLanguageRecognition { PortableLanguageRecognition.shared }
}
