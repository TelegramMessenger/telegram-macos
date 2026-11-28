import Foundation
import CoreGraphics
import HarnessCore

enum DictationRouteHandler {
    static let feedLock = NSLock()
    nonisolated(unsafe) static var feeding = false

    static func onMain<T>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { work() }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { work() }
        }
    }

    static func handle(_ route: DictationRoute, link: DictationLink) -> (Int, [String: Any])? {
        guard onMain({ DictationController.shared.isAvailable }) else {
            return nil
        }
        switch route {
        case .duck(let report):
            DictationDuckBoard.shared.record(report)
            return (200, ["ok": true])
        case .duckCues(let after, let wait):
            let (sequence, cues) = DictationDuckBoard.shared.cues(after: after, wait: wait)
            return (200, ["sequence": sequence, "cues": cues.map(\.json)])
        case .status:
            let phase = link.driver.map { driver in DictationStatusReport.phase(driver.queue.sync { driver.machine }) } ?? "idle"
            guard let report = onMain({ DictationController.shared.statusReport(phase: phase) }) else {
                return nil
            }
            return (200, report.json(transcript: link.diagnostics.transcript))
        case .diagnostics(let on):
            DictationEventTap.testEventsAllowed.withLock { $0 = on }
            let until = link.diagnostics.set(on)
            link.log("dictation diagnostics \(on ? "on for 30 min" : "off")")
            return (200, ["diagnostics": on, "expiresAt": until.map { ISO8601DateFormatter().string(from: $0) as Any } ?? NSNull()])
        case .start:
            let started = onMain { () -> Bool in
                guard DictationController.shared.canStart else { return false }
                DictationController.shared.menuStart()
                return true
            }
            return started ? (200, ["ok": true]) : (409, ["error": "dictation can't start now", "readiness": readiness()])
        case .stop:
            onMain { DictationController.shared.menuStop() }
            return (200, ["ok": true])
        case .cancel:
            onMain { DictationController.shared.menuCancel() }
            return (200, ["ok": true])
        case .press(let down):
            guard let listener = link.listener else {
                return (409, ["error": "the shortcut listener isn't running", "readiness": readiness()])
            }
            let inputs = DictationPressInputs.inputs(for: link.settings.shortcut, down: down)
            listener.inject(inputs, at: DictationClock.now())
            return (200, ["ok": true, "inputs": inputs.count])
        case .feed(let path):
            guard link.diagnostics.isOn else {
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            return feed(path, link: link)
        case .caret:
            guard link.diagnostics.isOn else {
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            return (200, DictationPaster.caretProbe())
        case .fly(let words, let from, let to, let intensity, let slowMotion):
            guard link.diagnostics.isOn else {
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            if words.isEmpty {
                onMain { DictationFlightOverlay.shared.testSpeed = Float(slowMotion) }
                return (200, ["ok": true, "testSpeed": slowMotion])
            }
            let caret = CGRect(x: to[0], y: to[1], width: 0, height: to[2])
            let start = CGPoint(x: from[0], y: from[1])
            let power = CGFloat(intensity)
            let duration = DictationFlightPath.duration(distance: hypot(caret.midX - start.x, caret.midY - start.y), intensity: power)
            onMain {
                DictationFlightOverlay.shared.slowMotion = Float(slowMotion)
                DictationFlightOverlay.shared.fly(words.map { DictationFlightOverlay.Word(text: $0, from: CGRect(x: start.x - 8, y: start.y - 8, width: 16, height: 16)) }, to: DictationCaret(rect: caret, font: nil), duration: duration, intensity: power, dark: true)
            }
            return (200, ["ok": true, "durationMs": Int(duration * 1000)])
        case .key(let action, let key):
            guard link.diagnostics.isOn else {
                DictationEventTap.testEventsAllowed.withLock { $0 = false }
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            return postKey(action, key: key)
        case .clip(let path):
            guard link.diagnostics.isOn else {
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            guard let samples = link.diagnostics.clip else {
                return (404, ["error": "no clip recorded since diagnostics were turned on"])
            }
            do {
                try DictationClip.wav(samples).write(to: URL(fileURLWithPath: path))
            } catch {
                return (500, ["error": error.localizedDescription])
            }
            return (200, ["path": path, "samples": samples.count])
        case .snapshot(let path):
            guard link.diagnostics.isOn else {
                return (403, ["error": "turn diagnostics on first: POST /v1/dictation/diagnostics {\"on\": true}"])
            }
            return snapshot(path)
        }
    }

    static let optionKeyCode: CGKeyCode = 58
    static let leftOptionDeviceFlag: UInt64 = 0x20
    static let arrowCodes: [String: CGKeyCode] = ["left": 123, "right": 124, "down": 125, "up": 126]

    static func testEvent(code: CGKeyCode, down: Bool, flags: UInt64, type: CGEventType? = nil) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return nil }
        if let type {
            event.type = type
        }
        event.flags = CGEventFlags(rawValue: flags)
        event.setIntegerValueField(.eventSourceUserData, value: DictationEventTap.testMarker)
        return event
    }

    static func postKey(_ action: String, key: String?) -> (Int, [String: Any]) {
        let option = CGEventFlags.maskAlternate.rawValue | leftOptionDeviceFlag
        var events: [CGEvent?] = []
        switch action {
        case "down":
            events = [testEvent(code: optionKeyCode, down: true, flags: option, type: .flagsChanged)]
        case "up":
            events = [testEvent(code: optionKeyCode, down: false, flags: 0, type: .flagsChanged)]
        case "arrow":
            let code = arrowCodes[key ?? "left"] ?? 123
            events = [testEvent(code: code, down: true, flags: option), testEvent(code: code, down: false, flags: option)]
        default:
            let code = arrowCodes[key ?? "left"] ?? 123
            events = [
                testEvent(code: optionKeyCode, down: true, flags: option, type: .flagsChanged),
                testEvent(code: code, down: true, flags: option),
                testEvent(code: code, down: false, flags: option),
                testEvent(code: optionKeyCode, down: false, flags: 0, type: .flagsChanged),
            ]
        }
        let posted = events.compactMap { $0 }
        guard posted.count == events.count else {
            return (500, ["error": "couldn't make the key events"])
        }
        for (index, event) in posted.enumerated() {
            event.post(tap: .cghidEventTap)
            if action == "chord", index < posted.count - 1 {
                Thread.sleep(forTimeInterval: 0.03)
            }
        }
        return (200, ["ok": true, "events": posted.count])
    }

    static func snapshot(_ path: String) -> (Int, [String: Any]) {
        guard let result = onMain({ DictationHUD.shared.snapshot(to: URL(fileURLWithPath: path)) }) else {
            return (409, ["error": "the indicator isn't on screen"])
        }
        return (200, result)
    }

    static func readiness() -> String {
        onMain { DictationStatusReport.readinessName(DictationController.shared.readiness) }
    }

    static func feed(_ path: String, link: DictationLink) -> (Int, [String: Any]) {
        let samples: [Float]
        switch DictationFeedPlan.decode(path: path) {
        case .success(let decoded):
            samples = decoded
        case .failure(let error):
            return (error.status, error.json)
        }
        let claimed = feedLock.withLock { () -> Bool in
            guard !feeding else { return false }
            feeding = true
            return true
        }
        guard claimed else {
            return (409, ["error": "another feed is running"])
        }
        defer { feedLock.withLock { feeding = false } }
        let ready = onMain { DictationController.shared.canStart && !DictationController.shared.isBusy }
        guard ready else {
            return (409, ["error": "dictation can't start now", "readiness": readiness()])
        }
        let microphone = onMain { DictationController.shared.microphone }
        let before = link.last.count
        let duration = DictationAudioFormat.nanoseconds(samples: samples.count)
        link.log("dictation feed: \(duration / DictationClock.millisecond) ms of audio")
        microphone.queue.sync { microphone.setMuted(true) }
        var muted = true
        func unmute() {
            guard muted else { return }
            muted = false
            microphone.queue.sync { microphone.setMuted(false) }
        }
        defer { unmute() }
        let origin = DictationClock.now()
        var offset: UInt64 = 0
        func push(_ chunks: [[Float]]) {
            for chunk in chunks {
                let at = origin + offset
                offset += DictationAudioFormat.nanoseconds(samples: chunk.count)
                let due = origin + offset
                let now = DictationClock.now()
                if due > now {
                    Thread.sleep(forTimeInterval: Double(due - now) / Double(DictationClock.second))
                }
                microphone.queue.async { microphone.feed(chunk, at: at) }
            }
        }
        push(DictationFeedPlan.silence(DictationFeedPlan.preRoll))
        let started = onMain { () -> Bool in
            guard DictationController.shared.canStart else { return false }
            DictationController.shared.menuStart()
            return true
        }
        guard started else {
            return (409, ["error": "dictation can't start now", "readiness": readiness()])
        }
        push(DictationFeedPlan.chunks(samples))
        onMain { DictationController.shared.menuStop() }
        push(DictationFeedPlan.silence(DictationFeedPlan.trailing))
        microphone.queue.sync {}
        unmute()
        let limit = Date().addingTimeInterval(Double(duration) / Double(DictationClock.second) * 2 + 45)
        while link.last.count == before, Date() < limit {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let last = link.last
        guard last.count != before else {
            return (504, ["error": "the session didn't finish in time"])
        }
        var body: [String: Any] = ["outcome": last.outcome ?? "unknown", "durationMs": duration / DictationClock.millisecond]
        body["reason"] = last.reason
        body["characters"] = last.characters
        body["language"] = last.language
        body["transcript"] = link.diagnostics.transcript
        return (200, body)
    }
}
