import InputDataUI; import PlatformServices
import Colors
import LoomCore; import TelegramTheme
import Foundation
import ChatCore
import ChatModeTypes
import InlineText
import InputTextView
import ColorPalette

enum ChatActivityMetrics {
    static let oneLineGap: CGFloat = 4
    static let iconSize: CGFloat = 20
    static let spinnerOverflow: CGFloat = 7
    static let textInset: CGFloat = iconSize + 10
    static let ioMaxLines = 14
    static let blackHoleBleed: CGFloat = 96
    static let earlierHeight: CGFloat = 36
}

enum ChatLoomDrawnActivityGeometry {
    typealias Row = ChatActivityMetrics

    private static let layout = ChatPresentationDocument("chat.activity.layout", bundle: .module)

    static func plan(_ handler: String, _ args: Value...) -> LoomRecord? {
        guard case let .record(plan)? = layout.value(handler, args, slot: "plan") else { return nil }
        return plan
    }

    static func height(_ layout: ChatResizableSpans?) -> Value {
        layout.map { .double($0.size.height) } ?? .null
    }

    static func earlierFrame(width: CGFloat, earlier: CGFloat) -> CGRect? {
        earlier > 12 ? CGRect(x: 0, y: 0, width: width, height: earlier).insetBy(dx: 0, dy: 6) : nil
    }

    static func centered(_ size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + round((frame.width - size.width) / 2), y: frame.minY + round((frame.height - size.height) / 2))
    }

    static func iconFrame(header: CGFloat) -> CGRect {
        CGRect(x: 0, y: floor((header - Row.iconSize) / 2), width: Row.iconSize, height: Row.iconSize)
    }

    static func textTop(header: CGFloat, textHeight: CGFloat) -> CGFloat {
        floor((header - textHeight) / 2)
    }

    static func subtitleOrigin(oneLine: Bool, top: CGFloat, headline: CGSize, headlineBaseline: CGFloat, subtitleBaseline: CGFloat) -> CGPoint {
        oneLine ? CGPoint(x: Row.textInset + headline.width + Row.oneLineGap, y: top + round(headlineBaseline - subtitleBaseline))
            : CGPoint(x: Row.textInset, y: top + headline.height)
    }

    static func buttonImageFrame(_ size: CGSize, in button: CGRect) -> CGRect {
        CGRect(x: button.minX + (button.width - size.width) / 2, y: button.minY + (button.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func spinnerFrame(icon: CGRect) -> CGRect {
        icon.insetBy(dx: -Row.spinnerOverflow, dy: -Row.spinnerOverflow)
    }

    static func blackHoleFrame(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: -Row.blackHoleBleed, dy: -Row.blackHoleBleed)
    }

    static func flowBaseline(height: CGFloat, ascender: CGFloat, descender: CGFloat) -> CGFloat {
        floor((height - (ascender - descender)) / 2 + ascender)
    }

    static func flowLineWidth(natural: CGFloat, available: CGFloat, subtitle: CGFloat) -> CGFloat {
        min(natural, max(0, available - subtitle - Row.oneLineGap))
    }

    static func flowFrame(top: CGFloat, headlineBaseline: CGFloat, flowBaseline: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: Row.textInset, y: top + headlineBaseline - flowBaseline, width: width, height: height)
    }
}

struct ChatLoomDrawnActivityHeader {
    private static let shortDigitWidth: CGFloat = {
        let font = LoomFont.normal(.short)
        var width: CGFloat = 0
        for digit in 0...9 {
            let measured = ChatTextSpans("\(digit)", color: .clear, font: font).singleLine
            width = max(width, measured?.size.width ?? 0)
        }
        return width
    }()

    let header: CGFloat
    let icon: CGRect
    let headline: CGSize
    let subtitleLayouts: [TelegramTextLayout]
    let subtitleSize: NSSize
    let top: CGFloat
    let headlineBaseline: CGFloat
    let subtitleBaseline: CGFloat
    let available: CGFloat

    init(_ item: ChatCompactActivityItem, now: Int32) {
        let text = item.subtitle(now: now)
        let color = item.presentation.colors.grayText
        let font = LoomFont.normal(.short)
        header = item.currentHeaderHeight
        icon = ChatLoomDrawnActivityGeometry.iconFrame(header: header)
        headline = item.headlineLayout.size
        let ns = text.nsstring
        let numeroSize = Self.shortDigitWidth
        var remaining = item.subtitleWidth
        var layouts: [TelegramTextLayout] = []
        layouts.reserveCapacity(ns.length)
        var fallbackSize = NSZeroSize
        var symbols: [String] = []
        symbols.reserveCapacity(ns.length)
        for index in 0 ..< ns.length {
            let symbol = ns.substring(with: NSMakeRange(index, 1))
            symbols.append(symbol)
            let layout = TelegramTextLayout(symbol, font: font, color: color.cgColor, width: remaining, lineLimit: 1, alignment: .center)
            var w = layout.layoutSize.width
            if Int(symbol) != nil {
                w = max(w, numeroSize)
            }
            remaining -= max(w, 4) - 2
            fallbackSize.width += symbol == " " ? 4 : w
            fallbackSize.height = max(fallbackSize.height, layout.layoutSize.height)
            layouts.append(layout)
        }
        let full = TelegramTextLayout(symbols.joined(), font: font, color: color.cgColor, lineLimit: 1)
        subtitleLayouts = layouts
        if !full.lines.isEmpty {
            subtitleSize = NSMakeSize(full.size.width, max(fallbackSize.height, full.size.height))
        } else {
            subtitleSize = fallbackSize
        }
        subtitleBaseline = layouts.first?.lines.first?.frame.minY ?? 0
        headlineBaseline = item.headlineLayout.label?.host.origins.first?.y ?? subtitleBaseline
        top = ChatLoomDrawnActivityGeometry.textTop(header: header, textHeight: item.isOneLine ? headline.height : headline.height + subtitleSize.height)
        available = max(0, item.contentSize.width - ChatActivityMetrics.textInset - item.buttonsWidth)
    }
}

extension ChatLoomDrawnCard {
    typealias ActivityGeometry = ChatLoomDrawnActivityGeometry
    typealias ActivityMotion = ChatLoomDrawnActivityMotion
    typealias ActivityRow = ChatActivityMetrics

    static func activityBadgeSymbol(_ state: ChatCustomActivity.State) -> String {
        switch state {
        case .failed: return "xmark"
        case .stopped: return "stop.fill"
        default: return "checkmark"
        }
    }

    static func addActivityText(_ layout: ChatDrawnSelectableText?, at origin: CGPoint, into card: inout Self) {
        guard let layout, layout.lineCount > 0 else { return }
        card.add(.text(layout, origin))
    }

    static func activityCounterOffsets(_ layouts: [TelegramTextLayout], color: PlatformColor) -> [CGFloat]? {
        let segments = layouts.map { $0.value.string }
        let full = TelegramTextLayout(segments.joined(), font: .normal(.short), color: color.cgColor, lineLimit: 1)
        guard let line = full.lines.first else { return nil }
        var index = 0
        return segments.map { segment in
            defer { index += segment.utf16.count }
            return line.line.offset(at: index) + line.frame.minX
        }
    }

}

extension ChatLoomDrawnCard {
    static func activity(_ item: ChatCompactActivityItem, width: CGFloat, height: CGFloat, env: Env) -> Self? {
        let activity = item.activity
        let id = item.message.id
        guard item.stepLayouts.count <= activity.steps.count else { return nil }
        var card = Self(kind: .activity, families: .activityRows)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let colors = item.presentation.colors
        let size = item.contentSize
        let earlier = item.earlierHeight
        let container = CGRect(x: item.contentLeft, y: ChatCompactActivityItem.topOffset + earlier, width: size.width, height: size.height - earlier)
        guard ChatLoomDrawnRecord.validRect(container) else { return nil }

        let now = Int32(Date().timeIntervalSince1970)
        let clock = PlatformClock.now
        let running = activity.state == .running
        let compacting = running && activity.compaction != nil
        let metrics = ChatLoomDrawnActivityHeader(item, now: now)
        let style = activityHeadlineStyle(item)
        let flowBaseline = ActivityGeometry.flowBaseline(height: metrics.headline.height, ascender: style.font.ascender, descender: style.font.descender)
        let runningFlow: CGRect? = running && !compacting && item.isOneLine
            ? ActivityGeometry.flowFrame(top: metrics.top, headlineBaseline: metrics.headlineBaseline, flowBaseline: flowBaseline,
                                         width: ActivityGeometry.flowLineWidth(natural: ChatLoomDrawnActivityGlyphs.naturalWidth(activity.headline, font: style.font),
                                                                               available: metrics.available, subtitle: metrics.subtitleSize.width),
                                         height: metrics.headline.height)
            : nil
        let persistent = env.state != nil
        let track = persistent ? ChatLoomDrawnActivityTrack.track(id, now: clock) : ChatLoomDrawnActivityTrack()
        let seen = track.seen, wasRunning = track.running
        let allowsMotion = !ChatCompactActivityItem.reducesMotion
        let animated = seen && allowsMotion
        if let state = env.state {
            state.observe(env.key, "activity.motion", signal: { ActivityMotion.signal(id) })
            if running {
                let list = state.list, key = env.key
                state.observe(key, "activity.clock.\(activity.start)", signal: {
                    ChatLoomDrawnActivityClock.ticks(while: { [weak list] in
                        (list?.item(for: key) as? ChatCompactActivityItem)?.activity.state == .running
                    })
                })
            }
            if compacting, !wasRunning, seen {
                ActivityMotion.requestFade(.blackHole, id)
            }
        }
        let badgeDelay = 3.01
        if running && !compacting {
            if !wasRunning || track.cloudStart == nil { track.cloudStart = clock }
            track.finishedAt = nil
        } else if !running, animated, wasRunning, track.cloudStart != nil {
            track.finishedAt = clock
            ActivityMotion.schedule(id, at: clock + badgeDelay)
        } else if running || !animated || clock >= (track.finishedAt ?? 0) + badgeDelay {
            track.cloudStart = nil
            track.finishedAt = nil
        }
        if let flow = runningFlow {
            if !wasRunning || track.flowStart == nil {
                track.flowStart = clock
                track.resolveStart = nil
            } else if track.flowText != activity.headline, animated {
                track.resolveStart = clock
            }
            if let resolve = track.resolveStart, clock > resolve + (ChatLoomDrawnActivityTrack.animation("resolved", .int(activity.headline.count))?.asDouble ?? 0) + 0.05, track.flowText == activity.headline {
                track.resolveStart = nil
            }
            track.flowText = activity.headline
            track.flowRect = flow
            track.settleUntil = nil
        } else if persistent, wasRunning, !running, item.isOneLine, track.flowStart != nil, animated, track.settleUntil == nil {
            track.settleUntil = clock + ChatLoomDrawnActivityTrack.settleDuration
            ActivityMotion.schedule(id, at: clock + ChatLoomDrawnActivityTrack.settleDuration + 0.02)
        }
        if let until = track.settleUntil, clock >= until {
            track.settleUntil = nil
        }
        let settling = !running && track.settleUntil != nil
        if !running, !settling {
            track.flowStart = nil
            track.resolveStart = nil
        }

        let live = ActivityMotion.parts(id)
        let bangStarting = !running && wasRunning && activity.compaction != nil && activity.state == .done && live.contains(.blackHole) && seen
        let banging = !running && (live.contains(.bang) || bangStarting)
        let restoring = track.banging && !banging
        if persistent, wasRunning, activity.state == .done, let compaction = activity.compaction, compaction.earlier > 0, !compaction.showsEarlier {
            if live.contains(.blackHole) {
                ActivityMotion.concealsAfterBang.insert(id)
            } else {
                ActivityMotion.conceal(item)
            }
        }
        let expandedNow = animated && !track.expanded && item.isExpanded
        let lineWidth = runningFlow?.width ?? metrics.headline.width
        let subtitle = ActivityGeometry.subtitleOrigin(oneLine: item.isOneLine, top: metrics.top,
                                                       headline: CGSize(width: lineWidth, height: metrics.headline.height),
                                                       headlineBaseline: metrics.headlineBaseline, subtitleBaseline: metrics.subtitleBaseline)
        func keys(_ kind: String, stagger: Int = 0) -> Value? {
            ChatLoomDrawnActivityTrack.animation("group", .string(kind), .double(clock), .int(stagger))
        }
        let statics: Set<String> = ["badge", "headline", "subtitle.static", "button.toggle"]
        var present = Set<String>()
        func motion(_ group: String, appear: @autoclosure () -> Value?) -> Value? {
            present.insert(group)
            if animated, !track.present.contains(group), let keys = appear() {
                track.motions[group] = keys
            }
            if restoring, statics.contains(group) {
                track.motions[group] = keys("restore")
            }
            return track.motions[group]
        }

        if let layout = item.earlierLayout?.label, let pill = ActivityGeometry.earlierFrame(width: size.width, earlier: earlier) {
            card.open("earlier", frame: CGRect(x: container.minX, y: ChatCompactActivityItem.topOffset, width: size.width, height: earlier),
                      keyframes: motion("earlier", appear: keys("fade")))
            card.add(.fill(pill, colors.grayBackground, radius: 10))
            addActivityText(layout, at: ActivityGeometry.centered(layout.layoutSize, in: pill), into: &card)
            card.region("earlier", pill)
            card.add(.tap(pill, "earlier"))
        }

        if !running {
            let morphing = track.finishedAt != nil
            let pop = keys("badge")
            if animated, !morphing, !banging, track.present.contains("badge"), let previous = track.state, previous != .running, previous != activity.state {
                track.motions["badge"] = pop
            }
            card.open("badge", frame: container, opacity: morphing || banging ? 0 : 1, keyframes: motion("badge", appear: morphing || banging ? nil : pop))
            card.add(.fill(metrics.icon, colors.text, radius: ActivityRow.iconSize / 2))
            card.add(.activity(metrics.icon, colors.background, activityBadgeSymbol(activity.state), 0, nil))
            let changed = seen && track.headline != activity.headline
            var headlineKeys: Value?
            if animated, !banging, wasRunning || changed {
                headlineKeys = !settling && changed ? keys("headline") : keys("fade")
            }
            if let headlineKeys, track.present.contains("headline") {
                track.motions["headline"] = headlineKeys
            }
            card.open("headline", frame: container, opacity: banging ? 0 : 1, keyframes: motion("headline", appear: headlineKeys))
            addActivityText(item.headlineLayout.label, at: CGPoint(x: ActivityRow.textInset, y: metrics.top), into: &card)
        }

        if !compacting {
            let layouts = metrics.subtitleLayouts
            let rolled = track.rollEnd
            track.roll(layouts, offsets: activityCounterOffsets(layouts, color: colors.grayText), animated: animated, now: clock)
            let rollEnd = track.rollEnd ?? 0
            if persistent, rollEnd > clock, rollEnd != rolled {
                ActivityMotion.schedule(id, at: rollEnd + 0.05)
            }
            let visible = track.glyphs.filter { $0.layout.lineCount > 0 && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if running || rollEnd > clock || track.glyphs.contains(where: \.leaving) {
                for glyph in visible {
                    let keys: Value? = glyph.since > 0 ? ChatLoomDrawnActivityTrack.animation("roll", .bool(!glyph.leaving), .double(glyph.layout.layoutSize.height), .double(glyph.since), .double(glyph.delay)) : nil
                    card.open("sub.\(glyph.id)", frame: CGRect(origin: CGPoint(x: container.minX + subtitle.x + glyph.x, y: container.minY + subtitle.y), size: glyph.layout.layoutSize),
                              opacity: banging ? 0 : 1, animation: animated ? (duration: 0.4, curve: "easeOut") : nil, keyframes: keys)
                    card.add(.text(glyph.layout, .zero))
                }
            } else {
                card.open("subtitle.static", frame: container, opacity: banging ? 0 : 1, keyframes: motion("subtitle.static", appear: nil))
                for glyph in visible where !glyph.leaving {
                    addActivityText(glyph.layout, at: CGPoint(x: subtitle.x + glyph.x, y: subtitle.y), into: &card)
                }
            }
        }

        card.open("activity", frame: container)
        let sections = item.sections
        guard let steps = sections["steps"]?.asList, let frames = sections["buttons"]?.asList,
              let buttons = sections["controls"]?.asList, buttons.count == frames.count else { return nil }
        if item.hasToggle, let header = ChatHistoryStatus.rect(sections["header"]) {
            if item.isOneLine, let title = activity.title {
                card.add(.hover(header, color: .clear, radius: 0, tooltip: title))
            }
            card.region("header", header)
            card.add(.tap(header, "header"))
        }
        var actionSymbol: String?
        for (button, box) in zip(buttons, frames) {
            guard case let .record(fields) = button, let region = fields["region"]?.asString,
                  let symbol = fields["symbol"]?.asString, let size = fields["size"]?.asFiniteDouble,
                  let frame = ChatHistoryStatus.rect(box) else { return nil }
            if region == "action" { actionSymbol = symbol }
            let group = "button.\(region)"
            if animated, track.present.contains(group) {
                if region == "action", let previous = track.actionSymbol, previous != symbol {
                    track.motions[group] = keys("action")
                }
                if region == "toggle", let previous = track.toggleExpanded, previous != item.isExpanded {
                    track.motions[group] = keys("toggle")
                }
            }
            let hidden = region == "toggle" && banging
            card.open(group, frame: container, opacity: hidden ? 0 : 1, keyframes: motion(group, appear: hidden ? nil : keys("button")))
            card.add(.fill(frame, colors.grayForeground, radius: frame.height / 2))
            card.add(.hover(frame, color: .clear, radius: frame.height / 2, tooltip: fields["tip"]?.asString))
            let weight = fields["weight"]?.asString
            if let image = Hosts.current.symbol(symbol, color: colors.text, size: size, weight: weight == "bold" ? .bold : weight == "semibold" ? .semibold : .regular) {
                card.add(.picture(image, ActivityGeometry.buttonImageFrame(image.backingSize, in: frame), flipped: false))
            }
            card.region(region, frame)
            card.add(.tap(frame, region))
        }

        if let layout = item.taskTitleLayout?.label, let y = sections["title"]?.asFiniteDouble {
            card.open("taskTitle", frame: container, keyframes: motion("taskTitle", appear: keys("fade")))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
        }
        if let layout = item.summaryLayout?.label, let y = sections["summary"]?.asFiniteDouble {
            card.open("summary", frame: container, keyframes: motion("summary", appear: keys("step")))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
            card.role(layout, .other, selectable: true)
        }
        if let layout = item.moreLayout?.label, let y = sections["more"]?.asFiniteDouble {
            card.open("more", frame: container, keyframes: motion("more", appear: expandedNow ? keys("fade") : nil))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
        }

        if compacting || live.contains(.blackHole) {
            card.open("blackHole", frame: container)
            card.add(.media("activity.blackHole", ActivityGeometry.blackHoleFrame(width: container.width, height: container.height)))
        }
        if (running && !compacting) || settling {
            let rect = runningFlow ?? track.flowRect
            var keys: Value?
            if settling, let until = track.settleUntil {
                keys = ChatLoomDrawnActivityTrack.animation("group", .string("settle"), .double(until - ChatLoomDrawnActivityTrack.settleDuration), .int(0))
            }
            card.open("flow", frame: container, keyframes: keys)
            let text = running ? activity.headline : track.flowText
            let start = allowsMotion ? track.flowStart : nil
            for layer in ChatLoomDrawnActivityGlyphs.flow(text: text, rect: rect, font: style.font, color: style.color, start: start, resolve: start == nil ? nil : track.resolveStart) {
                card.add(layer)
            }
        }
        if let start = track.cloudStart {
            let entrance = running ? motion("spinner", appear: keys("restore")) : nil
            card.open("spinner", frame: container, keyframes: allowsMotion ? entrance : nil)
            card.add(.activity(ActivityGeometry.spinnerFrame(icon: metrics.icon), colors.text,
                               running ? "" : activityBadgeSymbol(activity.state), allowsMotion ? start : 0, track.finishedAt))
        }

        for (index, (layout, frame)) in zip(item.stepLayouts, steps).enumerated() {
            guard let frame = ChatHistoryStatus.rect(frame) else { return nil }
            let origin = CGPoint(x: frame.minX + container.minX, y: frame.minY + container.minY)
            let group = "step.\(index)"
            card.open(group, frame: CGRect(origin: origin, size: frame.size), transition: "|fade/0.2",
                      keyframes: motion(group, appear: keys("step", stagger: expandedNow ? index : 0)))
            addActivityStep(layout, time: item.stepTime(activity.steps[index], now: now), finished: activity.steps[index].finished,
                            index: index, width: frame.width, origin: origin, colors: colors,
                            keys: { motion($0, appear: keys("part")) }, into: &card)
        }

        if persistent {
            track.present = present
            track.motions = track.motions.filter { present.contains($0.key) }
            track.expanded = item.isExpanded
            track.headline = activity.headline
            track.state = activity.state
            track.running = running
            track.banging = banging
            track.actionSymbol = actionSymbol
            track.toggleExpanded = item.isExpanded
            track.seen = true
            track.lastBuild = clock
        }
        return card
    }

    static func performActivity(_ region: String, item: ChatCompactActivityItem) -> Bool {
        let activity = item.activity
        switch region {
        case "header", "toggle":
            guard item.hasToggle else { return false }
            item.toggleSteps()
        case "details":
            guard activity.hasDetails else { return false }
            item.request(ChatCustomActivity.detailsRequest)
        case "action":
            if activity.canStop {
                item.request(ChatCustomActivity.stopRequest)
            } else if activity.canRetry {
                item.request(ChatCustomActivity.retryRequest)
            } else {
                return false
            }
        case "earlier":
            guard item.earlierLayout != nil else { return false }
            item.request(ChatCompactActivityItem.toggleEarlierRequest)
        default:
            guard region.hasPrefix("step."), let index = Int(region.dropFirst(5)), index >= 0, index < item.stepLayouts.count,
                  item.stepLayouts[index].hasIO else { return false }
            item.toggleStep(item.stepLayouts[index].key)
        }
        return true
    }

    static func activityHeadlineStyle(_ item: ChatCompactActivityItem) -> (font: LoomFont, color: PlatformColor) {
        (item.headlineLayout.spans.font, item.headlineLayout.spans.color)
    }

    static func addActivityStep(_ layout: ChatCompactActivityItem.StepLayout, time: String, finished: Bool, index: Int, width: CGFloat, origin: CGPoint,
                                colors: ColorPalette, keys: (String) -> Value?, into card: inout Self) {
        let icon = ChatHostSelectableText(ChatTextSpans(layout.icon, color: colors.grayText, font: .normal(.short)), width: 20, lines: 1, mode: .textView, mayItems: true)
        let timeLayout = ChatHostSelectableText(ChatTextSpans(time, color: colors.grayText, font: .normal(.small)), width: 40, lines: 1, mode: .textView, mayItems: true)
        let mark = Hosts.current.symbol(finished ? "checkmark" : "circle.fill", color: finished ? colors.text : colors.grayText, size: finished ? 9 : 5, weight: .bold)
        let chevron = layout.hasIO ? Hosts.current.symbol(layout.expanded ? "chevron.down" : "chevron.right", color: colors.grayText, size: 8, weight: .semibold) : nil
        let chevronSize: CGSize? = layout.hasIO ? (chevron?.backingSize ?? .zero) : nil
        let size = ChatHistoryStatus.size
        let block = ActivityGeometry.height
        guard let line = ActivityGeometry.plan("step", .double(width), block(layout.group),
                size(icon?.layoutSize ?? .zero), size(layout.title.size), size(mark?.backingSize ?? .zero), size(timeLayout?.layoutSize ?? .zero),
                size(chevronSize), layout.fraction.map(Value.double) ?? .null, block(layout.input), block(layout.output)),
              let header = ChatHistoryStatus.rect(line["header"]) else { return }
        func frame(_ key: String) -> CGRect { ChatHistoryStatus.rect(line[key]) ?? .zero }
        addActivityText(layout.group?.label, at: frame("group").origin, into: &card)
        if layout.hasIO {
            card.add(.hover(header, color: colors.grayForeground.withAlphaComponent(0.5), radius: 6,
                            tooltip: layout.expanded ? L.chat.activityRowItemHideDetails : L.chat.activityRowItemShowWhatThisStepDid))
        }
        addActivityText(icon, at: frame("icon").origin, into: &card)
        addActivityText(layout.title.label, at: frame("title").origin, into: &card)
        addActivityText(timeLayout, at: frame("time").origin, into: &card)
        if let mark { card.add(.picture(mark, frame("mark"), flipped: false)) }
        if let chevron { card.add(.picture(chevron, frame("chevron"), flipped: false)) }
        if let bar = ChatHistoryStatus.rect(line["bar"]) {
            card.open("step.\(index).bar", frame: CGRect(x: origin.x, y: origin.y, width: width, height: header.maxY),
                      animation: (duration: 0.25, curve: "easeOut"))
            card.add(.fill(frame("track"), colors.grayText.withAlphaComponent(0.18), radius: 1))
            card.add(.fill(bar, colors.accent, radius: 1))
        }
        if layout.hasIO {
            card.region("step.\(index)", header)
            card.add(.tap(header, "step.\(index)"))
        }
        for (part, title, text) in [("input", L.chat.activityRowItemInput, layout.input), ("output", L.chat.activityRowItemOutput, layout.output)] {
            guard let text = text?.label, let frame = ChatHistoryStatus.rect(line[part]) else { continue }
            card.open("step.\(index).\(part)", frame: CGRect(x: origin.x + frame.minX, y: origin.y + frame.minY, width: frame.width, height: frame.height),
                      transition: "|fade/0.2", keyframes: keys("step.\(index).\(part)"))
            let label = ChatHostSelectableText(ChatTextSpans(title, color: colors.grayText, font: .medium(.small)), width: 10_000, lines: 1, mode: .textView, mayItems: true)
            guard let parts = ActivityGeometry.plan("block", .double(frame.width), .double(frame.height), .double(Double(label?.layoutSize.height ?? 0))),
                  let caption = ChatHistoryStatus.rect(parts["label"]), let box = ChatHistoryStatus.rect(parts["box"]),
                  let body = ChatHistoryStatus.rect(parts["text"]) else { continue }
            addActivityText(label, at: caption.origin, into: &card)
            card.add(.fill(box, colors.grayForeground.withAlphaComponent(0.6), radius: 8))
            addActivityText(text, at: body.origin, into: &card)
            card.role(text, .other, selectable: true)
        }
    }
}
