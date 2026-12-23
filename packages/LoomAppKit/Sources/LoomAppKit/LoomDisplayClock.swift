import CoreVideo
import Foundation

public final class LoomDisplayClock {
    private let link: CVDisplayLink

    public init?(display: UInt32?, frame: @escaping (Double) -> Void) {
        var created: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let link = created else { return nil }
        if let display { CVDisplayLinkSetCurrentCGDisplay(link, display) }
        let frequency = CVGetHostClockFrequency()
        guard frequency > 0, CVDisplayLinkSetOutputHandler(link, { _, _, output, _, _ in
            frame(Double(output.pointee.hostTime) / frequency)
            return kCVReturnSuccess
        }) == kCVReturnSuccess else { return nil }
        self.link = link
    }

    public func start() -> Bool { CVDisplayLinkStart(link) == kCVReturnSuccess }

    public func stop() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            CVDisplayLinkStop(link)
            DispatchQueue.main.async { withExtendedLifetime(self) {} }
        }
    }
}
