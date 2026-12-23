import Foundation

final class ClientTimer {
    private let source = DispatchSource.makeTimerSource(queue: .main)

    init(_ seconds: Double, repeats: Bool, _ body: @escaping () -> Void) {
        source.schedule(deadline: .now() + seconds, repeating: repeats ? .milliseconds(Int(seconds * 1000)) : .never)
        source.setEventHandler(handler: body)
        source.resume()
    }

    deinit { source.cancel() }
}
