import PlatformServices

public enum TextLanguageDetector {
    public static var languages: [PlatformLanguage] { Platform.current.languageRecognition.languages }
    public static func sentences(in text: String) -> [String] { Platform.current.languageRecognition.sentences(in: text) }
    public static func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] { Platform.current.languageRecognition.hypotheses(for: text, maximum: maximum) }
    public static func probabilityOfAnotherLanguage(in text: String, than isTarget: (PlatformLanguage) -> Bool) -> Double {
        Platform.current.languageRecognition.probabilityOfAnotherLanguage(in: text, than: isTarget)
    }
}
