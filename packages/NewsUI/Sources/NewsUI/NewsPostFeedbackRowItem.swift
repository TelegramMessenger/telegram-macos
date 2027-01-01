import Foundation
import LoomApp
import NewsRules

struct NewsPostFeedbackPanelId: Hashable {
    let post: String
}

final class NewsPostFeedbackRowItem: NewsRow {
    let post: NewsPost
    let phase: NewsPostFeedbackPhase
    let fading: Bool
    let appearTime: Double?
    let undo: () -> Void
    let choose: (NewsPostFeedbackChoice) -> Void
    let restoring: NewsPostRowItem?
    private let undoMorph: () -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?, restoring: NewsPostRowItem? = nil, undo: @escaping () -> Void, undoMorph: @escaping () -> Void = {}, choose: @escaping (NewsPostFeedbackChoice) -> Void) {
        self.restoring = restoring
        self.undoMorph = undoMorph
        self.post = post
        self.phase = phase
        self.fading = fading
        self.appearTime = appearTime
        self.undo = undo
        self.choose = choose

        super.init(initialSize, stableId: stableId)
    }

    var isSlim: Bool {
        isReader && isDone
    }

    override var height: CGFloat {
        isSlim ? NewsRowMeasurement.slimFeedbackHeight : NewsRowMeasurement.feedbackHeight
    }

    var isDone: Bool {
        phase.choice != nil
    }

    func perform(_ action: String) {
        switch action {
        case "undo":
            undo()
        case "undoMorph":
            undoMorph()
        case "hideChannel":
            choose(.hideChannel)
        case "fewerLikeThis":
            choose(.fewerLikeThis)
        default:
            break
        }
    }

    var isReader: Bool {
        post.isReaderPresentation
    }

    static func cardMatch(_ identity: String) -> String {
        "news_card_" + identity
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        let result = super.makeSize(width)
        if width.isFinite, width > 0 {
            _ = restoring?.makeSize(width)
        }
        return result
    }

    func record(key: Int, times: NewsFeedbackTimes, avatar: String, cascade: Value = .null, restored: Value = .null) -> Value {
        return .record([
            "key": .int(key),
            "kind": .string("feedback"),
            "height": .double(Double(height)),
            "phase": .string(isDone ? "done" : "asking"),
            "channelTitle": .string(post.channelTitle),
            "avatar": .string(avatar),
            "doneChoice": phase.choice.map { .string($0.rawValue) } ?? .null,
            "fading": .bool(fading),
            "appearAt": .double(appearTime ?? 0),
            "doneAt": .double(times.done),
            "fadeAt": .double(times.fade),
            "cascade": cascade,
            "cardMatch": isReader ? .string(NewsPostFeedbackRowItem.cardMatch(post.identity)) : .null,
            "slim": .bool(isSlim),
            "post": restored,
        ])
    }
}

struct NewsFeedbackTimes: Equatable {
    var done: Double = 0
    var fade: Double = 0

    mutating func advance(from previous: NewsPostFeedbackRowItem, to item: NewsPostFeedbackRowItem, now: Double) {
        if previous.phase == .asking, item.isDone {
            done = now
        }
        if !previous.fading, item.fading {
            fade = now
        }
    }
}
