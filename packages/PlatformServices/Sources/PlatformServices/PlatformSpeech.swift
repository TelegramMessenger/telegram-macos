import Foundation

public enum PlatformSpeechEnd: Equatable {
    case completed, silence, stopped, failed
}

public enum PlatformSpeechEvent: Equatable {
    case transcript(String, confidence: Double?, isFinal: Bool)
    case ended(PlatformSpeechEnd)
}

public protocol PlatformSpeechTask: AnyObject {
    var audioLimit: TimeInterval? { get }
    func start(_ handler: @escaping (PlatformSpeechEvent) -> Void)
    func append(_ samples: [Float])
    func endAudio()
    func cancel()
}

public protocol PlatformSpeechRecognizer: AnyObject {
    func makeTask(sampleRate: Double) -> PlatformSpeechTask
}

public protocol PlatformSpeech: AnyObject {
    var isSupported: Bool { get }
    var supportedLocales: [String] { get }
    func requestAuthorization(_ completion: @escaping (Bool) -> Void)
    func isAvailable(locale: String, requiresOnDevice: Bool) -> Bool
    func makeRecognizer(locale: String, requiresOnDevice: Bool, punctuates: @escaping () -> Bool, completion: @escaping (PlatformSpeechRecognizer?) -> Void)
    var transcribesFiles: Bool { get }
    func transcribe(url: URL, language: String, timeout: TimeInterval) -> String?
}

public extension PlatformSpeech {
    var transcribesFiles: Bool { false }
    func transcribe(url: URL, language: String, timeout: TimeInterval) -> String? { nil }
}

public extension PlatformServicing {
    var speech: PlatformSpeech { HeadlessSpeech() }
}

public final class HeadlessSpeech: PlatformSpeech {
    public let isSupported = false
    public let supportedLocales: [String] = []

    public init() {}

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) { completion(false) }
    public func isAvailable(locale: String, requiresOnDevice: Bool) -> Bool { false }
    public func makeRecognizer(locale: String, requiresOnDevice: Bool, punctuates: @escaping () -> Bool, completion: @escaping (PlatformSpeechRecognizer?) -> Void) {
        completion(nil)
    }
}
