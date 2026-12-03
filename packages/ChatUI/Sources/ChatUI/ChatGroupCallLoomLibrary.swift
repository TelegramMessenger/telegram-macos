import AvatarUI
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import Strings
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

final class ChatGroupCallLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.groupcall" }
    override class var childControlIds: Set<String> { ["open", "join", "timer"] }

    static let avatarPrefix = "groupcall:"
    static let avatarSize = NSMakeSize(38, 38)

    private enum TimerPlacement {
        case layout
        case tick(animated: Bool)

        var trailingInset: CGFloat {
            if case .tick = self { return 23 }
            return 10
        }

        var animates: Bool {
            if case let .tick(animated) = self { return animated }
            return false
        }
    }

    private var order: [PeerId] = []
    private var pendingAnimated = false
    private var tick: SwiftSignalKit.Timer?
    private var timerPlacement = TimerPlacement.layout
    private var countdownText: String?
    private var countdownGlyphTransition = ""
    private var membersMeasurementWidth: CGFloat?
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

    static func peers(_ state: ChatHeaderState) -> [Peer] {
        guard let participants = state.voiceChat?.data?.topParticipants else { return [] }
        return participants.compactMap { $0.peer?._asPeer() }
    }

    static func name(_ peerId: PeerId) -> String {
        avatarPrefix + String(peerId.toInt64())
    }

    static func avatarsX(count: Int, width: CGFloat) -> CGFloat {
        if count == 3 || count == 0 {
            return round((width - (25 * 3 + 10)) / 2)
        }
        let size = CGFloat(count) * 30 - CGFloat(count - 1) * 3
        return floorToScreenPixels(System.backingScale, (width - size) / 2)
    }

    static func scheduleText(_ scheduled: Int32) -> String {
        timerText(Int(scheduled - Int32(Date().timeIntervalSince1970)))
    }

    static func segments(_ value: DynamicCounterTextView.Value) -> [Value] {
        value.values.map { layout, _ in
            let string = layout.attributedString.string
            let width = string == " " ? 4 : layout.layoutSize.width
            return .record(["text": .string(string), "digit": .bool(Int(string) != nil), "w": .double(Double(width))])
        }
    }

    static func gradientAxis(_ size: NSSize) -> Value {
        let w2 = size.width * size.width, h2 = size.height * size.height
        let k = (w2 + h2) / max(1, w2 * w2 + h2 * h2)
        return .list([.double(Double(w2 * k)), .double(Double(h2 * k))])
    }

    static func avatarRecords(_ peers: [Peer], width: CGFloat, loom: Bool, levels: [PeerId: ChatGroupCallLoomAvatars.Level], blobs: Set<PeerId>) -> [Value] {
        let x = avatarsX(count: max(peers.count, 1), width: width)
        let size = ChatGroupCallLoomAvatars.renderSize
        let inset = ChatGroupCallLoomAvatars.inset
        return peers.enumerated().reversed().map { index, peer in
            let level = levels[peer.id] ?? .silent
            return .record(LoomRecord([
                "key": .string(String(peer.id.toInt64())),
                "name": .string(name(peer.id)),
                "loom": .bool(loom),
                "image": .string(LoomPeerAvatars.contentName(peer.id, size: size, inset: inset, clipped: false)),
                "clip": .string(LoomPeerAvatars.contentName(peer.id, size: size, inset: inset, clipped: true)),
                "clipped": .bool(index != 0),
                "x": .double(Double(x + CGFloat(index) * (avatarSize.width - 14))),
                "level": .double(level.level),
                "speaking": .bool(level.speaking),
                "blob": .bool(blobs.contains(peer.id)),
                "scale": .double(level.scale),
            ]))
        }
    }

    private static func fields(_ state: ChatHeaderState, width: CGFloat, rollUp: Bool, membersMeasurementWidth: CGFloat? = nil, countdownText: String? = nil, countdownGlyphTransition: String = "") -> [String: Value]? {
        guard let data = state.voiceChat else { return nil }
        let participantsCount = data.data?.participantCount ?? 0
        let members: String
        let count: String
        var timer = ""
        var timerSize = NSSize.zero
        var timerSegments: [Value] = []
        if let scheduled = data.activeCall.scheduleTimestamp, participantsCount == 0 {
            members = L.chat.groupCallScheduledStatus(stringForMediumDate(timestamp: scheduled))
            count = ""
            timer = countdownText ?? scheduleText(scheduled)
            let layout = DynamicCounterTextView.make(for: timer, count: timer, font: .avatar(13), textColor: .white, width: .greatestFiniteMagnitude)
            timerSize = layout.size
            timerSegments = segments(layout)
        } else {
            count = "\(Int(participantsCount).formattedWithSeparator)"
            members = L.chat.groupCallMembers(participantsCount).replacingOccurrences(of: "\(participantsCount)", with: count)
        }
        var title = data.activeCall.scheduleTimestamp != nil ? L.chat.groupCallScheduledTitle : L.chat.groupCallTitle
        if data.activeCall.scheduleTimestamp == nil, data.isLive {
            title = L.chat.groupCallLiveTitle
        }
        let titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        titleLayout.measure(width: max(0, width - 100))
        let joinLayout = TextViewLayout(.initialize(string: L.chat.groupCallJoin, color: theme.colors.underSelectedColor, font: .medium(.text)), maximumNumberOfLines: 1)
        joinLayout.measure(width: .greatestFiniteMagnitude)
        let joinSize = NSSize(width: joinLayout.layoutSize.width + 14, height: joinLayout.layoutSize.height + 8)
        let timerWidth = timerSize.width + 10
        let membersLayout = DynamicCounterTextView.make(for: members, count: count, font: .normal(.short), textColor: theme.colors.grayText, width: max(0, (membersMeasurementWidth ?? width) / 2))
        return [
            "title": .string(title),
            "titleY": .double(Double(20 - titleLayout.layoutSize.height)),
            "members": .list(segments(membersLayout)),
            "membersLabel": .string(members),
            "rollUp": .bool(rollUp),
            "membersY": .double(20),
            "joinShown": .bool(timer.isEmpty),
            "joinActive": .bool(data.data?.groupCall == nil),
            "join": .string(L.chat.groupCallJoin),
            "joinWidth": .double(Double(joinSize.width)),
            "joinHeight": .double(Double(joinSize.height)),
            "joinY": .double(Double(ChatHeaderLoomPanels.centerY(joinSize.height, in: 40))),
            "timer": .string(timer),
            "timerSegments": .list(timerSegments),
            "timerGlyphTransition": .string(countdownGlyphTransition),
            "timerAxis": gradientAxis(NSSize(width: timerWidth, height: 24)),
            "timerWidth": .double(Double(timerWidth)),
            "timerTextY": .double(Double(round((24 - timerSize.height) / 2))),
        ]
    }

    static func record(_ state: ChatHeaderState, width: CGFloat, rollUp: Bool = true, loom: Bool = true, levels: [PeerId: ChatGroupCallLoomAvatars.Level] = [:], blobs: Set<PeerId> = [], dim: Bool = false) -> Value {
        guard let fields = fields(state, width: width, rollUp: rollUp) else { return .null }
        return record(fields, state: state, width: width, loom: loom, levels: levels, blobs: blobs, dim: dim, timerPlacement: .layout)
    }

    private static func record(_ fields: [String: Value], state: ChatHeaderState, width: CGFloat, loom: Bool, levels: [PeerId: ChatGroupCallLoomAvatars.Level], blobs: Set<PeerId>, dim: Bool, timerPlacement: TimerPlacement) -> Value {
        var fields = fields
        fields["avatars"] = .list(avatarRecords(peers(state), width: width, loom: loom, levels: levels, blobs: blobs))
        fields["avatarsShown"] = .bool(width >= 300)
        fields["dim"] = .bool(dim)
        fields["timerX"] = .double(Double(width - timerPlacement.trailingInset) - (fields["timerWidth"]?.asDouble ?? 0))
        fields["animateTimer"] = .bool(timerPlacement.animates)
        return .record(LoomRecord(fields))
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        record(state, width: 380)
    }

    private var lastCount: Int?
    private var rollUp = true

    private static func countdownMagnitude(_ text: String) -> Int {
        Int(text.compactMap { Int(String($0)).map(String.init) }.joined()) ?? 0
    }

    private func updateCountdownText(_ scheduled: Int32, animated: Bool) {
        let text = Self.scheduleText(scheduled)
        if let countdownText, animated, text != countdownText {
            countdownGlyphTransition = Self.countdownMagnitude(text) < Self.countdownMagnitude(countdownText) ? "pushUp" : "push"
        } else {
            countdownGlyphTransition = ""
        }
        countdownText = text
    }

    private func scheduleTick(_ scheduled: Int32, animatesPlacement: Bool) {
        let tick = SwiftSignalKit.Timer(timeout: 0.5, repeat: false, completion: { [weak self] timer in
            guard let self, self.tick === timer else { return }
            self.base = nil
            self.updateCountdownText(scheduled, animated: true)
            self.timerPlacement = .tick(animated: animatesPlacement)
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
        } else if let built = Self.fields(headerState, width: width, rollUp: rollUp, membersMeasurementWidth: membersMeasurementWidth, countdownText: countdownText, countdownGlyphTransition: countdownGlyphTransition) {
            fields = built
            base = (width, built)
        } else {
            return .null
        }
        return ChatGroupCallLoomView.record(fields, state: headerState, width: width, loom: true, levels: avatarLevels, blobs: blobs, dim: dimmed, timerPlacement: timerPlacement)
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
        timerPlacement = .layout
        super.updateLayout(size: size, transition: transition)
    }

    override func layout() {
        timerPlacement = .layout
        super.layout()
    }

    override func prepare(_ state: ChatHeaderState) {
        timerPlacement = .layout
        membersMeasurementWidth = frame.width
        let count = state.voiceChat?.data?.participantCount
        if let count, let lastCount, count != lastCount {
            rollUp = count > lastCount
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
            updateCountdownText(scheduled, animated: pendingAnimated)
            scheduleTick(scheduled, animatesPlacement: pendingAnimated)
        } else {
            countdownText = nil
            countdownGlyphTransition = ""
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
