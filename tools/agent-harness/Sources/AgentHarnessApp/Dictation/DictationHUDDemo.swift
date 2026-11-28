import Foundation
import HarnessCore

@MainActor
final class DictationHUDDemo {
    enum State: Equatable {
        case recording
        case transcribing
        case processing
    }

    enum Ending: Equatable {
        case done
        case failed
        case cancelled
    }

    static let job: UInt64 = 0
    static let submitAt = 3.0
    static let processAt = 3.6
    static let failAt = 4.4
    static let doneAt = 5.2
    static let cancelAt = 1.8

    let hud: DictationHUD
    var sounds: DictationSoundPlayer?
    private(set) var state: State?
    private var generation = 0

    init(hud: DictationHUD, sounds: DictationSoundPlayer?) {
        self.hud = hud
        self.sounds = sounds
    }

    func show(_ state: State) {
        generation += 1
        hud.handle(.reset)
        switch state {
        case .recording:
            hud.handle(.started)
            hud.handle(.demoVoice)
            sounds?.play(.start)
        case .transcribing:
            hud.handle(.submitted(job: Self.job))
            hud.handle(.transcribing(job: Self.job))
        case .processing:
            hud.handle(.submitted(job: Self.job))
            hud.handle(.processing(job: Self.job))
        }
        self.state = state
    }

    func finish(_ ending: Ending) {
        generation += 1
        guard let state else { return }
        if state == .recording && ending != .cancelled {
            submit()
        }
        switch ending {
        case .done:
            hud.completed(job: Self.job, copied: false)
            sounds?.play(.done)
        case .failed:
            hud.handle(.jobFailed(job: Self.job))
            sounds?.play(.error)
        case .cancelled:
            hud.handle(.cancelled)
            hud.handle(.jobCancelled(job: Self.job))
            sounds?.play(.cancel)
        }
        self.state = nil
    }

    func play(_ ending: Ending = .done) {
        show(.recording)
        let run = generation
        switch ending {
        case .cancelled:
            after(Self.cancelAt, run) { $0.finish(.cancelled) }
        case .done, .failed:
            after(Self.submitAt, run) { $0.submit() }
            after(Self.processAt, run) { $0.hud.handle(.processing(job: Self.job)) }
            after(ending == .done ? Self.doneAt : Self.failAt, run) { $0.finish(ending) }
        }
    }

    func stop() {
        generation += 1
        state = nil
        hud.handle(.reset)
    }

    private func submit() {
        hud.handle(.submitted(job: Self.job))
        sounds?.play(.stop)
        state = .transcribing
    }

    private func after(_ delay: Double, _ run: Int, _ action: @escaping @MainActor (DictationHUDDemo) -> Void) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.generation == run else { return }
            action(self)
        }
    }
}
