public struct PlatformLanguage: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
}

public protocol PlatformLanguageRecognition: AnyObject {
    var languages: [PlatformLanguage] { get }
    func sentences(in text: String) -> [String]
    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double]
}

public extension PlatformServicing {
    var languageRecognition: PlatformLanguageRecognition { HeadlessLanguageRecognition.shared }
}

private final class HeadlessLanguageRecognition: PlatformLanguageRecognition {
    static let shared = HeadlessLanguageRecognition()
    let languages: [PlatformLanguage] = []

    func sentences(in text: String) -> [String] { [text] }
    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] { [:] }
}
