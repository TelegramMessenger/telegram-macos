import Foundation

enum AvatarVideoFrame<Buffer> {
    case frame(Buffer, AvatarVideoTime)
    case finished(AvatarVideoTime)
    case failed
}

final class AvatarVideoOutput {
    let path = NSTemporaryDirectory() + "tgs_\(UUID().uuidString).mp4"
    private var completion: ((String?) -> Void)?
    enum Phase { case idle, writing, finishing, succeeded, failed }
    var phase = Phase.idle
    var finished: Bool { phase == .succeeded || phase == .failed }

    func start(_ completed: @escaping (String?) -> Void) -> Bool {
        guard phase == .idle else { return false }
        completion = completed
        phase = .writing
        return true
    }

    func resolve(success: Bool, stop: () -> Void) {
        guard !finished else { return }
        phase = success ? .succeeded : .failed
        stop()
        let completion = self.completion
        self.completion = nil
        if !success { try? FileManager.default.removeItem(atPath: path) }
        completion?(success ? path : nil)
    }

    deinit {
        if phase != .succeeded { try? FileManager.default.removeItem(atPath: path) }
    }
}
