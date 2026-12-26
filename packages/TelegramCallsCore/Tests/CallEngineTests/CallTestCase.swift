import CallEngine
import Foundation
import XCTest

private final class QuitAfterTests: NSObject, XCTestObservation {
    func testBundleDidFinish(_: Bundle) {
        CallInstance.prepareToQuit()
        CallDecoderProgram.remove()
    }
}

class CallTestCase: XCTestCase {
    final class Side {
        var instance: CallInstance?
        var events: [CallInstance.Event] = []
        var tapped: [UInt32: Int] = [:]
        private(set) var heard: [Int16] = []
        private(set) var played = 0
        private let frequency: Double
        private var sent = 0

        init(frequency: Double) { self.frequency = frequency }

        func exchangeAudio() {
            instance?.push(captured: (sent ..< sent + 480).map { Int16(12_000 * sin(2 * .pi * frequency * Double($0) / 48_000)) + .random(in: -300 ... 300) })
            sent += 480
            let samples = instance?.pullPlayed(atMost: 4_800) ?? []
            played += samples.count
            heard = (heard + samples).suffix(48_000)
        }

        func strength(of frequency: Double) -> Double {
            let recent = heard.suffix(24_000)
            guard recent.count == 24_000 else { return 0 }
            let parts = recent.enumerated().reduce(into: (0.0, 0.0)) { parts, sample in
                let angle = 2 * .pi * frequency * Double(sample.offset) / 48_000
                parts.0 += Double(sample.element) * cos(angle)
                parts.1 += Double(sample.element) * sin(angle)
            }
            return 2 * (parts.0 * parts.0 + parts.1 * parts.1).squareRoot() / 24_000
        }
    }

    let queue = DispatchQueue(label: "CallEngineTests")

    override class func setUp() {
        CallDecoderProgram.install()
        XCTestObservationCenter.shared.addTestObserver(QuitAfterTests())
    }

    func configuration(_ version: String, isOutgoing: Bool, key: Data = Data((0 ..< 256).map { UInt8($0) })) -> CallInstance.Configuration {
        var configuration = CallInstance.Configuration(version: version, key: key, isOutgoing: isOutgoing)
        configuration.allowsP2P = true
        configuration.audio = .external(isProcessed: true)
        return configuration
    }

    func connect(_ version: String, _ caller: Side, _ callee: Side) {
        queue.sync {
            for (side, other, isOutgoing) in [(caller, callee, true), (callee, caller, false)] {
                side.instance = CallInstance(configuration(version, isOutgoing: isOutgoing), camera: nil, queue: queue) { [unowned side, unowned other] event in
                    if case let .signaling(data) = event { other.instance?.receive(signaling: data) } else { side.events.append(event) }
                }
                side.instance?.setMuted(false)
            }
        }
    }

    func stop(_ sides: [Side]) {
        let last = Side(frequency: 0)
        queue.sync { last.instance = CallInstance(configuration("13.0.0", isOutgoing: true), camera: nil, queue: queue) { _ in } }
        for sides in [sides, [last]] {
            let stopped = expectation(description: "stopped")
            stopped.expectedFulfillmentCount = sides.count
            queue.sync {
                for side in sides {
                    side.instance?.stop { _ in stopped.fulfill() }
                    side.instance = nil
                }
            }
            wait(for: [stopped], timeout: 10)
        }
    }

    func wait(_ seconds: Double, _ sides: [Side], until isDone: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        var next = Date()
        while Date() < end {
            if queue.sync(execute: { sides.forEach { $0.exchangeAudio() }; return isDone() }) { return true }
            next += 0.01
            Thread.sleep(until: next)
        }
        return false
    }
}
