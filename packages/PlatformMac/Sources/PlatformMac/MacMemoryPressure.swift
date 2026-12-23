import Foundation
import PlatformServices

final class MacMemoryPressure: PlatformMemoryPressure {
    private let makeSource: (DispatchQueue) -> DispatchSourceMemoryPressure

    init(makeSource: @escaping (DispatchQueue) -> DispatchSourceMemoryPressure = { DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: $0) }) {
        self.makeSource = makeSource
    }

    func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        let source = makeSource(queue)
        source.setEventHandler { [weak source] in
            if let source { handler(Self.level(of: source.data)) }
        }
        source.resume()
        return PlatformBlockObservation(source.cancel)
    }

    static func level(of event: DispatchSource.MemoryPressureEvent) -> PlatformMemoryPressureLevel {
        event.contains(.critical) ? .critical : .warning
    }
}
