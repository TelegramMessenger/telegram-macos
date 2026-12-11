import Cocoa
import TGUIKit
import TelegramContext
import Localization
import LoomCore

struct NewsPostFeedbackPanelId: Hashable {
    let post: String
}

final class NewsPostFeedbackRowItem: NewsRow {
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 8
    static let headerHeight: CGFloat = 20
    static let choiceHeight: CGFloat = 36
    static let checkSize: CGFloat = 26
    static let cornerRadius: CGFloat = 18

    static let choices: [NewsPostFeedbackChoice] = [.hideChannel, .fewerLikeThis]

    let context: any AccountContextProtocol
    let post: NewsPost
    let phase: NewsPostFeedbackPhase
    let fading: Bool
    let appearTime: Double?
    let undo: () -> Void
    let choose: (NewsPostFeedbackChoice) -> Void
    let title: String
    let choiceTitles: [String]
    let confirmation: String

    let restoring: NewsPostRowItem?
    private let undoMorph: () -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?, restoring: NewsPostRowItem? = nil, undo: @escaping () -> Void, undoMorph: @escaping () -> Void = {}, choose: @escaping (NewsPostFeedbackChoice) -> Void) {
        self.restoring = restoring
        self.undoMorph = undoMorph
        self.context = context
        self.post = post
        self.phase = phase
        self.fading = fading
        self.appearTime = appearTime
        self.undo = undo
        self.choose = choose

        let channelTitle = post.peer.displayTitle
        self.title = L.news.postFeedbackRowItemPostHidden
        self.choiceTitles = NewsPostFeedbackRowItem.choices.map { choice in
            switch choice {
            case .hideChannel:
                return L.news.postFeedbackRowItemHideChannel(channelTitle)
            case .fewerLikeThis:
                return L.news.postFeedbackRowItemHideSimilar
            }
        }
        switch phase {
        case .asking:
            self.confirmation = ""
        case .done(.hideChannel):
            self.confirmation = L.news.postFeedbackRowItemChannelHidden(channelTitle)
        case .done(.fewerLikeThis):
            self.confirmation = L.news.postFeedbackRowItemFewerSimilar
        }
        super.init(initialSize, stableId: stableId)
    }

    static let slimCardHeight: CGFloat = 40

    var isSlim: Bool {
        isReader && isDone
    }

    var cardHeight: CGFloat {
        if isSlim {
            return NewsPostFeedbackRowItem.slimCardHeight
        }
        let count = CGFloat(NewsPostFeedbackRowItem.choices.count)
        return NewsPostFeedbackRowItem.padding * 2 + NewsPostFeedbackRowItem.headerHeight + count * (NewsPostFeedbackRowItem.choiceHeight + NewsPostFeedbackRowItem.spacing)
    }

    override var height: CGFloat {
        let insets = NewsPostRowItem.blockInsets
        return insets.top + cardHeight + insets.bottom
    }

    var isDone: Bool {
        if case .done = phase {
            return true
        }
        return false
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
        let choices: [Value] = NewsPostFeedbackRowItem.choices.enumerated().map { index, choice in
            switch choice {
            case .hideChannel:
                return .record(["id": .string("hideChannel"), "title": .string(choiceTitles[index]), "avatar": .string(avatar), "icon": .null])
            case .fewerLikeThis:
                return .record(["id": .string("fewerLikeThis"), "title": .string(choiceTitles[index]), "avatar": .null, "icon": .string("icon.newsFeedbackDislike")])
            }
        }
        return .record([
            "key": .int(key),
            "kind": .string("feedback"),
            "phase": .string(isDone ? "done" : "asking"),
            "title": .string(title),
            "undo": .string(L.chat.undoManagerUndo),
            "choices": .list(choices),
            "confirmation": .string(confirmation),
            "fading": .bool(fading),
            "appearAt": .double(appearTime ?? 0),
            "doneAt": .double(times.done),
            "fadeAt": .double(times.fade),
            "motion": NewsFeedbackMotion.record,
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

enum NewsFeedbackMotion {
    struct Track {
        let progress: [Double]
        let times: [Double]
        let duration: Double

        init(response: Double, bounce: Double) {
            let stiffness = pow(2 * Double.pi / response, 2)
            let damping = 4 * Double.pi * (1 - bounce) / response
            let animation = CASpringAnimation()
            animation.mass = 1
            animation.stiffness = CGFloat(stiffness)
            animation.damping = CGFloat(damping)
            let duration = Double(animation.settlingDuration)
            let omega = stiffness.squareRoot()
            let zeta = damping / (2 * omega)
            let steps = min(63, max(1, Int((duration * 60).rounded())))
            var progress: [Double] = []
            var times: [Double] = []
            for i in 0 ... steps {
                let t = duration * Double(i) / Double(steps)
                let rest: Double
                if zeta < 1 {
                    let damped = omega * (1 - zeta * zeta).squareRoot()
                    rest = exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
                } else {
                    rest = exp(-omega * t) * (1 + omega * t)
                }
                progress.append(i == steps ? 1 : 1 - rest)
                times.append(Double(i) / Double(steps))
            }
            self.progress = progress
            self.times = times
            self.duration = duration
        }

        func track(_ tracks: [String: (Double, Double)]) -> Value {
            var record: [String: Value] = ["times": .list(times.map(Value.double)), "duration": .double(duration)]
            for (name, range) in tracks {
                record[name] = .list(progress.map { .double(range.0 + (range.1 - range.0) * $0) })
            }
            return .record(record)
        }
    }

    static let record: Value = {
        let appear = Track(response: 0.5, bounce: 0.3)
        let swap = Track(response: 0.4, bounce: 0)
        let pop = Track(response: 0.5, bounce: 0.35)
        return .record([
            "appear": appear.track(["opacity": (0, 1), "scale": (0.94, 1)]),
            "out": swap.track(["opacity": (1, 0)]),
            "in": swap.track(["opacity": (0, 1), "scale": (0.92, 1)]),
            "pop": pop.track(["scale": (0.7, 1)]),
            "appearDelay": .double(NewsFeedbackTiming.appearDelay),
            "fade": .double(NewsFeedbackTiming.fadeOut),
        ])
    }()
}
