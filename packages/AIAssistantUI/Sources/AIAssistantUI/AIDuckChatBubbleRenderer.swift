import Foundation
import LoomApp
import TelegramRust

struct AIDuckFlightState {
    private(set) var counter = 0
    private(set) var active: Int?

    var flying: Bool {
        return active != nil
    }

    mutating func begin() -> Int {
        counter += 1
        active = counter
        return counter
    }

    mutating func end(_ token: Int) {
        if active == token {
            active = nil
        }
    }

    mutating func cancel() {
        active = nil
    }
}

final class AIDuckChatBubbleRenderer {
    var onChange: ((Value) -> Void)?
    var isPaused = false {
        didSet { if isPaused != oldValue { publish() } }
    }
    private var imageRevisions: [Int64: Int] = [:]
    private var flights: [Int64: (target: () -> CGRect?, completion: (() -> Void)?)] = [:]
    private var capsule: (() -> CGRect?)?
    static let overflowId = Int64.min + 7
    static let closeStagger: Double = 1.0 / 60
    private var overflow = 0
    private(set) var physics: AIDuckBubblePhysics?

    var members: [Int64] {
        return physics?.members ?? []
    }

    func configure(members: [Int64], duckCenter: CGPoint, duckRadius: CGFloat, bounds: CGRect, busy: Bool) {
        if physics == nil {
            physics = AIDuckBubblePhysics(duckCenter: duckCenter, duckRadius: duckRadius, members: members, bounds: bounds, busy: busy)
        } else {
            physics?.busy = busy
            move(duckCenter: duckCenter, bounds: bounds)
            physics?.setMembers(members)
        }
        publish()
    }

    func setBusy(_ busy: Bool) {
        physics?.busy = busy
    }

    func hideCore() {
        physics?.hideCore()
    }

    func advancePhysics(_ elapsed: Double) {
        physics?.advance(elapsed)
    }

    func showImage(for id: Int64) {
        imageRevisions[id, default: 0] += 1
        publish()
    }

    static func imageOwner(_ name: String) -> Int64? {
        let parts = name.split(separator: ":")
        return parts.count == 3 && parts[0] == "duck.avatar" ? Int64(parts[1]) : nil
    }

    func move(duckCenter: CGPoint, bounds: CGRect) {
        physics?.duckCenter = duckCenter
        physics?.bounds = bounds
    }

    func advance(_ elapsed: Double) {
        physics?.advance(elapsed)
        publish()
    }

    func contains(_ point: CGPoint) -> Bool {
        return physics.map { $0.contains(CGPoint(x: point.x, y: $0.bounds.maxY - point.y)) } ?? false
    }

    var isCalm: Bool {
        return physics?.isCalm ?? false
    }

    func avatarFrames() -> [Int64: CGRect] {
        return physics?.avatarFrames ?? [:]
    }

    private func publish(at now: TimeInterval? = nil) {
        let place = now == nil ? nil : capsule?()
        guard var picture = physics?.picture(at: now, capsule: place, flights: flights.count), let onChange, let shown = picture.u32() else { return }
        func number() -> Value { .double(picture.f64() ?? 0) }
        let opacity = number(), gathered = number()
        let core: Value = shown & 4 == 0 ? .null : ["x": number(), "y": number(), "o": number()]
        let avatars = (0 ..< (picture.count() ?? 0)).map { _ -> Value in
            let id = Int64(bitPattern: picture.u64() ?? 0)
            return ["id": .string(String(id)), "image": .string(imageRevisions[id].map { "duck.avatar:\(id):\($0)" } ?? ""), "more": .int(id == Self.overflowId ? overflow : 0),
                    "x": number(), "y": number(), "k": number(), "turn": number(), "o": number()]
        }
        let droplets = (0 ..< (picture.count() ?? 0)).map { _ -> Value in [number(), number(), number(), number()] }
        let membrane: Value = shown & 2 == 0 ? .null : ["x": number(), "y": number(), "w": number(), "h": number(), "cx": number(), "cy": number(), "rx": number(), "ry": number(),
                                                        "o": number(), "thin": number(), "turn": number(), "d": .string(picture.string() ?? "")]
        onChange(["membrane": membrane, "o": opacity, "avatars": .list(avatars), "core": isPaused ? .null : core,
                  "drops": .list(droplets), "gathered": gathered, "popped": .bool(shown & 1 != 0)])
    }

    func fly(_ id: Int64, from: CGRect, to target: @escaping () -> CGRect?, fallback: CGRect, duration: Double, delay: Double, holds: Bool, now: TimeInterval, completion: (() -> Void)?) {
        let landing = target() ?? fallback
        guard physics?.fly(id, from: from, landing: landing, start: now + delay, duration: duration, holds: holds, reports: completion != nil) == true else {
            completion?()
            return
        }
        let replaced = flights[id]?.completion
        flights[id] = (target, completion)
        replaced?()
        advanceFlights(now)
    }

    func clearFlights() {
        flights.removeAll()
        capsule = nil
        physics?.clearFlights()
        publish()
    }

    func morphMembrane(opening: Bool, capsule: @escaping () -> CGRect?, fallback: CGRect, duration: Double, now: TimeInterval) {
        self.capsule = capsule
        let place = capsule() ?? fallback
        physics?.morph(opening: opening, capsule: place, duration: duration, now: now)
        publish(at: now)
    }

    func popMembrane() {
        if physics?.pop() == true { publish() }
    }

    func advanceFlights(_ now: TimeInterval) {
        defer { publish(at: now) }
        guard !flights.isEmpty else { return }
        let landings = flights.map { (id: $0.key, place: $0.value.target()) }
        var finished: [() -> Void] = []
        for (landing, state) in zip(landings, physics?.advanceFlights(now, landings: landings) ?? []) {
            if state.finished, let completion = flights[landing.id]?.completion {
                finished.append(completion)
                flights[landing.id]?.completion = nil
            }
            if state.gone { flights[landing.id] = nil }
        }
        finished.forEach { $0() }
    }

    func setOverflow(_ count: Int) { overflow = count }
}
