import XCTest
@testable import DuckKit

final class DuckCycleTests: XCTestCase {
    final class Model {
        enum Panel { case closed, open, closing }
        let legacy: Bool
        var panel = Panel.closed
        var keyed = true
        var visible = true
        var counter = 0
        var flights = AIDuckFlightState()
        var timers: [(time: Double, action: () -> Void)] = []
        var now = 0.0
        var emerged = 0
        var flewIn = 0
        var fadedInAfterClose = 0
        var hiddenWhileClosing = 0
        let openLanding = 0.85
        let closeLanding = 0.62

        init(legacy: Bool) {
            self.legacy = legacy
        }

        var flying: Bool {
            return legacy ? counter > 0 : flights.flying
        }

        func after(_ delay: Double, _ action: @escaping () -> Void) {
            timers.append((now + delay, action))
        }

        func run(until time: Double) {
            while let next = timers.enumerated().filter({ $0.element.time <= time }).min(by: { $0.element.time < $1.element.time }) {
                timers.remove(at: next.offset)
                now = next.element.time
                next.element.action()
            }
            now = time
        }

        func update() {
            guard !flying else {
                return
            }
            let shows = legacy ? panel == .closed : panel != .open
            if shows {
                if !keyed || !visible {
                    keyed = true
                    if !visible {
                        visible = true
                        if panel == .closed {
                            fadedInAfterClose += 1
                        }
                    }
                }
            } else if keyed {
                keyed = false
                if panel == .closing {
                    hiddenWhileClosing += 1
                }
                after(0.22) { [self] in
                    if !keyed {
                        visible = false
                    }
                }
            }
        }

        func open() {
            panel = .open
            if visible, keyed {
                flewIn += 1
                keyed = false
                if legacy {
                    counter += 1
                    after(openLanding) { [self] in
                        counter = max(0, counter - 1)
                        visible = false
                        update()
                    }
                } else {
                    let token = flights.begin()
                    after(openLanding) { [self] in
                        flights.end(token)
                        if flights.active == nil, panel == .open {
                            visible = false
                        }
                        update()
                    }
                }
            } else {
                update()
            }
        }

        func close(morph: Double) {
            panel = .closing
            var emerges = true
            if legacy {
                emerges = counter == 0
            } else if flights.flying {
                flights.cancel()
            }
            if emerges {
                emerged += 1
                visible = true
                keyed = true
                if legacy {
                    counter += 1
                    after(closeLanding) { [self] in
                        counter = max(0, counter - 1)
                        update()
                    }
                } else {
                    let token = flights.begin()
                    after(closeLanding) { [self] in
                        flights.end(token)
                        update()
                    }
                }
            }
            after(morph) { [self] in
                panel = .closed
                update()
            }
        }
    }

    private func cycle(_ model: Model, openFor: Double, closedFor: Double, morphs: [Double]) {
        var time = 0.0
        for morph in morphs {
            model.run(until: time)
            model.open()
            time += openFor
            model.run(until: time)
            model.close(morph: morph)
            time += closedFor
        }
        model.run(until: time + 2)
    }

    func testEveryCloseFliesBackAndEveryOpenFliesIn() {
        let morphs = [0.55, 0.95, 0.7, 1.1, 0.8]
        for (openFor, closedFor) in [(2.0, 1.5), (0.6, 1.5), (2.0, 0.4)] {
            let model = Model(legacy: false)
            cycle(model, openFor: openFor, closedFor: closedFor, morphs: morphs)
            XCTAssertEqual(model.emerged, morphs.count, "open \(openFor) s, closed \(closedFor) s")
            XCTAssertEqual(model.flewIn, morphs.count, "open \(openFor) s, closed \(closedFor) s")
            XCTAssertEqual(model.hiddenWhileClosing, 0)
            XCTAssertEqual(model.fadedInAfterClose, 0)
        }
    }

    func testTheOldRulesLoseFlights() {
        let morphs = [0.55, 0.95, 0.7, 1.1, 0.8]
        let slow = Model(legacy: true)
        cycle(slow, openFor: 2.0, closedFor: 1.5, morphs: morphs)
        XCTAssertGreaterThan(slow.hiddenWhileClosing, 0)
        XCTAssertGreaterThan(slow.fadedInAfterClose, 0)
        let quick = Model(legacy: true)
        cycle(quick, openFor: 0.6, closedFor: 1.5, morphs: morphs)
        XCTAssertLessThan(quick.emerged, morphs.count)
    }

    func testAReplacedFlightStillCompletes() {
        let renderer = AIDuckChatBubbleRenderer()
        renderer.configure(members: [1], duckCenter: CGPoint(x: 100, y: 100), duckRadius: 26, bounds: CGRect(x: 0, y: 0, width: 400, height: 300), busy: false)
        var first = 0
        var second = 0
        renderer.fly(1, from: CGRect(x: 0, y: 0, width: 10, height: 10), to: { CGRect(x: 50, y: 50, width: 10, height: 10) }, fallback: .zero, duration: 0.4, delay: 0, holds: false, now: 0) { first += 1 }
        renderer.fly(1, from: CGRect(x: 0, y: 0, width: 10, height: 10), to: { CGRect(x: 80, y: 80, width: 10, height: 10) }, fallback: .zero, duration: 0.4, delay: 0, holds: false, now: 0.1) { second += 1 }
        XCTAssertEqual(first, 1)
        for step in 0 ..< 60 {
            renderer.advanceFlights(0.1 + Double(step) / 60)
        }
        XCTAssertEqual(second, 1)
    }
}
