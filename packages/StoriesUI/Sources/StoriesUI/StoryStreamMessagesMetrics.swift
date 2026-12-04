import Foundation
import CoreGraphics

struct StoryStreamBubbleMetrics {
    struct Input {
        var body: CGSize
        var bodyLineCount: Int
        var name: CGSize
        var isAdmin: Bool
        var live: CGSize?
        var adminText: CGSize?
        var amount: CGSize?
        var badge: CGSize?
        var position: CGSize?
    }

    static let avatarSide: CGFloat = 22
    static let nameX: CGFloat = avatarSide + 10
    static let bubbleInsetX: CGFloat = 10
    static let bubbleInsetY: CGFloat = 3

    let rowHeight: CGFloat
    let bubble: CGSize
    let avatar: CGPoint
    let name: CGPoint
    let body: CGPoint
    let live: CGPoint?
    let adminText: CGPoint?
    let amount: CGPoint?
    let badge: CGPoint?
    let position: CGPoint?

    init(_ input: Input) {
        var rowHeight = max(32, 10 + input.body.height)
        if input.isAdmin {
            rowHeight += input.name.height
        }
        let bubbleHeight = rowHeight - Self.bubbleInsetY * 2

        var sub: CGFloat = 0
        if let live = input.live {
            sub += live.width + 2
        }
        if let adminText = input.adminText {
            sub += adminText.width + 8
        }
        let content = max(sub + input.name.width, input.body.width)
        var bubbleWidth = 2 + Self.avatarSide + 8 + content + 8
        if let amount = input.amount {
            bubbleWidth += amount.width
        }
        if let badge = input.badge {
            bubbleWidth += badge.width + 2
        }

        let nameX = Self.nameX
        let avatar: CGPoint
        let name: CGPoint
        let body: CGPoint
        var live: CGPoint?
        var adminText: CGPoint?
        if input.isAdmin {
            avatar = CGPoint(x: 2, y: 2)
            name = CGPoint(x: nameX, y: 4)
            body = CGPoint(x: nameX, y: name.y + input.name.height + 4)
            if input.live != nil {
                live = CGPoint(x: name.x + input.name.width + 2, y: name.y + 2)
            }
            if let size = input.adminText {
                adminText = CGPoint(x: bubbleWidth - size.width - 6, y: name.y + 2)
            }
        } else {
            let bodyY = ((bubbleHeight - input.body.height) / 2).rounded()
            body = CGPoint(x: nameX, y: bodyY)
            avatar = CGPoint(x: 2, y: rowHeight == 32 ? 2 : bodyY)
            name = CGPoint(x: nameX, y: bodyY)
        }

        var amountPoint: CGPoint?
        if let amount = input.amount {
            amountPoint = CGPoint(x: name.x + input.name.width + 4, y: ((bubbleHeight - amount.height) / 2).rounded())
        }
        var badgePoint: CGPoint?
        if let badge = input.badge {
            badgePoint = CGPoint(x: bubbleWidth - badge.width - 8, y: bubbleHeight - badge.height - 3)
        }
        var positionPoint: CGPoint?
        if input.position != nil {
            positionPoint = CGPoint(x: nameX - 3, y: input.bodyLineCount == 1 ? 4 : 1)
        }

        self.rowHeight = rowHeight
        self.bubble = CGSize(width: bubbleWidth, height: bubbleHeight)
        self.avatar = avatar
        self.name = name
        self.body = body
        self.live = live
        self.adminText = adminText
        self.amount = amountPoint
        self.badge = badgePoint
        self.position = positionPoint
    }
}

struct StoryStreamFixedMetrics {
    static let height: CGFloat = 30
    static let avatarSide: CGFloat = 22

    let rowWidth: CGFloat
    let containerWidth: CGFloat
    let avatar: CGPoint
    let name: CGPoint

    init(name: CGSize) {
        rowWidth = 26 + 2 + 8 + name.width + 5 + 10 + 5
        containerWidth = 2 + Self.avatarSide + 8 + name.width + 10
        avatar = CGPoint(x: 2, y: ((Self.height - Self.avatarSide) / 2).rounded())
        self.name = CGPoint(x: 2 + Self.avatarSide + 8, y: ((Self.height - name.height) / 2).rounded())
    }

    static func progress(date: Int32, lifetime: Int32, now: Int32) -> (value: Double, remaining: Double) {
        let remaining = Int(date) + Int(lifetime) - Int(now)
        let value = remaining <= 0 ? 0 : min(1, Double(remaining) / Double(lifetime))
        return (value, Double(max(0, remaining)))
    }
}

struct StoryStreamReactionFlight {
    static let columnWidth: CGFloat = 100
    static let margin: CGFloat = 24
    static let samples = 48
    static let durationRange: ClosedRange<Double> = 5 ... 8
    static let opacityKeys: [(time: Double, value: Double)] = [(0, 0.5), (0.15, 1), (0.7, 0.8), (1, 0)]
    static let scaleKeys: [(time: Double, value: Double)] = [(0, 0.9), (0.25, 1.05), (1, 1)]

    let originX: CGFloat
    let originY: CGFloat
    let times: [Double]
    let dx: [Double]
    let dy: [Double]
    let opacity: [Double]
    let scale: [Double]
    let duration: Double

    private static func interpolate(_ keys: [(time: Double, value: Double)], at time: Double) -> Double {
        guard let last = keys.last else {
            return 0
        }
        if time >= last.time {
            return last.value
        }
        for index in 1 ..< keys.count where time <= keys[index].time {
            let from = keys[index - 1]
            let to = keys[index]
            let span = to.time - from.time
            return span <= 0 ? to.value : from.value + (to.value - from.value) * (time - from.time) / span
        }
        return keys[0].value
    }

    init<Generator: RandomNumberGenerator>(chip: CGSize, height: CGFloat, using generator: inout Generator) {
        let width = Self.columnWidth
        let margin = Self.margin
        let startX = CGFloat.random(in: margin ... (width - margin), using: &generator)
        let duration = Double.random(in: Self.durationRange, using: &generator)
        let amplitude = min(width * 0.12, (width - 2 * margin) * 0.5)
        let cycles = Double.random(in: 0.6 ... 1.2, using: &generator)
        let phase = Double.random(in: 0 ... (2 * Double.pi), using: &generator)
        let drift = CGFloat.random(in: -amplitude * 0.35 ... amplitude * 0.35, using: &generator)

        var times: [Double] = (0 ... Self.samples).map { Double($0) / Double(Self.samples) }
        for key in Self.opacityKeys + Self.scaleKeys where !times.contains(key.time) {
            times.append(key.time)
        }
        times.sort()

        var dx: [Double] = []
        var dy: [Double] = []
        for time in times {
            if time == 0 {
                dx.append(0)
            } else {
                let sine = sin(2 * Double.pi * cycles * time + phase)
                let raw = startX + drift * CGFloat(time) + CGFloat(sine) * amplitude * (1 - 0.15 * CGFloat(time))
                let x = min(width - margin, max(margin, raw))
                dx.append(Double(x - startX))
            }
            dy.append(-Double(height) * time)
        }

        self.originX = startX - chip.width / 2
        self.originY = height
        self.times = times
        self.dx = dx
        self.dy = dy
        self.opacity = times.map { Self.interpolate(Self.opacityKeys, at: $0) }
        self.scale = times.map { Self.interpolate(Self.scaleKeys, at: $0) }
        self.duration = duration
    }
}
