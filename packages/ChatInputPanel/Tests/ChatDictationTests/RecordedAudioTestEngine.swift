import Foundation
@testable import ChatDictation

final class RecordedAudioTestEngine: ChatDictationEngine {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((CGFloat) -> Void)?
    var onFinish: ((ChatDictationError?) -> Void)?
    var startCount = 0
    var cancelCount = 0
    func start() { startCount += 1 }
    func stop() {}
    func cancel() { cancelCount += 1 }
}
