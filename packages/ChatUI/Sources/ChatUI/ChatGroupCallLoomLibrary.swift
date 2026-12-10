import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

final class FakeAudioLevelGenerator {
    private var isFirstTime: Bool = true
    private var nextTarget: Float = 0.0
    private var nextTargetProgress: Float = 0.0
    private var nextTargetProgressNorm: Float = 1.0

    func get() -> Float {
        let wasFirstTime = self.isFirstTime
        self.isFirstTime = false

        self.nextTargetProgress *= 0.82
        if self.nextTargetProgress <= 0.01 {
            if Int.random(in: 0 ... 4) <= 1 && !wasFirstTime {
                self.nextTarget = 0.0
                self.nextTargetProgressNorm = Float.random(in: 0.1 ..< 0.3)
            } else {
                self.nextTarget = Float.random(in: 0.0 ..< 20.0)
                self.nextTargetProgressNorm = Float.random(in: 0.2 ..< 0.7)
            }
            self.nextTargetProgress = self.nextTargetProgressNorm
            return self.nextTarget
        } else {
            let value = self.nextTarget * max(0.0, self.nextTargetProgress / self.nextTargetProgressNorm)
            return value
        }
    }
}

final class FakeAudioLevels {
    private var generators: [PeerId: FakeAudioLevelGenerator] = [:]
    private var timer: SwiftSignalKit.Timer?
    private let apply: ([PeerId: Float]) -> Void

    init(apply: @escaping ([PeerId: Float]) -> Void) {
        self.apply = apply
    }

    func update(speakers: Set<PeerId>) {
        for peerId in speakers where generators[peerId] == nil {
            generators[peerId] = FakeAudioLevelGenerator()
        }
        for peerId in Array(generators.keys) where !speakers.contains(peerId) {
            generators.removeValue(forKey: peerId)
        }
        if generators.isEmpty {
            timer?.invalidate()
            timer = nil
            sample()
        } else if timer == nil {
            let timer = SwiftSignalKit.Timer(timeout: 1.0 / 30.0, repeat: true, completion: { [weak self] in
                self?.sample()
            }, queue: .mainQueue())
            self.timer = timer
            timer.start()
        }
    }

    private func sample() {
        var levels: [PeerId: Float] = [:]
        for (peerId, generator) in generators {
            levels[peerId] = generator.get()
        }
        apply(levels)
    }

    deinit {
        timer?.invalidate()
    }
}

enum ChatGroupCallLoomAvatars {
    static let renderSize = 38
    static let inset = 6

    struct Level: Equatable {
        var level: Double
        var scale: Double
        var speaking: Bool

        static let silent = Level(level: 0, scale: 1, speaking: false)

        init(level: Double, scale: Double, speaking: Bool) {
            self.level = level
            self.scale = scale
            self.speaking = speaking
        }

        init(_ value: Float) {
            let raw = Double(value)
            let level: Double = min(0.3, max(0, raw * 2))
            self.level = (level * 100).rounded() / 100
            let clamped: Double = min(1, max(0, raw))
            let scaled: Double = 1.03 + clamped * 0.07
            self.scale = value > 0 ? (scaled * 1000).rounded() / 1000 : 1
            self.speaking = value > 0
        }
    }
}

final class ChatGroupCallTextMetrics {
    private var cached: (arguments: [Value], theme: ObjectIdentifier, metrics: Value)?

    func measure(_ arguments: [Value]) -> Value {
        guard arguments.count == 7,
              let title = arguments[0].asString,
              let join = arguments[1].asString,
              let members = arguments[2].asString,
              let count = arguments[3].asString,
              let timer = arguments[4].asString,
              let titleWidth = arguments[5].asFiniteDouble,
              let membersWidth = arguments[6].asFiniteDouble else { return .null }
        let currentTheme = theme
        let themeId = ObjectIdentifier(currentTheme)
        if let cached, cached.arguments == arguments, cached.theme == themeId {
            return cached.metrics
        }

        let titleLayout = TextViewLayout(.initialize(string: title, color: currentTheme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        titleLayout.measure(width: titleWidth)
        let joinLayout = TextViewLayout(.initialize(string: join, color: currentTheme.colors.underSelectedColor, font: .medium(.text)), maximumNumberOfLines: 1)
        joinLayout.measure(width: .greatestFiniteMagnitude)
        let membersLayout = DynamicCounterTextView.make(for: members, count: count, font: .normal(.short), textColor: currentTheme.colors.grayText, width: membersWidth)
        let timerLayout = timer.isEmpty ? nil : DynamicCounterTextView.make(for: timer, count: timer, font: .avatar(13), textColor: .white, width: .greatestFiniteMagnitude)

        let metrics: Value = .record([
            "titleHeight": .double(Double(titleLayout.layoutSize.height)),
            "joinWidth": .double(Double(joinLayout.layoutSize.width)),
            "joinHeight": .double(Double(joinLayout.layoutSize.height)),
            "members": .list(Self.segments(membersLayout)),
            "timerSegments": .list(timerLayout.map(Self.segments) ?? []),
            "timerWidth": .double(Double(timerLayout?.size.width ?? 0)),
            "timerHeight": .double(Double(timerLayout?.size.height ?? 0)),
        ])
        cached = (arguments, themeId, metrics)
        return metrics
    }

    private static func segments(_ value: DynamicCounterTextView.Value) -> [Value] {
        value.values.map { layout, _ in
            let string = layout.attributedString.string
            let width = string == " " ? 4 : layout.layoutSize.width
            return .record(["text": .string(string), "digit": .bool(Int(string) != nil), "w": .double(Double(width))])
        }
    }
}

final class ChatGroupCallLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.groupcall" }
    override class var childControlIds: Set<String> { ["open", "join", "timer"] }

    private var order: [PeerId] = []
    private var pendingAnimated = false
    private var tick: SwiftSignalKit.Timer?
    private var timerTickAnimation: Bool?
    private var remainingSeconds: Int?
    private var previousRemainingSeconds: Int?
    private var membersMeasurementWidth: CGFloat?
    private var lastCount: Int?
    private var countChange: (before: Int, after: Int)?
    private var avatarLevels: [PeerId: ChatGroupCallLoomAvatars.Level] = [:]
    private var blobs: Set<PeerId> = []
    private var dimmed = false
    private var base: (width: CGFloat, fields: [String: Value])?
    private lazy var levels = FakeAudioLevels(apply: { [weak self] levels in
        self?.apply(levels)
    })

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        return LoomPeerAvatars(account: chatInteraction.interactionContext.account, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, placeholderFont: { size in .avatar(size.height / 3 + 3) })
    }

    private static func peers(_ state: ChatHeaderState) -> [Peer] {
        guard let participants = state.voiceChat?.data?.topParticipants else { return [] }
        return participants.compactMap { $0.peer?._asPeer() }
    }

    private static func avatarRecords(_ peers: [Peer], levels: [PeerId: ChatGroupCallLoomAvatars.Level], blobs: Set<PeerId>) -> [Value] {
        let size = ChatGroupCallLoomAvatars.renderSize
        let inset = ChatGroupCallLoomAvatars.inset
        return peers.map { peer in
            let level = levels[peer.id] ?? .silent
            return .record([
                "key": .string(String(peer.id.toInt64())),
                "image": .string(LoomPeerAvatars.contentName(peer.id, size: size, inset: inset, clipped: false)),
                "clip": .string(LoomPeerAvatars.contentName(peer.id, size: size, inset: inset, clipped: true)),
                "level": .double(level.level),
                "speaking": .bool(level.speaking),
                "blob": .bool(blobs.contains(peer.id)),
                "scale": .double(level.scale),
            ])
        }
    }

    private static func remainingSeconds(until scheduled: Int32) -> Int {
        Int(scheduled - Int32(Date().timeIntervalSince1970))
    }

    private static func fields(_ state: ChatHeaderState, width: CGFloat, membersMeasurementWidth: CGFloat? = nil, remainingSeconds: Int? = nil, previousRemainingSeconds: Int? = nil, countChange: (before: Int, after: Int)? = nil) -> [String: Value]? {
        guard let call = state.voiceChat else { return nil }
        let scheduledAt = call.activeCall.scheduleTimestamp
        let participantCount = call.data?.participantCount
        var scheduledDate: String?
        var countdown: Int?
        if let scheduledAt, (participantCount ?? 0) == 0 {
            scheduledDate = stringForMediumDate(timestamp: scheduledAt)
            countdown = remainingSeconds ?? Self.remainingSeconds(until: scheduledAt)
        }
        return [
            "scheduledAt": scheduledAt.map { .int(Int($0)) } ?? .null,
            "scheduledDate": scheduledDate.map(Value.string) ?? .null,
            "participantCount": participantCount.map(Value.int) ?? .null,
            "isLive": .bool(call.isLive),
            "hasLocalCall": .bool(call.data?.groupCall != nil),
            "remainingSeconds": countdown.map(Value.int) ?? .null,
            "previousRemainingSeconds": previousRemainingSeconds.map(Value.int) ?? .null,
            "countBeforeChange": countChange.map { .int($0.before) } ?? .null,
            "countAfterChange": countChange.map { .int($0.after) } ?? .null,
            "layoutWidth": .double(Double(width)),
            "membersMeasurementWidth": .double(Double(membersMeasurementWidth ?? width)),
            "textBackingScale": .double(Double(System.backingScale)),
        ]
    }

    private static func record(_ fields: [String: Value], state: ChatHeaderState, levels: [PeerId: ChatGroupCallLoomAvatars.Level] = [:], blobs: Set<PeerId> = [], dim: Bool = false, timerTickAnimation: Bool? = nil) -> Value {
        var fields = fields
        fields["avatars"] = .list(avatarRecords(peers(state), levels: levels, blobs: blobs))
        fields["backingScale"] = .double(Double(System.backingScale))
        fields["loom"] = .bool(true)
        fields["dim"] = .bool(dim)
        fields["timerTickAnimation"] = timerTickAnimation.map(Value.bool) ?? .null
        return .record(fields)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        guard let fields = fields(state, width: 380) else { return .null }
        return record(fields, state: state)
    }

    private func updateCountdown(_ scheduled: Int32, animated: Bool) {
        previousRemainingSeconds = animated ? remainingSeconds : nil
        remainingSeconds = Self.remainingSeconds(until: scheduled)
    }

    private func scheduleTick(_ scheduled: Int32, animatesPlacement: Bool) {
        let tick = SwiftSignalKit.Timer(timeout: 0.5, repeat: false, completion: { [weak self] timer in
            guard let self, self.tick === timer else { return }
            self.base = nil
            self.updateCountdown(scheduled, animated: true)
            self.timerTickAnimation = animatesPlacement
            self.push(self.currentRecord(width: self.frame.width))
            if self.tick === timer {
                self.scheduleTick(scheduled, animatesPlacement: animatesPlacement)
            }
        }, queue: .mainQueue())
        self.tick = tick
        tick.start()
    }

    private func currentRecord(width: CGFloat) -> Value {
        let fields: [String: Value]
        if let base, base.width == width {
            fields = base.fields
        } else if let built = Self.fields(headerState, width: width, membersMeasurementWidth: membersMeasurementWidth, remainingSeconds: remainingSeconds, previousRemainingSeconds: previousRemainingSeconds, countChange: countChange) {
            fields = built
            base = (width, built)
        } else {
            return .null
        }
        return ChatGroupCallLoomView.record(fields, state: headerState, levels: avatarLevels, blobs: blobs, dim: dimmed, timerTickAnimation: timerTickAnimation)
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        pendingAnimated = animated
        base = nil
        super.update(with: state, animated: animated)
        pendingAnimated = false
        push(currentRecord(width: frame.width))
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        return currentRecord(width: size.width)
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        currentRecord(width: frame.width)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        timerTickAnimation = nil
        super.updateLayout(size: size, transition: transition)
    }

    override func layout() {
        timerTickAnimation = nil
        super.layout()
    }

    override func prepare(_ state: ChatHeaderState) {
        timerTickAnimation = nil
        membersMeasurementWidth = frame.width
        let count = state.voiceChat?.data?.participantCount
        if let count, let lastCount, count != lastCount {
            countChange = (lastCount, count)
        }
        lastCount = count
        base = nil
        let peers = ChatGroupCallLoomView.peers(state)
        let ids = peers.map { $0.id }
        (images as? LoomPeerAvatars)?.update(peers)
        blobs = blobs.filter { ids.contains($0) }
        avatarLevels = avatarLevels.filter { ids.contains($0.key) }
        order = ids
        tick?.invalidate()
        tick = nil
        if let scheduled = state.voiceChat?.activeCall.scheduleTimestamp, (count ?? 0) == 0 {
            updateCountdown(scheduled, animated: pendingAnimated)
            scheduleTick(scheduled, animatesPlacement: pendingAnimated)
        } else {
            remainingSeconds = nil
            previousRemainingSeconds = nil
        }
        if let data = state.voiceChat?.data, data.groupCall == nil {
            levels.update(speakers: data.activeSpeakers)
        }
    }

    private func apply(_ levels: [PeerId: Float]) {
        var updated: [PeerId: ChatGroupCallLoomAvatars.Level] = [:]
        var blobs = self.blobs
        for peerId in order {
            let value = levels[peerId] ?? 0
            let level = ChatGroupCallLoomAvatars.Level(value)
            if level != .silent {
                updated[peerId] = level
            }
            if value > 0 {
                blobs.insert(peerId)
            }
        }
        guard updated != avatarLevels || blobs != self.blobs else { return }
        avatarLevels = updated
        self.blobs = blobs
        push(currentRecord(width: frame.width))
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard action == .joinGroupCall, let data = headerState.voiceChat else { return }
        chatInteraction.joinGroupCall(data.activeCall, data.joinHash)
    }

    override func childPressDidChange(_ id: String, pressed: Bool) {
        guard id == "open" else { return }
        guard dimmed != pressed else { return }
        dimmed = pressed
        push(currentRecord(width: frame.width))
    }

    deinit {
        tick?.invalidate()
    }
}
