import Foundation
import InputDataUI
import LoomCore
import Postbox

enum NewsPostFeedbackChoice: String {
    case hideChannel
    case fewerLikeThis

    var hidesChannel: Bool {
        self == .hideChannel
    }
}

enum NewsPostFeedbackPhase: Equatable {
    case asking
    case done(NewsPostFeedbackChoice)

    var choice: NewsPostFeedbackChoice? {
        guard case let .done(choice) = self else { return nil }
        return choice
    }
}

struct NewsPostFeedbackState: Equatable {
    enum Command: String {
        case like, unlike, notInterested, showPanel, beginUndo, finishUndo, choose
        case beginLingeringFade, finishLingeringFade, beginPanelLeave, finishPanelLeave
    }

    fileprivate static let document = try? LoomScreenSource.bundled(id: "news.feed.feedback", bundle: .module).bundledDocument()
    private var rows: [String: LoomRecord] = [:]
    private var hiddenChannels = Set<PeerId>()
    private var likedPosts = NewsLikedPostsStore.load()

    mutating func apply(_ command: Command, post: String, channel: PeerId? = nil, choice: NewsPostFeedbackChoice? = nil,
                        others: [String] = []) -> Bool {
        guard let document = Self.document else {
            assertionFailure("Missing News feedback policy")
            return false
        }
        var input = rows[post] ?? LoomRecord()
        input["liked"] = .bool(likedPosts.contains(post))
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.handle("transition", [.string(command.rawValue), .record(input), choice.map { .string($0.rawValue) } ?? .null,
                                      .bool(channel.map { hiddenChannels.contains($0) } ?? false), .list(others.map(Value.string))])
        guard case let .record(result) = runtime.value(of: "result"), case var .record(row) = result["row"] else { return false }
        let liked = row["liked"]?.isTruthy == true
        row["liked"] = nil
        let rowState = LoomRecord(pairs: row.filter { !$0.1.isNull && $0.1 != .bool(false) })
        rows[post] = rowState.isEmpty ? nil : rowState
        if liked != likedPosts.contains(post) {
            if liked { likedPosts.insert(post) } else { likedPosts.remove(post) }
            NewsLikedPostsStore.save(likedPosts)
        }
        if result["hideChannel"]?.isTruthy == true, let channel { hiddenChannels.insert(channel) }
        for id in result["linger"]?.asList?.compactMap(\.asString) ?? [] {
            rows[id, default: LoomRecord()]["lingering"] = .bool(true)
        }
        return true
    }

    func presentationFacts(post: String, channel: PeerId, panelTime: Double?, appearTime: Double?, morphRestored: Bool) -> [String: Value] {
        var facts = Dictionary(uniqueKeysWithValues: (rows[post] ?? LoomRecord()).map { ($0.key, $0.value) })
        facts["hiddenChannel"] = .bool(hiddenChannels.contains(channel))
        facts["liked"] = .bool(likedPosts.contains(post))
        facts["morphRestored"] = .bool(morphRestored)
        facts["panelTime"] = panelTime.map(Value.double) ?? .null
        facts["appearTime"] = appearTime.map(Value.double) ?? .null
        return facts
    }

    func others(of post: String, channel: PeerId, in posts: [(post: String, channel: PeerId)], visible: Set<String>) -> [String] {
        let records: [Value] = posts.map { item in
            var facts = presentationFacts(post: item.post, channel: item.channel, panelTime: nil, appearTime: nil, morphRestored: false)
            facts["id"] = .string(item.post)
            facts["channel"] = .int(Int(item.channel.toInt64()))
            facts["visible"] = .bool(visible.contains(item.post))
            return .record(facts)
        }
        return NewsFeedRowsPresentation.related(records, post: post, channel: channel)
    }
}

final class NewsFeedInteractionDriver: LoomRuntimeDelegate {
    private let runtime: LoomRuntime
    private weak var model: NewsFeedModel?

    init?(model: NewsFeedModel) {
        guard let document = NewsPostFeedbackState.document else { return nil }
        self.model = model
        runtime = LoomRuntime(document: document, trust: .app)
        runtime.delegate = self
    }

    func reveal(_ post: String, instant: Bool) {
        runtime.handle("revealFeedback", [.string(post), .bool(instant)])
    }

    func restore(_ post: String, channel: PeerId, appears: Bool, instant: Bool) {
        runtime.handle("restoreFeedback", [.string(post), .int(Int(channel.toInt64())), .bool(appears), .bool(instant)])
    }

    func leave(_ post: String, others: [String]) {
        runtime.handle("leaveFeedback", [.string(post), .list(others.map(Value.string))])
    }

    func reloadStarted() {
        runtime.handle("reloadStarted")
    }

    func toggleInterest(_ id: Int32, categories: [Int32], selected: Set<Int32>) {
        runtime.handle("interestToggled", [.int(Int(id)), .list(categories.map { .int(Int($0)) }),
                                            .list(selected.map { .int(Int($0)) })])
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        guard let model else { return }
        switch name {
        case "applyFeedback":
            guard args.count == 4, let command = args[0].asString.flatMap(NewsPostFeedbackState.Command.init(rawValue:)),
                  let post = args[1].asString else { return }
            if model.applyScheduledFeedback(command, post: post, channel: args[2].asInt.map { PeerId(Int64($0)) }, appears: args[3].isTruthy) {
                runtime.handle("feedbackApplied", [args[0], args[1]])
            }
        case "reloadTimedOut":
            model.setReloading(nil)
        case "changeInterests":
            guard let values = args.first?.asList else { return }
            let ordered = values.compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
            model.updateState { $0.pendingInterests = ordered; $0.interestsTouched = true }
        case "saveInterests":
            model.saveInterests()
        default:
            break
        }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
}

enum NewsFeedbackTiming {
    static let appearDelay: Double = 0.08
    static let appearWindow: Double = 0.3

    static func pruned(_ times: [String: Double], now: Double) -> [String: Double] {
        return times.filter { now - $0.value < appearWindow }
    }
}

enum NewsLikedPostsStore {
    private static let key = "NewsLikedPosts"
    private static let limit = 500

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ posts: Set<String>) {
        UserDefaults.standard.set(Array(posts.sorted().suffix(limit)), forKey: key)
    }
}

enum NewsPostVote: Equatable {
    case like
    case dislike
}

struct NewsPostVoteRequest: Equatable {
    let messageId: MessageId
    let vote: NewsPostVote
}

struct NewsPostVoteQueue {
    private var pending: [NewsPostVoteRequest] = []
    private var isSending = false

    mutating func cast(_ vote: NewsPostVote, messageId: MessageId) -> NewsPostVoteRequest? {
        pending.append(NewsPostVoteRequest(messageId: messageId, vote: vote))
        if isSending {
            return nil
        }
        return takeNext()
    }

    mutating func finished() -> NewsPostVoteRequest? {
        isSending = false
        return takeNext()
    }

    private mutating func takeNext() -> NewsPostVoteRequest? {
        guard !pending.isEmpty else {
            return nil
        }
        isSending = true
        return pending.removeFirst()
    }
}
