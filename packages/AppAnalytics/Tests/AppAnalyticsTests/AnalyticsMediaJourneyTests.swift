import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsMediaJourneyTests: AnalyticsFlowTestCase {
    private typealias Spec = AnalyticsMediaJourney.Spec

    private func journey(_ analytics: Analytics, entry: Spec.EntryPoint = .clipboard, mode: Spec.MediaMode = .media, source: AnalyticsScreen? = .chat) -> AnalyticsMediaJourney {
        AnalyticsMediaJourney(context: ordinary(analytics), entry: entry, mode: mode, source: source)
    }

    private func selected(_ analytics: Analytics, entry: Spec.EntryPoint = .clipboard, count: Int = 1, mode: Spec.MediaMode = .media, context: AnalyticsContext? = nil) -> AnalyticsMediaJourney {
        let task = AnalyticsMediaJourney(context: context ?? ordinary(analytics), entry: entry, mode: mode, source: context == nil ? .chat : nil)
        task.selected(count: count, mode: mode)
        return task
    }

    private func submit(_ task: AnalyticsMediaJourney, parts: Int = 1, via: Spec.SubmitVia = .enter, scheduled: Bool = false, silent: Bool = false) -> AnalyticsMediaSubmission? {
        task.beginSubmission(parts: parts, via: via, scheduled: scheduled, silent: silent)
    }

    func testMultipartSubmissionContextRetentionMismatchAndAccountSwitch() {
        let analytics = hub(); let origin = ordinary(analytics)
        let task = selected(analytics, entry: .attachFile, count: 21, context: origin)
        let sub = submit(task, parts: 4)
        XCTAssertTrue(sub?.context === origin); sub?.restrict(to: origin)
        let skipped = sub?.group(part: 0, count: 1); XCTAssertNotNil(skipped); sub?.skip(part: 0)
        analytics.setSink({ [unowned self] name, value in
            XCTAssertEqual(task.retainedStateCount, 0)
            XCTAssertTrue(sub?.context.isExcluded == true)
            XCTAssertEqual(skipped?.retainedStateCount, 0)
            skipped?.complete(index: 0, buildResult: { XCTFail("Read result after completion"); return .accepted })
            XCTAssertEqual(name, AnalyticsEventName.flowEnd.rawValue)
            if case let .dictionary(data) = value { self.sent.append(data); self.events.append((name, data)) }
        }, owner: owner)
        for part in [3, 1, 2] { sub?.restrict(to: origin); sub?.group(part: part, count: 1)?.complete(index: 0, result: .accepted) }
        assertPayload(["attachment_count": .string("21_100"), "entry_point": .string("attach_file"), "outcome": .string("success")])
        sub?.complete(part: 3, result: .rejected); XCTAssertEqual(sent.count, 1); XCTAssertTrue(sub?.context.isExcluded == true)

        let mismatchTask = selected(analytics, count: 11, context: origin); let mismatch = submit(mismatchTask, parts: 3)
        mismatch?.complete(part: 0, result: .accepted); let pending = mismatch?.group(part: 1, count: 2); pending?.complete(index: 0, result: .accepted)
        mismatch?.restrict(to: analytics.excludedContext()); let reads = clockReads; mismatch?.restrict(to: origin)
        pending?.complete(index: 1, buildResult: { XCTFail("Read result after private batch handoff"); return .accepted })
        mismatch?.complete(part: 2, result: .accepted); XCTAssertNil(mismatch?.group(part: 2, count: 1))
        XCTAssertEqual(mismatchTask.retainedStateCount, 0); XCTAssertEqual(clockReads, reads)

        let discardedSub = submit(selected(analytics, count: 2, context: origin), parts: 2)!
        discardedSub.restrict(to: analytics.excludedContext())
        XCTAssertTrue(discardedSub.context.isExcluded); XCTAssertNil(discardedSub.context.scope)
        let later = analytics.captureContext(owner: owner, privacy: .ordinary, inherited: discardedSub.context)
        XCTAssertTrue(later.isExcluded); XCTAssertNil(later.scope); discardedSub.restrict(to: origin); XCTAssertTrue(discardedSub.context.isExcluded)

        let switched = selected(analytics, entry: .dropTarget, count: 2, mode: .file, context: origin)
        let switchSub = submit(switched, parts: 2, via: .direct); switchSub?.complete(part: 0, result: .accepted)
        revoke(analytics, .accountChange, failMessage: "Emitted previous account's batch"); let switchReads = clockReads
        XCTAssertTrue(switchSub?.context.isExcluded == true); XCTAssertFalse(switchSub?.context.scope?.isValid == true)
        switchSub?.restrict(to: analytics.unresolvedContext()); switchSub?.complete(part: 1, result: .accepted)
        XCTAssertEqual(switched.retainedStateCount, 0); XCTAssertEqual(clockReads, switchReads); XCTAssertEqual(sent.count, 1); XCTAssertEqual(logs.count, sent.count)
    }

    func testOriginSurvivesAdditionsRecoveryAndPreviewRestrictions() {
        let analytics = hub()
        let task = selected(analytics, entry: .attachFile, mode: .file)
        task.previewShown(); task.step(.addPaste); task.selected(count: 3, mode: .mixed); task.step(.addDrop); task.blocked(.captionLimit); task.retry()
        submit(task, via: .cmdEnter, scheduled: true, silent: true)?.complete(part: 0, result: .accepted)
        assertPayload(["entry_point": .string("attach_file"), "submit_via": .string("cmd_enter"), "media_mode": .string("mixed"), "attachment_count": .string("2_5"), "last_blocker": .string("caption_limit"), "retry_count": .string("1"), "scheduled": .bool(true), "silent": .bool(true), "via": nil], steps: ["acquire", "acquired", "preview", "add_paste", "acquired", "add_drop", "blocked", "retry", "submit", "accepted"])

        let origin = ordinary(analytics)
        let matched = selected(analytics, entry: .attachFile, mode: .file, context: origin)
        matched.restrict(to: origin); matched.previewShown(); matched.restrict(to: origin); matched.cancel()
        assertPayload(["entry_point": .string("attach_file")], steps: ["acquire", "acquired", "preview", "cancel"])

        for context in incompatibleContexts(for: analytics) {
            let blocked = selected(analytics, context: origin); blocked.restrict(to: context); XCTAssertEqual(blocked.retainedStateCount, 0)
            let reads = clockReads; blocked.restrict(to: origin); blocked.previewShown(); blocked.step(.addPaste); blocked.cancel(); XCTAssertEqual(clockReads, reads)
        }
        let pendingTask = selected(analytics, entry: .dropTarget, context: origin); let sub = submit(pendingTask)
        let group = sub?.group(part: 0, count: 2); group?.complete(index: 0, result: .accepted)
        pendingTask.restrict(to: analytics.excludedContext()); let reads = clockReads
        group?.complete(index: 1, buildResult: { XCTFail("Built result after private preview restriction"); return .accepted })
        sub?.complete(part: 0, result: .accepted); pendingTask.restrict(to: origin); pendingTask.cancel()
        XCTAssertEqual(pendingTask.retainedStateCount, 0); XCTAssertEqual(clockReads, reads)

        let beforeDisabled = clockReads; let fresh = hub(); fresh.isEnabled = false; let disabled = journey(fresh); fresh.isEnabled = true
        disabled.restrict(to: ordinary(fresh)); disabled.step(.addDrop); disabled.cancel(); XCTAssertEqual(clockReads, beforeDisabled)
        let revoked = selected(fresh); revoke(fresh, .privatePresentation); let revReads = clockReads
        revoked.restrict(to: ordinary(fresh)); revoked.previewShown(); revoked.cancel()
        XCTAssertEqual(revoked.retainedStateCount, 0); XCTAssertEqual(clockReads, revReads); XCTAssertEqual(sent.count, 2); XCTAssertEqual(logs.count, sent.count)
    }

    func testPreviewStepsDialogAndArchiveTransitions() {
        let analytics = hub()
        let cases: [(Spec.EntryPoint, Int, Spec.MediaMode, Spec.LastBlocker?, [Spec.Step], Spec.SubmitVia, Bool, Spec.Step?, [String: JSON?], [String], [String])] = [
            (.attachFile, 2, .file, .permission, [.addPasteUnchanged, .addDropUnchanged], .enter, false, nil, ["entry_point": .string("attach_file"), "attachment_count": .string("2_5"), "media_mode": .string("file"), "last_blocker": .string("permission"), "retry_count": .string("0"), "outcome": .string("success")], ["acquire", "acquired", "preview", "blocked", "add_paste_unchanged", "add_drop_unchanged", "submit", "accepted"], []),
            (.dropTarget, 1, .media, nil, [.openCoverPicker, .cancelCoverPicker, .openCoverPicker, .openEditor, .applyCover, .removeCover], .sendControl, false, .applyCover, ["entry_point": .string("drop_target"), "attachment_count": .string("1")], ["acquire", "acquired", "preview", "open_cover_picker", "cancel_cover_picker", "open_cover_picker", "open_editor", "apply_cover", "remove_cover", "submit", "accepted"], []),
            (.attachPhotoVideo, 2, .media, nil, [.openPrice, .cancelPrice, .openPrice, .applyPrice, .removePrice], .enter, false, .applyPrice, ["entry_point": .string("attach_photo_video")], ["acquire", "acquired", "preview", "open_price", "cancel_price", "open_price", "apply_price", "remove_price", "submit", "accepted"], ["price", "amount"]),
            (.dropTarget, 1, .media, nil, [.openEffectPremium], .sendControl, false, .openEffectPremium, ["entry_point": .string("drop_target")], ["acquire", "acquired", "preview", "open_effect_premium", "submit", "accepted"], ["effect", "purchase", "premium"]),
            (.attachPhotoVideo, 3, .media, nil, [.openSchedule, .cancelSchedule, .openConfirmation, .cancelConfirmation, .openSchedule], .sendMenu, true, nil, ["outcome": .string("success"), "entry_point": .string("attach_photo_video"), "scheduled": .bool(true), "retry_count": .string("0")], ["acquire", "acquired", "preview", "open_schedule", "cancel_schedule", "open_confirmation", "cancel_confirmation", "open_schedule", "submit", "accepted"], []),
        ]
        for (entry, count, mode, blocker, preSteps, via, scheduled, postStep, expected, expectedSteps, forbidden) in cases {
            let previous = sent.count; let task = selected(analytics, entry: entry, count: count, mode: mode); task.previewShown()
            if let blocker = blocker { task.blocked(blocker) }; preSteps.forEach { task.step($0) }; XCTAssertEqual(sent.count, previous)
            let sub = submit(task, via: via, scheduled: scheduled); if let postStep = postStep { task.step(postStep) }; sub?.complete(part: 0, result: .accepted)
            XCTAssertEqual(sent.count, previous + 1); assertPayload(expected, steps: expectedSteps)
            for token in forbidden { XCTAssertFalse(sent.last!.keys.contains { $0.contains(token) }) }
        }
        let confirmed = selected(analytics, mode: .file); confirmed.step(.openConfirmation); confirmed.step(.cancelConfirmation); XCTAssertEqual(sent.count, 5)
        confirmed.step(.openConfirmation); confirmed.cancel(); confirmed.cancel(); confirmed.step(.cancelConfirmation)
        assertPayload(["outcome": .string("cancelled")], steps: ["acquire", "acquired", "open_confirmation", "cancel_confirmation", "open_confirmation", "cancel"])

        let dropSchedule = selected(analytics, entry: .dropTarget, count: 2, mode: .file)
        dropSchedule.step(.openSchedule); dropSchedule.step(.cancelSchedule); dropSchedule.cancel()
        assertPayload(["outcome": .string("cancelled")], steps: ["acquire", "acquired", "open_schedule", "cancel_schedule", "cancel"], absent: ["submission_result", "scheduled"])

        let archive = selected(analytics, entry: .attachFile, count: 4, mode: .file)
        archive.previewShown(); archive.step(.selectArchive); archive.submissionBlocked(.preparation); archive.retrySubmissionIfBlocked()
        archive.selected(count: 4, mode: .archive); submit(archive, via: .sendControl)?.complete(part: 0, result: .accepted)
        assertPayload(["entry_point": .string("attach_file"), "media_mode": .string("archive"), "attachment_count": .string("2_5"), "retry_count": .string("1"), "last_blocker": .string("preparation")])
        XCTAssertTrue(steps().contains("select_archive")); XCTAssertTrue(Analytics.validate(type: AnalyticsEventName.flowEnd.rawValue, params: sent.last!).isEmpty)

        let returned = selected(analytics, count: 3)
        for step: Spec.Step in [.selectArchive, .selectFile, .selectMedia] { returned.step(step) }
        returned.cancel(); assertPayload(["media_mode": .string("media"), "entry_point": .string("clipboard")], steps: ["acquire", "acquired", "select_archive", "select_file", "select_media", "cancel"])
        XCTAssertEqual(sent.count, 9)
    }

    func testAcquisitionBatchesLifetimesAndCancellation() {
        let analytics = hub()
        for blocker in [Spec.LastBlocker.sizeLimit, .fileUnavailable, .permission] {
            let task = journey(analytics); task.fail(blocker); task.fail(.preparation); task.cancel()
            assertPayload(["entry_point": .string("clipboard"), "last_blocker": .string(blocker.rawValue), "outcome": .string("fail"), "attachment_count": .string("0")], steps: ["acquire", "blocked"], absent: ["submission_result", "submit_via"])
            XCTAssertEqual(task.retainedStateCount, 0)
        }
        let partial = journey(analytics); partial.blocked(.fileUnavailable); partial.selected(count: 2, mode: .media); partial.previewShown()
        submit(partial)?.complete(part: 0, result: .accepted)
        assertPayload(["entry_point": .string("clipboard"), "last_blocker": .string("file_unavailable"), "attachment_count": .string("2_5"), "retry_count": .string("0"), "outcome": .string("success")], steps: ["acquire", "blocked", "acquired", "preview", "submit", "accepted"])

        let direct = AnalyticsMediaJourney(context: ordinary(analytics), entry: .dropTarget, mode: .file, via: .dragDrop)
        direct.preparing(); direct.selected(count: 2, mode: .file); submit(direct, via: .direct)?.complete(part: 0, result: .accepted)
        assertPayload(["via": .string("drag_drop")], steps: ["acquire", "prepare", "acquired", "submit", "accepted"])

        let multi = selected(analytics, count: 21); let sub = submit(multi, parts: 4, via: .sendControl)
        XCTAssertNil(submit(multi, parts: 4)); multi.cancel(); multi.cancel()
        sub?.complete(part: 3, result: .accepted); sub?.complete(part: 0, result: .accepted); sub?.complete(part: 0, result: .rejected); sub?.complete(part: 2, result: .accepted)
        XCTAssertEqual(sent.count, 5); sub?.complete(part: 1, result: .accepted); sub?.complete(part: 1, result: .rejected)
        assertPayload(["outcome": .string("success"), "attachment_count": .string("21_100")]); XCTAssertEqual(multi.retainedStateCount, 0)

        submit(selected(analytics, count: 3))?.complete(part: 0, result: .partiallyAccepted)
        assertPayload(["outcome": .string("fail"), "submission_result": .string("partially_accepted")])

        for (first, expected): (Spec.SubmissionResult, String) in [(.accepted, "partially_accepted"), (.rejected, "rejected")] {
            let batch = submit(selected(analytics, count: 12), parts: 2, via: .sendControl)
            batch?.complete(part: 0, result: first); batch?.complete(part: 1, result: .rejected)
            assertPayload(["outcome": .string("fail"), "submission_result": .string(expected)])
        }
        var dropped: AnalyticsMediaJourney? = selected(analytics); dropped = nil
        var missing: AnalyticsMediaJourney? = selected(analytics); let missingSub = submit(missing!, parts: 2); missing = nil
        missingSub?.complete(part: 0, result: .accepted); missingSub?.complete(part: 1, result: nil); missingSub?.complete(part: 1, result: .accepted)
        var retained: AnalyticsMediaJourney? = selected(analytics); let retainedSub = submit(retained!); retained = nil
        retainedSub?.complete(part: 0, result: .accepted); assertPayload(["outcome": .string("success")])
        let cancelled = journey(analytics); cancelled.cancel(); cancelled.cancel(); cancelled.fail(.preparation)
        assertPayload(["outcome": .string("cancelled"), "attachment_count": .string("0")]); XCTAssertEqual(sent.count, 11); XCTAssertEqual(logs.count, sent.count)
    }

    func testDeniedDisabledAndRevokedContextsSuppressEverything() {
        let analytics = hub()
        let stepGroups: [[Spec.Step]] = [
            [.addPasteUnchanged, .addDropUnchanged], [.openCoverPicker, .cancelCoverPicker, .applyCover, .removeCover],
            [.openPrice, .applyPrice, .cancelPrice, .removePrice], [.openEffectPremium], [.openSchedule, .cancelSchedule, .openConfirmation, .cancelConfirmation],
        ]
        for privacy in [AnalyticsPrivacy.excluded, .unresolved] {
            let task = AnalyticsMediaJourney(context: analytics.captureContext(owner: owner, privacy: privacy), entry: .clipboard, mode: .media)
            task.selected(count: 10, mode: .file); task.blocked(.permission); task.retry(); task.preparing(); task.previewShown()
            stepGroups.flatMap { $0 }.forEach { task.step($0) }; XCTAssertNil(submit(task)); task.cancel(); task.fail(.preparation)
            XCTAssertEqual(task.retainedStateCount, 0)
        }
        analytics.isEnabled = false; let disabled = selected(analytics); stepGroups.flatMap { $0 }.forEach { disabled.step($0) }; disabled.fail(.sizeLimit)
        analytics.isEnabled = true; stepGroups.flatMap { $0 }.forEach { disabled.step($0) }; disabled.fail(.fileUnavailable); disabled.cancel()
        XCTAssertEqual(disabled.retainedStateCount, 0); XCTAssertEqual(clockReads, 0)

        for kind: Revocation in [.disable, .privatePresentation] {
            for group in stepGroups {
                let task = selected(analytics); task.blocked(.fileUnavailable); task.step(group[0]); revoke(analytics, kind)
                let reads = clockReads; group.forEach { task.step($0) }
                XCTAssertNil(submit(task, via: .sendMenu, scheduled: true)); task.fail(.permission); task.cancel()
                XCTAssertEqual(task.retainedStateCount, 0); XCTAssertEqual(clockReads, reads)
            }
        }
        for kind: Revocation in [.disable, .privatePresentation, .sinkReset] {
            let h = hub()
            let subTask = selected(h, count: 11); subTask.blocked(.captionLimit); subTask.retry()
            let sub = submit(subTask, parts: 2, via: .sendMenu); sub?.complete(part: 0, result: .accepted); XCTAssertGreaterThan(subTask.retainedStateCount, 0)
            let groupTask = selected(h); let groupSub = submit(groupTask, parts: 2); let group = groupSub?.group(part: 0, count: 2)
            group?.complete(index: 0, result: .accepted); XCTAssertGreaterThan(group?.retainedStateCount ?? 0, 0)
            let retryTask = selected(h); retryTask.submissionBlocked(.permission)
            revoke(h, kind, failMessage: "Revived media state"); let reads = clockReads
            sub?.complete(part: 1, result: .accepted); subTask.cancel()
            group?.complete(index: 1, buildResult: { XCTFail("Built revoked result"); return .accepted }); groupSub?.complete(part: 1, result: .accepted)
            retryTask.retrySubmissionIfBlocked(); retryTask.submissionBlocked(.captionLimit); retryTask.cancel()
            XCTAssertEqual(subTask.retainedStateCount, 0); XCTAssertEqual(groupTask.retainedStateCount, 0)
            XCTAssertEqual(group?.retainedStateCount, 0); XCTAssertEqual(retryTask.retainedStateCount, 0); XCTAssertEqual(clockReads, reads)
        }
        XCTAssertTrue(sent.isEmpty); XCTAssertTrue(logs.isEmpty)
    }

    func testConcurrencyInvalidInputsTimingsAndBounds() {
        let analytics = hub()
        let excluded = AnalyticsMediaJourney(context: ordinary(analytics), entry: .clipboard, mode: .media, source: .createSecretChat)
        excluded.selected(count: 1, mode: .media); excluded.cancel(); XCTAssertEqual(clockReads, 0); XCTAssertEqual(excluded.retainedStateCount, 0)

        let negative = journey(analytics); negative.selected(count: -1, mode: .media); negative.fail(.preparation); XCTAssertEqual(negative.retainedStateCount, 0)
        for count in [0, -1, 257, Int.max] { let t = selected(analytics); XCTAssertNil(submit(t, parts: count)); t.cancel(); XCTAssertEqual(t.retainedStateCount, 0) }
        let oob = selected(analytics); submit(oob)?.complete(part: 1, result: .accepted); XCTAssertEqual(oob.retainedStateCount, 0)

        for invalid in [-1, 2, Int.max] {
            let t = selected(analytics); let g = submit(t, parts: 2)?.group(part: 0, count: 2)
            g?.complete(index: invalid, buildResult: { XCTFail("Built invalid group result"); return .accepted })
            XCTAssertEqual(t.retainedStateCount, 0); XCTAssertEqual(g?.retainedStateCount, 0)
            let other = selected(analytics); submit(other, parts: 2)?.complete(part: invalid, result: .accepted); XCTAssertEqual(other.retainedStateCount, 0)
        }
        for count in [-1, 3, Int.max] { let t = selected(analytics); XCTAssertNil(submit(t)?.group(part: 0, count: count)); XCTAssertEqual(t.retainedStateCount, 0) }
        XCTAssertTrue(sent.isEmpty)

        let empty = journey(analytics); empty.previewShown(); XCTAssertNil(submit(empty))
        empty.selected(count: 1, mode: .media); empty.preparing(); XCTAssertNil(submit(empty))
        empty.previewShown(); empty.selected(count: 0, mode: .media); XCTAssertNil(submit(empty)); empty.cancel(); assertPayload(["attachment_count": .string("0")])

        let concTask = selected(analytics, count: 100); let concSub = submit(concTask, parts: 10, via: .sendControl)
        DispatchQueue.concurrentPerform(iterations: 200) { concSub?.complete(part: $0 % 10, result: .accepted) }; XCTAssertEqual(concTask.retainedStateCount, 0)
        let concGroup = submit(selected(analytics))?.group(part: 0, count: 2)
        DispatchQueue.concurrentPerform(iterations: 100) { concGroup?.complete(index: $0 % 2, result: .accepted) }
        assertPayload(["outcome": .string("success")]); XCTAssertEqual(concGroup?.retainedStateCount, 0)

        now = 100; let timed = journey(analytics); now += 0.234; timed.selected(count: 1, mode: .media); now += 1.7; timed.previewShown(); now += 0.9; timed.cancel()
        assertPayload(["duration_ms": .number(2000)])
        var payload = sent.last!
        XCTAssertTrue(Analytics.validate(type: AnalyticsEventName.flowEnd.rawValue, params: payload).isEmpty)
        payload["duration_ms"] = .number(2001); XCTAssertFalse(Analytics.validate(type: AnalyticsEventName.flowEnd.rawValue, params: payload).isEmpty)
        payload["duration_ms"] = .number(2000); payload["steps"] = .array([.array([.string("acquire"), .number(1)])]); payload["step_count"] = .number(1)
        XCTAssertFalse(Analytics.validate(type: AnalyticsEventName.flowEnd.rawValue, params: payload).isEmpty)

        let backwards = journey(analytics); now += 0.8; backwards.selected(count: 1, mode: .media); now -= 0.3; backwards.previewShown(); backwards.cancel()
        XCTAssertEqual(sent.count, 4); XCTAssertEqual(logs.count, sent.count)

        let unchanged = selected(analytics); unchanged.previewShown(); unchanged.step(.addPasteUnchanged); unchanged.step(.addPasteUnchanged); unchanged.step(.addDropUnchanged)
        for _ in 0..<100 { unchanged.step(.addPasteUnchanged); unchanged.step(.addDropUnchanged) }
        XCTAssertLessThanOrEqual(unchanged.retainedStateCount, 56); unchanged.cancel()
        XCTAssertEqual(steps().count, 50); XCTAssertEqual(Array(steps().prefix(5)), ["acquire", "acquired", "preview", "add_paste_unchanged", "add_drop_unchanged"])
        assertPayload(["attachment_count": .string("1"), "retry_count": .string("0"), "outcome": .string("cancelled"), "last_blocker": nil]); XCTAssertEqual(unchanged.retainedStateCount, 0)

        let retries = selected(analytics, count: Int.max, mode: .file); for _ in 0..<100 { retries.blocked(.permission); retries.retry() }
        XCTAssertLessThanOrEqual(retries.retainedStateCount, 55); retries.cancel()
        XCTAssertEqual(steps().count, 50); assertPayload(["retry_count": .string("4_plus"), "attachment_count": .string("101_plus"), "step_count": .number(203)])

        let blockedRetries = selected(analytics); for _ in 0..<100 { blockedRetries.submissionBlocked(.preparation); blockedRetries.retrySubmissionIfBlocked() }
        blockedRetries.submissionBlocked(.permission); XCTAssertLessThanOrEqual(blockedRetries.retainedStateCount, 56); blockedRetries.cancel()
        XCTAssertEqual(steps().count, 50); assertPayload(["retry_count": .string("4_plus")]); XCTAssertEqual(blockedRetries.retainedStateCount, 0)
    }

    func testComposerGroupsAndSubmissionBlockerRetries() {
        let analytics = hub()
        let emptySub = submit(selected(analytics), parts: 2); XCTAssertNil(emptySub?.group(part: 0, count: 0)); XCTAssertTrue(sent.isEmpty)
        emptySub?.complete(part: 1, result: .accepted); assertPayload(["outcome": .string("success")])

        let skipped = selected(analytics); let skipSub = submit(skipped, parts: 2); skipSub?.skip(part: 0); skipSub?.skip(part: 1)
        XCTAssertEqual(sent.count, 1); XCTAssertEqual(skipped.retainedStateCount, 0)

        let groupSub = submit(selected(analytics, count: 11), parts: 3, via: .cmdEnter, scheduled: true)
        let group = groupSub?.group(part: 0, count: 2); XCTAssertNotNil(group); XCTAssertNil(groupSub?.group(part: 0, count: 2))
        groupSub?.complete(part: 2, result: .accepted); group?.complete(index: 1, result: .rejected); group?.complete(index: 1, result: .accepted); groupSub?.complete(part: 1, result: .accepted)
        XCTAssertEqual(sent.count, 1); group?.complete(index: 0, result: .accepted); group?.end()
        assertPayload(["submission_result": .string("partially_accepted"), "outcome": .string("fail")]); XCTAssertEqual(group?.retainedStateCount, 0)

        for explicitlyEnd in [false, true] {
            let unfinished = selected(analytics); let sub = submit(unfinished, parts: 2); var pending = sub?.group(part: 0, count: 2)
            pending?.complete(index: 0, result: .accepted); if explicitlyEnd { pending?.end(); pending?.complete(index: 1, result: .accepted) }
            pending = nil; sub?.complete(part: 1, result: .accepted); XCTAssertEqual(unfinished.retainedStateCount, 0)
        }
        let dedupGroup = submit(selected(analytics))?.group(part: 0, count: 2)
        dedupGroup?.complete(index: 0, result: .accepted); dedupGroup?.complete(index: 0, buildResult: { XCTFail("Built duplicate result"); return .accepted })
        dedupGroup?.complete(index: 1, result: .accepted); dedupGroup?.complete(index: 1, buildResult: { XCTFail("Built finished result"); return .accepted })
        XCTAssertEqual(dedupGroup?.retainedStateCount, 0)

        let firstAttempt = journey(analytics, entry: .attachFile); firstAttempt.blocked(.sizeLimit); firstAttempt.selected(count: 1, mode: .file); firstAttempt.retrySubmissionIfBlocked()
        submit(firstAttempt, via: .sendControl)?.complete(part: 0, result: .accepted)
        assertPayload(["retry_count": .string("0"), "last_blocker": .string("size_limit")]); XCTAssertFalse(steps().contains("retry"))

        let retried = selected(analytics); retried.retrySubmissionIfBlocked(); retried.submissionBlocked(.captionLimit); retried.submissionBlocked(.captionLimit)
        retried.step(.addDrop); retried.selected(count: 2, mode: .media); retried.retrySubmissionIfBlocked(); retried.retrySubmissionIfBlocked()
        retried.submissionBlocked(.slowMode); retried.retrySubmissionIfBlocked(); submit(retried, via: .cmdEnter)?.complete(part: 0, result: .accepted)
        assertPayload(["retry_count": .string("2_3"), "last_blocker": .string("slow_mode"), "outcome": .string("success")])
        XCTAssertEqual(steps().filter { $0 == "retry" }.count, 2); XCTAssertEqual(retried.retainedStateCount, 0)

        let frozen = selected(analytics, entry: .attachFile, mode: .file); frozen.submissionBlocked(.preparation); frozen.retrySubmissionIfBlocked()
        let frozenSub = submit(frozen, via: .sendControl)
        for step: Spec.Step in [.addPaste, .addPasteUnchanged, .addDropUnchanged] { frozen.step(step) }
        frozen.selected(count: 100, mode: .mixed); frozen.submissionBlocked(.captionLimit); frozen.retrySubmissionIfBlocked()
        frozenSub?.complete(part: 0, result: .accepted)
        assertPayload(["retry_count": .string("1"), "last_blocker": .string("preparation"), "attachment_count": .string("1"), "media_mode": .string("file")])
        for name in ["add_paste", "add_paste_unchanged", "add_drop_unchanged"] { XCTAssertFalse(steps().contains(name)) }
        XCTAssertEqual(sent.count, 6)
    }
}
