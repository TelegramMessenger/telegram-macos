public protocol PlatformLanguageRecognition: AnyObject {
    func hypotheses(for text: String, maximum: Int) -> [String: Double]
}
