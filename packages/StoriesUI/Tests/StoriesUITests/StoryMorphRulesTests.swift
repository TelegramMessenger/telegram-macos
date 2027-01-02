import Foundation
import PlatformServices
import XCTest
@testable import StoriesUI

final class StoryMorphPlanTests: XCTestCase {
    let avatar = StoryMorphShape(rect: CGRect(x: 32, y: 410, width: 50, height: 50), cornerRadius: 25)
    let story = StoryMorphShape(rect: CGRect(x: 397.5, y: 20, width: 405, height: 720), cornerRadius: 10)
    let contentSize = CGSize(width: 405, height: 720)

    private func openTimeline(snapshot: Bool = true) -> StoryMorphTimeline {
        let plan = MorphPlan(from: self.avatar.state(openness: 0), to: self.story.state(openness: 1), expanding: true)
        return StoryMorphTimeline(plan: plan, contentSize: self.contentSize, fades: .opening(hasSnapshot: snapshot))
    }

    private func covers(_ outer: CGRect, _ inner: CGRect) -> Bool {
        return outer.minX <= inner.minX && outer.minY <= inner.minY && outer.maxX >= inner.maxX && outer.maxY >= inner.maxY
    }

    func testOpenStartsExactlyOnTheSourceAndEndsExactlyOnTheStory() {
        let timeline = self.openTimeline()
        let first = timeline.samples[0]
        let last = timeline.samples[timeline.samples.count - 1]
        XCTAssertEqual(first.time, 0)
        XCTAssertEqual(first.geometry.bubble, self.avatar.rect)
        XCTAssertEqual(first.geometry.cornerRadius, 25, accuracy: 1e-9)
        XCTAssertEqual(last.time, timeline.plan.duration, accuracy: 1e-12)
        XCTAssertEqual(last.geometry.bubble, self.story.rect)
        XCTAssertEqual(last.geometry.cornerRadius, 10, accuracy: 1e-6)
        XCTAssertEqual(last.geometry.contentScale, 1, accuracy: 1e-9)
        XCTAssertEqual(last.geometry.contentFrame, CGRect(origin: .zero, size: self.contentSize))
        XCTAssertEqual(timeline.keyTimes.first?.doubleValue, 0)
        XCTAssertEqual(timeline.keyTimes.last?.doubleValue ?? 0, 1, accuracy: 1e-12)
    }

    func testDurationsStayInteractive() {
        let open = self.openTimeline().plan.duration
        XCTAssertGreaterThan(open, 0.35)
        XCTAssertLessThan(open, 0.75)
        let close = MorphPlan(from: self.story.state(openness: 1), to: self.avatar.state(openness: 0), expanding: false).duration
        XCTAssertGreaterThan(close, 0.25)
        XCTAssertLessThan(close, 0.5)
    }

    func testContentAlwaysFillsTheBubbleWithoutDistortion() {
        for timeline in [self.openTimeline(), StoryMorphTimeline(plan: MorphPlan(from: self.story.state(openness: 1), to: self.avatar.state(openness: 0), expanding: false), contentSize: self.contentSize, fades: .opening(hasSnapshot: true))] {
            for sample in timeline.samples {
                let geometry = sample.geometry
                let bounds = CGRect(origin: .zero, size: geometry.bubble.size)
                XCTAssertTrue(self.covers(geometry.contentFrame.insetBy(dx: -1e-6, dy: -1e-6), bounds), "gap at t=\(sample.time)")
                XCTAssertEqual(geometry.contentFrame.width / self.contentSize.width, geometry.contentFrame.height / self.contentSize.height, accuracy: 1e-9)
                XCTAssertEqual(geometry.contentFrame.midX, bounds.midX, accuracy: 1e-9)
                XCTAssertEqual(geometry.contentFrame.midY, bounds.midY, accuracy: 1e-9)
                XCTAssertGreaterThanOrEqual(geometry.cornerRadius, 0)
                XCTAssertLessThanOrEqual(geometry.cornerRadius, min(geometry.bubble.width, geometry.bubble.height) / 2 + 1e-9)
                XCTAssertTrue(self.covers(geometry.snapshotFrame.insetBy(dx: -1e-6, dy: -1e-6), bounds))
            }
        }
    }

    func testBubbleStaysRoundWhileItGrowsThenSettlesWithASmallBounce() {
        let timeline = self.openTimeline()
        let story = self.story.rect
        var maxHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
        var checkedHalfway = false
        for sample in timeline.samples {
            let bubble = sample.geometry.bubble
            maxHeight = max(maxHeight, bubble.height)
            maxWidth = max(maxWidth, bubble.width)
            let progress = (bubble.height - 50) / (story.height - 50)
            if !checkedHalfway, progress >= 0.5 {
                checkedHalfway = true
                let linearRadius = 25 + (10 - 25) * progress
                XCTAssertGreaterThan(sample.geometry.cornerRadius, linearRadius * 2, "the shape should still read as a bubble halfway")
            }
        }
        XCTAssertTrue(checkedHalfway)
        XCTAssertGreaterThan(maxHeight, story.height + 2)
        XCTAssertLessThan(maxHeight, story.height * 1.05)
        XCTAssertGreaterThan(maxWidth, story.width + 2)
        XCTAssertLessThan(maxWidth, story.width * 1.05)
    }

    func testSamplesHaveNoJumpsOrKinks() {
        let timeline = self.openTimeline()
        let samples = timeline.samples
        let travel = max(abs(self.story.rect.midX - self.avatar.rect.midX), abs(self.story.rect.height - self.avatar.rect.height))
        for i in 1 ..< samples.count {
            let a = samples[i - 1].geometry.bubble
            let b = samples[i].geometry.bubble
            let step = max(abs(b.midX - a.midX), abs(b.midY - a.midY), abs(b.width - a.width), abs(b.height - a.height))
            XCTAssertLessThan(step, travel * 0.12, "teleport between samples \(i - 1) and \(i)")
            if i >= 2, i < samples.count - 1 {
                let p = samples[i - 2].geometry.bubble
                let curvature = abs(b.height - 2 * a.height + p.height)
                XCTAssertLessThan(curvature, travel * 0.03, "kink at sample \(i - 1)")
            }
        }
    }

    func testSpringAndPlanBoundaryKeepsStoryCoordinates() {
        let springs: [MorphSpring] = [.position, .width, .height, .roundness, .openness, .collapse]
        XCTAssertEqual(springs.map(\.omega), [21, 22.5, 19, 15, 21, 23.56])
        XCTAssertEqual(springs.map(\.damping), [0.84, 0.74, 0.76, 0.92, 1, 1])
        let timeline = self.openTimeline()
        let plan = timeline.plan
        XCTAssertEqual(timeline.samples.count, plan.times.count)
        XCTAssertEqual(plan.state(at: 0).rect, avatar.rect)
        XCTAssertEqual(plan.state(at: plan.duration).rect, story.rect)
        for cut in [0.02, 0.08, 0.16, 0.3] {
            let state = plan.state(at: cut), velocity = plan.velocity(at: cut)
            let reversed = MorphPlan(from: state, to: avatar.state(openness: 0), velocity: velocity, expanding: false)
            XCTAssertEqual(reversed.state(at: 0), state)
            XCTAssertEqual(reversed.velocity(at: 0), velocity)
            XCTAssertEqual(reversed.state(at: reversed.duration).rect, avatar.rect)
        }
    }

    func testDegenerateInputsDoNotProduceBrokenTimelines() {
        let same = MorphPlan(from: self.story.state(openness: 1), to: self.story.state(openness: 1), expanding: false)
        XCTAssertEqual(same.duration, 0)
        let timeline = StoryMorphTimeline(plan: same, contentSize: self.contentSize, fades: .opening(hasSnapshot: false))
        XCTAssertEqual(timeline.samples.count, 1)
        XCTAssertEqual(timeline.keyTimes, [0])

        XCTAssertFalse(StoryMorphShape(rect: .zero, cornerRadius: 0).isValid)
        XCTAssertFalse(StoryMorphShape(rect: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), cornerRadius: 0).isValid)
        XCTAssertFalse(StoryMorphShape(rect: CGRect(x: 0, y: 0, width: 10, height: CGFloat.infinity), cornerRadius: 0).isValid)

        let tiny = StoryMorphTimeline(plan: MorphPlan(from: .init(center: .zero, size: CGSize(width: -5, height: 0), roundness: 3, openness: 0), to: .init(center: .zero, size: CGSize(width: -5, height: 0), roundness: 3, openness: 0), expanding: false), contentSize: self.contentSize, fades: .opening(hasSnapshot: false)).samples[0].geometry
        XCTAssertEqual(tiny.bubble.size, CGSize(width: 1, height: 1))
        XCTAssertEqual(tiny.cornerRadius, 0.5)
        let noContent = StoryMorphTimeline(plan: same, contentSize: .zero, fades: .opening(hasSnapshot: false)).samples[0].geometry
        XCTAssertEqual(noContent.contentScale, 1)
    }
}

final class StoryMorphFadeTests: XCTestCase {
    func testOpeningWithAvatarSnapshotCrossfadesTheAvatarIntoTheStory() {
        let fades = StoryMorphFades.opening(hasSnapshot: true)
        XCTAssertEqual(fades.values(openness: 0), .init(snapshot: 1, chrome: 0, bubble: 1, source: 0))
        XCTAssertGreaterThan(fades.values(openness: 0.15).snapshot, 0.6)
        XCTAssertEqual(fades.values(openness: 0.42).snapshot, 0)
        XCTAssertEqual(fades.values(openness: 1), .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        XCTAssertEqual(fades.values(openness: 1.4), fades.values(openness: 1))
        XCTAssertEqual(fades.values(openness: -0.2), fades.values(openness: 0))
    }

    func testOpeningWithoutSnapshotCrossfadesTheRealSource() {
        let fades = StoryMorphFades.opening(hasSnapshot: false)
        XCTAssertEqual(fades.values(openness: 0), .init(snapshot: 0, chrome: 0, bubble: 0, source: 1))
        XCTAssertEqual(fades.values(openness: 1), .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
    }

    func testClosingStartsExactlyWhereTheInterruptedOpeningWas() {
        for openSnapshot in [true, false] {
            for closeSnapshot in [true, false] {
                for hasDestination in [true, false] {
                    for q in stride(from: CGFloat(0.02), through: 1.0, by: 0.07) {
                        let current = StoryMorphFades.opening(hasSnapshot: openSnapshot).values(openness: q)
                        let closing = StoryMorphFades.closing(hasSnapshot: closeSnapshot && hasDestination, hasDestination: hasDestination, startOpenness: q, start: current)
                        let start = closing.values(openness: q)
                        XCTAssertEqual(start.chrome, current.chrome, accuracy: 1e-9)
                        XCTAssertEqual(start.bubble, current.bubble, accuracy: 1e-9)
                        if closeSnapshot && hasDestination || !hasDestination {
                            XCTAssertEqual(start.snapshot, current.snapshot, accuracy: 1e-9)
                        }
                        if hasDestination && !closeSnapshot {
                            XCTAssertEqual(start.source, current.source, accuracy: 1e-9)
                        }
                        let end = closing.values(openness: 0)
                        XCTAssertEqual(end.chrome, 0, accuracy: 1e-9)
                        if !hasDestination {
                            XCTAssertEqual(end.bubble, 0, accuracy: 1e-9)
                        } else if closeSnapshot {
                            XCTAssertEqual(end.snapshot, 1, accuracy: 1e-9)
                            XCTAssertEqual(end.bubble, 1, accuracy: 1e-9)
                        } else {
                            XCTAssertEqual(end.bubble, 0, accuracy: 1e-9)
                            XCTAssertEqual(end.source, 1, accuracy: 1e-9)
                        }
                    }
                }
            }
        }
    }

    func testClosingFromRestHidesChromeFirstAndRevealsTheAvatarLast() {
        let closing = StoryMorphFades.closing(hasSnapshot: true, hasDestination: true, startOpenness: 1, start: .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        XCTAssertEqual(closing.values(openness: 0.7).chrome, 0)
        XCTAssertEqual(closing.values(openness: 0.5).snapshot, 0)
        XCTAssertGreaterThan(closing.values(openness: 0.2).snapshot, 0.3)
        XCTAssertEqual(closing.values(openness: 0).snapshot, 1)
    }
}
