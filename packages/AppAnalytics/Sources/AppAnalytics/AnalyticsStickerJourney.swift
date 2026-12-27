import Foundation

public enum AnalyticsStickerSubmissionResult {
    case accepted
    case retryableFailure(AnalyticsFlows.StickersEdit.LastBlocker)
    case terminalFailure(AnalyticsFlows.StickersEdit.LastBlocker)
}

public final class AnalyticsStickerJourney: AnalyticsRetryFlowJourney {
    public typealias Spec = AnalyticsFlows.StickersEdit

    enum Stage {
        case acquiringImage
        case acquiringSticker
        case preparing
        case editing
        case ready
        case naming
        case preparingSend
        case submitting
    }

    let scope: AnalyticsScope?
    var flow: AnalyticsFlow<Spec>?
    var stage: Stage?
    var retryPending = false
    var retryCount = 0
    private var entry: Spec.EntryPoint?
    private var destination: Spec.Destination?
    private var attempt = 0

    public init(context: AnalyticsContext, entry: Spec.EntryPoint, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) {
        scope = Self.eligibleScope(for: context, source: source)
        start(context: context, source: source, prepare: {
            $0.set(entryPoint: entry)
            $0.set(via: via)
            $0.set(retryCount: ._0)
            $0.step(.attempt)
        }, activate: { flow in
            self.entry = entry
            let initial: (Spec.Destination?, Stage, Spec.Step) = switch entry {
            case .composerCreate: (nil, .acquiringImage, .openImagePicker)
            case .packAddImage: (.existingPack, .acquiringImage, .openImagePicker)
            case .packAddExisting: (.existingPack, .acquiringSticker, .openStickerPicker)
            case .packReplace: (.replacement, .acquiringImage, .openImagePicker)
            case .packRename: (.rename, .naming, .openName)
            }
            destination = initial.0
            stage = initial.1
            flow.step(initial.2)
            flow.set(destination: destination)
        })
    }

    private var canEdit: Bool { entry != .packAddExisting && entry != .packRename }

    public func imageSelected() { transition(from: .acquiringImage, to: .preparing, step: .imageSelected) }
    public func editorShown() { transition(when: { stage == .preparing || (stage == .ready && canEdit) }, to: .editing, step: .openEditor) }
    public func editorApplied(mode: Spec.ImageMode) {
        transition(when: { stage == .editing || (stage == .ready && canEdit) }, to: .ready, step: .applyEditor) { $0.set(imageMode: mode) }
    }
    public func existingStickerSelected() { transition(from: .acquiringSticker, to: .ready, step: .stickerSelected) }

    public func chooseDestination(_ destination: Spec.Destination) {
        scope?.perform {
            guard stage == .ready, entry == .composerCreate else { return }
            switch destination {
            case .send, .favorites, .newPack, .existingPack: break
            case .replacement, .rename: return
            }
            if self.destination != destination {
                self.destination = destination
                flow?.set(destination: destination)
                flow?.step(.chooseDestination)
            }
            guard scope?.isValid == true, stage == .ready else { return }
            if destination == .newPack {
                stage = .naming
                flow?.step(.openName)
            }
        }
    }

    public func nameAccepted() { transition(from: .naming, to: .ready, step: .acceptName) }

    public func cancelNaming() {
        scope?.perform {
            guard stage == .naming else { return }
            if entry == .packRename {
                cancel()
            } else {
                stage = .ready
                destination = nil
                flow?.set(destination: nil)
                flow?.step(.cancelName)
            }
        }
    }

    public func blocked(_ reason: Spec.LastBlocker) {
        scope?.perform {
            guard stage != nil, stage != .submitting else { return }
            flow?.set(lastBlocker: reason)
            flow?.step(.blocked)
        }
    }

    public func fail(_ reason: Spec.LastBlocker) {
        finishStep(when: { stage != nil && stage != .submitting }, step: .blocked, outcome: .fail) { $0.set(lastBlocker: reason) }
    }

    public func prepareSend() -> AnalyticsStickerSendRequest? {
        scope?.perform {
            guard stage == .ready, destination == .send else { return nil }
            guard attempt < 256 else {
                discard()
                return nil
            }
            stage = .preparingSend
            flow?.step(.prepareSend)
            guard stage == .preparingSend, scope?.isValid == true else { return nil }
            return AnalyticsStickerSendRequest(journey: self, attempt: attempt + 1)
        } ?? nil
    }

    fileprivate func sendStep(_ step: Spec.Step, attempt: Int) {
        scope?.perform {
            guard stage == .preparingSend, self.attempt + 1 == attempt else { return }
            switch step {
            case .openSchedule, .cancelSchedule, .openConfirmation, .cancelConfirmation:
                flow?.step(step)
            default:
                break
            }
        }
    }

    fileprivate func commitSend(attempt: Int, scheduled: Bool, silent: Bool) -> AnalyticsStickerSubmission? {
        scope?.perform {
            guard stage == .preparingSend, self.attempt + 1 == attempt else { return nil }
            flow?.set(scheduled: scheduled)
            flow?.set(silent: silent)
            return beginSubmission(from: .preparingSend)
        } ?? nil
    }

    fileprivate func cancelSend(attempt: Int) {
        finishStep(when: { stage == .preparingSend && self.attempt + 1 == attempt }, step: .cancel, outcome: .cancelled)
    }

    fileprivate func failSend(_ reason: Spec.LastBlocker, attempt: Int) {
        finishStep(when: { stage == .preparingSend && self.attempt + 1 == attempt }, step: .blocked, outcome: .fail) { $0.set(lastBlocker: reason) }
    }

    fileprivate func restrictSend(to context: AnalyticsContext, attempt: Int) {
        restrictScope(to: context) { (stage == .preparingSend && self.attempt + 1 == attempt) || (stage == .submitting && self.attempt == attempt) }
    }

    fileprivate func endSend(attempt: Int) {
        discardIf { stage == .preparingSend && self.attempt + 1 == attempt }
    }

    public func beginSubmission() -> AnalyticsStickerSubmission? {
        scope?.perform {
            guard destination != .send else { return nil }
            return beginSubmission(from: .ready)
        } ?? nil
    }

    private func beginSubmission(from expectedStage: Stage) -> AnalyticsStickerSubmission? {
        scope?.perform {
            guard stage == expectedStage, destination != nil else { return nil }
            guard attempt < 256 else {
                discard()
                return nil
            }
            attempt += 1
            stage = .submitting
            consumeRetry(param: .retryCount, step: .retry)
            flow?.step(.submit)
            guard stage == .submitting, scope?.isValid == true else { return nil }
            return AnalyticsStickerSubmission(journey: self, attempt: attempt)
        } ?? nil
    }

    fileprivate func resolve(attempt: Int, buildResult: () -> AnalyticsStickerSubmissionResult?) {
        scope?.perform {
            guard stage == .submitting, self.attempt == attempt else { return }
            let result = buildResult()
            guard stage == .submitting, self.attempt == attempt, scope?.isValid == true else { return }
            switch result {
            case .accepted?:
                finish(step: .accepted, .success)
            case let .retryableFailure(reason)?:
                stage = .ready
                retryPending = true
                flow?.set(lastBlocker: reason)
                flow?.step(.rejected)
            case let .terminalFailure(reason)?:
                finish(step: .rejected) { $0.set(lastBlocker: reason) }
            case nil:
                discard()
            }
        }
    }

    fileprivate func end(attempt: Int) { discardIf { stage == .submitting && self.attempt == attempt } }
    public func cancel() { finishStep(when: { stage != nil && stage != .submitting }, step: .cancel, outcome: .cancelled) }
    public func endInteraction() { discardIf { stage != .submitting && stage != .preparingSend } }
    public func endEditor() { discardIf { stage != .naming && stage != .submitting && stage != .preparingSend } }
    public func discard() {
        endObservation()
    }

    func revokeAnalytics() {
        resetRetryFlow()
        entry = nil
        destination = nil
        attempt = 0
    }

    var retainedStateCount: Int { retained([entry != nil, stage != nil, destination != nil, retryPending, retryCount != 0, attempt != 0]) }

    deinit {
        discard()
    }
}

public final class AnalyticsStickerSubmission {
    private let journey: AnalyticsStickerJourney
    private let attempt: Int

    fileprivate init(journey: AnalyticsStickerJourney, attempt: Int) {
        self.journey = journey
        self.attempt = attempt
    }

    public func complete(buildResult: () -> AnalyticsStickerSubmissionResult?) {
        journey.resolve(attempt: attempt, buildResult: buildResult)
    }

    public func end() {
        journey.end(attempt: attempt)
    }

    deinit {
        end()
    }
}

public final class AnalyticsStickerSendRequest {
    private let journey: AnalyticsStickerJourney
    private let attempt: Int

    fileprivate init(journey: AnalyticsStickerJourney, attempt: Int) {
        self.journey = journey
        self.attempt = attempt
    }

    public func restrict(to context: AnalyticsContext) {
        journey.restrictSend(to: context, attempt: attempt)
    }

    public func step(_ step: AnalyticsStickerJourney.Spec.Step) {
        journey.sendStep(step, attempt: attempt)
    }

    public func commit(scheduled: Bool, silent: Bool) -> AnalyticsStickerSubmission? {
        return journey.commitSend(attempt: attempt, scheduled: scheduled, silent: silent)
    }

    public func cancel() {
        journey.cancelSend(attempt: attempt)
    }

    public func fail(_ reason: AnalyticsStickerJourney.Spec.LastBlocker) {
        journey.failSend(reason, attempt: attempt)
    }

    public func end() {
        journey.endSend(attempt: attempt)
    }

    deinit {
        end()
    }
}
