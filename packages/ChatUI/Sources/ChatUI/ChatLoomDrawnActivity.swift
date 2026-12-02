import Cocoa
import ChatModeTypes
import Localization
import Postbox
import SwiftSignalKit
import ColorPalette
import TelegramTheme
import TGUIKit

enum ChatActivityMetrics {
    static let textPadding: CGFloat = 1
    static let oneLineGap: CGFloat = 4
    static let minimumHeadlineWidth: CGFloat = 40
    static let stepHeight: CGFloat = 22
    static let iconSize: CGFloat = 20
    static let spinnerOverflow: CGFloat = 7
    static let buttonSize: CGFloat = 22
    static let minimumHeaderHeight: CGFloat = buttonSize + 2
    static let buttonSpacing: CGFloat = 8
    static let textInset: CGFloat = iconSize + 10
    static let stepTrailing: CGFloat = 70
    static let ioLabelHeight: CGFloat = 18
    static let ioPadding: CGFloat = 8
    static let ioSpacing: CGFloat = 6
    static let ioIndent: CGFloat = 22
    static let ioMaxLines = 14
    static let summaryPadding: CGFloat = 6
    static let blackHoleBleed: CGFloat = 96
    static let earlierHeight: CGFloat = 36
    static let selectionColumn: CGFloat = 46
}

enum ChatLoomDrawnActivityGeometry {
    typealias Row = ChatActivityMetrics

    struct Sections: Equatable {
        var taskTitle: CGFloat?
        var summary: CGFloat?
        var more: CGFloat?
        var steps: [CGRect] = []
    }

    struct StepLine: Equatable {
        let icon: CGPoint
        let title: CGPoint
        let mark: CGRect
        let time: CGPoint
        let chevron: CGRect?
    }

    struct IOParts: Equatable {
        let label: CGPoint
        let box: CGRect
        let text: CGPoint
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

    static func counterOrigins(offsets: [CGFloat]?, advances: [CGFloat]) -> [CGFloat] {
        var x: CGFloat = 0
        return advances.enumerated().map { index, advance in
            if let offsets, index < offsets.count { x = offsets[index] }
            defer { x += advance }
            return x
        }
    }

    static func buttonFrames(width: CGFloat, header: CGFloat, visible: [Bool]) -> [CGRect?] {
        var x = width
        return visible.map { shown in
            guard shown else { return nil }
            x -= Row.buttonSize
            let frame = CGRect(x: x, y: floor((header - Row.buttonSize) / 2), width: Row.buttonSize, height: Row.buttonSize)
            x -= Row.buttonSpacing
            return frame
        }
    }

    static func buttonImageFrame(_ size: CGSize, in button: CGRect) -> CGRect {
        CGRect(x: button.minX + (button.width - size.width) / 2, y: button.minY + (button.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func headerFrame(width: CGFloat, buttonsWidth: CGFloat, header: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: max(0, width - buttonsWidth), height: header)
    }

    static func sections(header: CGFloat, width: CGFloat, taskTitle: CGFloat?, summary: CGFloat?, more: CGFloat?, steps: [CGFloat]) -> Sections {
        var y = header + 2
        var result = Sections()
        if let taskTitle {
            result.taskTitle = y + floor((Row.stepHeight - taskTitle) / 2)
            y += Row.stepHeight
        }
        if let summary {
            result.summary = y + Row.summaryPadding
            y += summary + Row.summaryPadding * 2
        }
        if let more {
            result.more = y + floor((Row.stepHeight - more) / 2)
            y += Row.stepHeight
        }
        for height in steps {
            result.steps.append(CGRect(x: Row.textInset - 2, y: y, width: width - Row.textInset + 2, height: height))
            y += height
        }
        return result
    }

    static func groupLabelOrigin(groupOffset: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: 2, y: floor((groupOffset - height) / 2) + 2)
    }

    static func stepHeader(width: CGFloat, groupOffset: CGFloat) -> CGRect {
        CGRect(x: 0, y: groupOffset, width: width, height: Row.stepHeight)
    }

    static func stepLine(header: CGRect, icon: CGSize, title: CGSize, mark: CGSize, time: CGSize, chevron: CGSize?) -> StepLine {
        func y(_ height: CGFloat) -> CGFloat { header.minY + round((header.height - height) / 2) }
        let markX = header.width - mark.width - 2
        return StepLine(icon: CGPoint(x: 2, y: y(icon.height)),
                        title: CGPoint(x: 22, y: y(title.height)),
                        mark: CGRect(x: markX, y: y(mark.height), width: mark.width, height: mark.height),
                        time: CGPoint(x: markX - time.width - 6, y: y(time.height)),
                        chevron: chevron.map { CGRect(x: 22 + title.width + 6, y: y($0.height), width: $0.width, height: $0.height) })
    }

    static func progress(width: CGFloat, groupOffset: CGFloat, fraction: Double) -> (track: CGRect, bar: CGRect) {
        let x: CGFloat = 22
        let track = max(0, width - x - 52)
        let y = groupOffset + Row.stepHeight - 3
        return (CGRect(x: x, y: y, width: track, height: 2), CGRect(x: x, y: y, width: max(2, track * CGFloat(fraction)), height: 2))
    }

    static func ioBlocks(width: CGFloat, groupOffset: CGFloat, input: CGFloat?, output: CGFloat?) -> (input: CGRect?, output: CGRect?) {
        var y = groupOffset + Row.stepHeight + 2
        let blockWidth = width - Row.ioIndent - 4
        let inputFrame = input.map { CGRect(x: Row.ioIndent, y: y, width: blockWidth, height: $0) }
        y += input ?? 0
        return (inputFrame, output.map { CGRect(x: Row.ioIndent, y: y, width: blockWidth, height: $0) })
    }

    static func ioParts(_ block: CGRect, label: CGSize) -> IOParts {
        let box = CGRect(x: block.minX, y: block.minY + Row.ioLabelHeight, width: block.width,
                         height: block.height - Row.ioLabelHeight - Row.ioSpacing)
        return IOParts(label: CGPoint(x: block.minX + 2, y: block.minY + floor((Row.ioLabelHeight - label.height) / 2)),
                       box: box, text: CGPoint(x: box.minX + Row.ioPadding, y: box.minY + Row.ioPadding))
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
    let header: CGFloat
    let icon: CGRect
    let headline: CGSize
    let value: DynamicCounterTextView.Value
    let top: CGFloat
    let headlineBaseline: CGFloat
    let subtitleBaseline: CGFloat
    let available: CGFloat

    init(_ item: ChatCompactActivityItem, now: Int32) {
        let text = item.subtitle(now: now)
        header = item.currentHeaderHeight
        icon = ChatLoomDrawnActivityGeometry.iconFrame(header: header)
        headline = item.headlineLayout.layoutSize
        value = DynamicCounterTextView.make(for: text, count: text, font: .normal(.short), textColor: item.presentation.colors.grayText, width: item.subtitleWidth, kerned: true, rolling: true)
        subtitleBaseline = value.values.first?.0.lines.first?.frame.minY ?? 0
        headlineBaseline = item.headlineLayout.lines.first?.frame.minY ?? subtitleBaseline
        top = ChatLoomDrawnActivityGeometry.textTop(header: header, textHeight: item.isOneLine ? headline.height : headline.height + value.size.height)
        available = max(0, item.contentSize.width - ChatActivityMetrics.textInset - item.buttonsWidth)
    }
}

extension ChatLoomDrawnCard {
    typealias ActivityGeometry = ChatLoomDrawnActivityGeometry
    typealias ActivityMotion = ChatLoomDrawnActivityMotion
    typealias ActivityRow = ChatActivityMetrics
    typealias ActivityKeys = ChatLoomDrawnActivityKeys

    struct ActivityButton {
        let region: String
        let visible: Bool
        let symbol: String
        let size: CGFloat
        let weight: NSFont.Weight
        let tooltip: String
    }

    static func activityBadgeSymbol(_ state: ChatCustomActivity.State) -> String {
        switch state {
        case .failed: return "xmark"
        case .stopped: return "stop.fill"
        default: return "checkmark"
        }
    }

    static func activityFlowNaturalWidth(_ headline: String, font: NSFont) -> CGFloat {
        var text = headline
        var dotted = false
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            dotted = true
            break
        }
        func width(_ string: String) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font])), nil, nil, nil))
        }
        return ceil(width(text) + (dotted ? width(".") * 3 : 0))
    }

    static func addActivityButton(_ button: ActivityButton, frame: CGRect, colors: ColorPalette, into card: inout Self) {
        card.add(.fill(frame, colors.grayForeground, radius: ActivityRow.buttonSize / 2))
        card.add(.hover(frame, color: .clear, radius: ActivityRow.buttonSize / 2, tooltip: button.tooltip))
        if let image = ChatInputChipsView.symbol(button.symbol, color: colors.text, size: button.size, weight: button.weight) {
            card.add(.picture(image, ActivityGeometry.buttonImageFrame(image.backingSize, in: frame), flipped: false))
        }
        card.region(button.region, frame)
        card.add(.tap(frame, button.region))
    }

    static func addActivityText(_ layout: TextViewLayout, at origin: CGPoint, into card: inout Self) {
        guard !layout.lines.isEmpty else { return }
        card.add(.text(layout, origin))
    }

    static func activityCounterOffsets(_ layouts: [TextViewLayout], color: NSColor) -> [CGFloat]? {
        let segments = layouts.map { $0.attributedString.string }
        let full = TextViewLayout(.initialize(string: segments.joined(), color: color, font: .normal(.short)), maximumNumberOfLines: 1)
        full.measure(width: .greatestFiniteMagnitude)
        guard let line = full.lines.first else { return nil }
        var index = 0
        return segments.map { segment in
            defer { index += segment.utf16.count }
            return CTLineGetOffsetForStringIndex(line.line, index, nil) + line.frame.minX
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
        guard valid(container) else { return nil }

        let now = Int32(Date().timeIntervalSince1970)
        let clock = CACurrentMediaTime()
        let running = activity.state == .running
        let compacting = running && activity.compaction != nil
        let metrics = ChatLoomDrawnActivityHeader(item, now: now)
        let style = activityHeadlineStyle(item)
        let flowBaseline = ActivityGeometry.flowBaseline(height: metrics.headline.height, ascender: style.font.ascender, descender: style.font.descender)
        let runningFlow: CGRect? = running && !compacting && item.isOneLine
            ? ActivityGeometry.flowFrame(top: metrics.top, headlineBaseline: metrics.headlineBaseline, flowBaseline: flowBaseline,
                                         width: ActivityGeometry.flowLineWidth(natural: activityFlowNaturalWidth(activity.headline, font: style.font),
                                                                               available: metrics.available, subtitle: metrics.value.size.width),
                                         height: metrics.headline.height)
            : nil
        let persistent = env.state != nil
        let track = persistent ? ChatLoomDrawnActivityTrack.track(id, now: clock) : ChatLoomDrawnActivityTrack()
        let seen = track.seen
        let wasRunning = track.running
        let animated = seen && !ChatCompactActivityItem.reducesMotion
        if let state = env.state {
            state.observe(env.key, "activity.motion", signal: { ActivityMotion.signal(id) })
            if running {
                let list = state.list
                state.observe(env.key, "activity.clock.\(activity.start)", signal: { ChatLoomDrawnActivityClock.ticks(whileRunning: env.key, list: list) })
            }
            if running, !wasRunning, seen {
                ActivityMotion.requestFade(compacting ? .blackHole : .spinner, id)
            }
        }
        if let flow = runningFlow {
            if !wasRunning || track.flowStart == nil {
                track.flowStart = clock
                track.resolveStart = nil
            } else if track.flowText != activity.headline, animated {
                track.resolveStart = clock
            }
            if let resolve = track.resolveStart, clock > resolve + ActivityKeys.resolveTotal(activity.headline.count) + 0.05, track.flowText == activity.headline {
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
        let statics: Set<String> = ["badge", "headline", "subtitle.static", "button.toggle"]
        var present = Set<String>()
        func motion(_ group: String, appear: @autoclosure () -> Keyframes?) -> Keyframes? {
            present.insert(group)
            if animated, !track.present.contains(group), let keys = appear() {
                track.motions[group] = keys
            }
            if restoring, statics.contains(group) {
                track.motions[group] = ActivityKeys.fade(since: clock, duration: 0.2)
            }
            return track.motions[group]
        }

        if let layout = item.earlierLayout, let pill = ActivityGeometry.earlierFrame(width: size.width, earlier: earlier) {
            card.open("earlier", frame: CGRect(x: container.minX, y: ChatCompactActivityItem.topOffset, width: size.width, height: earlier),
                      keyframes: motion("earlier", appear: ActivityKeys.fade(since: clock, duration: 0.25)))
            card.add(.fill(pill, colors.grayBackground, radius: 10))
            addActivityText(layout, at: ActivityGeometry.centered(layout.layoutSize, in: pill), into: &card)
            card.region("earlier", pill)
            card.add(.tap(pill, "earlier"))
        }

        if !running {
            let morphing = live.contains(.spinner)
            let pop = ActivityKeys.pop(since: clock, from: 0.3, duration: 0.45, fades: true)
            if animated, !morphing, !banging, track.present.contains("badge"), let previous = track.state, previous != .running, previous != activity.state {
                track.motions["badge"] = pop
            }
            card.open("badge", frame: container, opacity: morphing || banging ? 0 : 1, keyframes: motion("badge", appear: morphing || banging ? nil : pop))
            card.add(.fill(metrics.icon, colors.text, radius: ActivityRow.iconSize / 2))
            if let mark = ChatInputChipsView.symbol(activityBadgeSymbol(activity.state), color: colors.background, size: 9, weight: .bold) {
                let markSize = mark.backingSize
                card.add(.picture(mark, CGRect(origin: ActivityGeometry.centered(markSize, in: metrics.icon), size: markSize), flipped: false))
            }
            let changed = seen && track.headline != activity.headline
            var headlineKeys: Keyframes?
            if animated, !banging, wasRunning || changed {
                headlineKeys = !settling && changed ? ActivityKeys.rise(since: clock, from: 6, move: 0.3, fade: 0.25) : ActivityKeys.fade(since: clock, duration: 0.25)
            }
            if let headlineKeys, track.present.contains("headline") {
                track.motions["headline"] = headlineKeys
            }
            card.open("headline", frame: container, opacity: banging ? 0 : 1, keyframes: motion("headline", appear: headlineKeys))
            addActivityText(item.headlineLayout, at: CGPoint(x: ActivityRow.textInset, y: metrics.top), into: &card)
        }

        if !compacting {
            let layouts = metrics.value.values.map { $0.0 }
            let rolled = track.rollEnd
            track.roll(layouts, offsets: activityCounterOffsets(layouts, color: colors.grayText), animated: animated, now: clock)
            let rollEnd = track.rollEnd ?? 0
            if persistent, rollEnd > clock, rollEnd != rolled {
                ActivityMotion.schedule(id, at: rollEnd + 0.05)
            }
            let visible = track.glyphs.filter { !$0.layout.lines.isEmpty && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if running || rollEnd > clock || track.glyphs.contains(where: \.leaving) {
                for glyph in visible {
                    let keys: Keyframes? = glyph.since > 0 ? ActivityKeys.roll(entering: !glyph.leaving, height: glyph.layout.layoutSize.height, since: glyph.since, delay: glyph.delay) : nil
                    card.open("sub.\(glyph.id)", frame: CGRect(origin: CGPoint(x: container.minX + subtitle.x + glyph.x, y: container.minY + subtitle.y), size: glyph.layout.layoutSize),
                              opacity: banging ? 0 : 1, animation: animated ? (duration: ActivityKeys.rollMotion, curve: "easeOut") : nil, keyframes: keys)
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
        if item.hasToggle {
            let header = ActivityGeometry.headerFrame(width: size.width, buttonsWidth: item.buttonsWidth, header: metrics.header)
            if item.isOneLine, let title = activity.title {
                card.add(.hover(header, color: .clear, radius: 0, tooltip: title))
            }
            card.region("header", header)
            card.add(.tap(header, "header"))
        }
        let toggleTip = item.canReadSummary ? (item.isExpanded ? L.chat.activityRowItemHideSummary : L.chat.activityRowItemShowSummary)
            : (item.isExpanded ? L.chat.activityRowItemHideSteps : L.chat.activityRowItemShowSteps)
        let buttons = [
            ActivityButton(region: "action", visible: activity.canStop || activity.canRetry, symbol: activity.canStop ? "stop.fill" : "arrow.clockwise", size: 10, weight: .bold,
                           tooltip: activity.canStop ? L.chat.activityRowItemStop : L.chat.activityRowItemRetry),
            ActivityButton(region: "details", visible: activity.hasDetails, symbol: "info.circle", size: 13, weight: .regular, tooltip: L.chat.activityRowItemDetails),
            ActivityButton(region: "toggle", visible: item.hasToggle, symbol: item.isExpanded ? "chevron.up" : "chevron.down", size: 11, weight: .semibold, tooltip: toggleTip)
        ]
        for (button, frame) in zip(buttons, ActivityGeometry.buttonFrames(width: size.width, header: metrics.header, visible: buttons.map(\.visible))) {
            guard let frame else { continue }
            let group = "button.\(button.region)"
            if animated, track.present.contains(group) {
                if button.region == "action", let previous = track.actionSymbol, previous != button.symbol {
                    track.motions[group] = ActivityKeys.pop(since: clock, from: 0.5, duration: 0.4, fades: false)
                }
                if button.region == "toggle", let previous = track.toggleExpanded, previous != item.isExpanded {
                    track.motions[group] = ActivityKeys.fade(since: clock, from: 0.2, to: 1, duration: 0.2)
                }
            }
            let hidden = button.region == "toggle" && banging
            card.open(group, frame: container, opacity: hidden ? 0 : 1, keyframes: motion(group, appear: hidden ? nil : ActivityKeys.pop(since: clock, from: 0.4, duration: 0.4, fades: true)))
            addActivityButton(button, frame: frame, colors: colors, into: &card)
        }

        let sections = ActivityGeometry.sections(header: metrics.header, width: size.width, taskTitle: item.taskTitleLayout?.layoutSize.height,
                                                 summary: item.summaryLayout?.layoutSize.height, more: item.moreLayout?.layoutSize.height,
                                                 steps: item.stepLayouts.map(ChatCompactActivityItem.height(of:)))
        if let layout = item.taskTitleLayout, let y = sections.taskTitle {
            card.open("taskTitle", frame: container, keyframes: motion("taskTitle", appear: ActivityKeys.fade(since: clock, duration: 0.25)))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
        }
        if let layout = item.summaryLayout, let y = sections.summary {
            card.open("summary", frame: container, keyframes: motion("summary", appear: ActivityKeys.rise(since: clock, from: -6, move: 0.3, fade: 0.25)))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
            card.role(layout, .other, selectable: true)
        }
        if let layout = item.moreLayout, let y = sections.more {
            card.open("more", frame: container, keyframes: motion("more", appear: expandedNow ? ActivityKeys.fade(since: clock, duration: 0.25) : nil))
            addActivityText(layout, at: CGPoint(x: ActivityRow.textInset, y: y), into: &card)
        }

        if compacting || live.contains(.blackHole) {
            card.open("blackHole", frame: container)
            card.add(.media("activity.blackHole", ActivityGeometry.blackHoleFrame(width: container.width, height: container.height)))
        }
        if (running && !compacting) || settling {
            let rect = runningFlow ?? track.flowRect
            var keys: Keyframes?
            if settling, let until = track.settleUntil {
                keys = ActivityKeys.fade(since: until - ChatLoomDrawnActivityTrack.settleDuration, from: 1, to: 0, duration: ChatLoomDrawnActivityTrack.settleDuration, base: 0)
            }
            card.open("flow", frame: container, keyframes: keys)
            let text = running ? activity.headline : track.flowText
            let start = ChatCompactActivityItem.reducesMotion ? nil : track.flowStart
            for layer in ChatLoomDrawnActivityGlyphs.flow(text: text, rect: rect, font: style.font, color: style.color, start: start, resolve: start == nil ? nil : track.resolveStart) {
                card.add(layer)
            }
        }
        if (running && !compacting) || live.contains(.spinner) {
            card.open("spinner", frame: container)
            card.add(.media("activity.spinner", ActivityGeometry.spinnerFrame(icon: metrics.icon)))
        }

        for (index, (layout, frame)) in zip(item.stepLayouts, sections.steps).enumerated() {
            let origin = CGPoint(x: frame.minX + container.minX, y: frame.minY + container.minY)
            let group = "step.\(index)"
            card.open(group, frame: CGRect(origin: origin, size: frame.size), transition: "|fade/0.2",
                      keyframes: motion(group, appear: ActivityKeys.rise(since: clock, from: -6, move: 0.3, fade: 0.25 + (expandedNow ? 0.02 * Double(index) : 0))))
            addActivityStep(layout, time: item.stepTime(activity.steps[index], now: now), finished: activity.steps[index].finished,
                            index: index, width: frame.width, origin: origin, colors: colors,
                            keys: { motion($0, appear: ActivityKeys.rise(since: clock, from: -6, move: 0.25, fade: 0.2)) }, into: &card)
        }

        if persistent {
            track.present = present
            track.motions = track.motions.filter { present.contains($0.key) }
            track.expanded = item.isExpanded
            track.headline = activity.headline
            track.state = activity.state
            track.running = running
            track.banging = banging
            track.actionSymbol = buttons[0].symbol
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

    static func activityHeadlineStyle(_ item: ChatCompactActivityItem) -> (font: NSFont, color: NSColor) {
        let string = item.headlineLayout.attributedString
        let attributes = string.length > 0 ? string.attributes(at: 0, effectiveRange: nil) : [:]
        return (attributes[.font] as? NSFont ?? .medium(.text), attributes[.foregroundColor] as? NSColor ?? item.presentation.colors.text)
    }

    static func addActivityStep(_ layout: ChatCompactActivityItem.StepLayout, time: String, finished: Bool, index: Int, width: CGFloat, origin: CGPoint,
                                colors: ColorPalette, keys: (String) -> Keyframes?, into card: inout Self) {
        let groupOffset = ChatCompactActivityItem.groupOffset(layout)
        if let group = layout.group {
            addActivityText(group, at: ActivityGeometry.groupLabelOrigin(groupOffset: groupOffset, height: group.layoutSize.height), into: &card)
        }
        let header = ActivityGeometry.stepHeader(width: width, groupOffset: groupOffset)
        if layout.hasIO {
            card.add(.hover(header, color: colors.grayForeground.withAlphaComponent(0.5), radius: 6,
                            tooltip: layout.expanded ? L.chat.activityRowItemHideDetails : L.chat.activityRowItemShowWhatThisStepDid))
        }
        let icon = TextViewLayout(.initialize(string: layout.icon, color: colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
        icon.measure(width: 20)
        let timeLayout = TextViewLayout(.initialize(string: time, color: colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1)
        timeLayout.measure(width: 40)
        let mark = ChatInputChipsView.symbol(finished ? "checkmark" : "circle.fill", color: finished ? colors.text : colors.grayText, size: finished ? 9 : 5, weight: .bold)
        let chevron = layout.hasIO ? ChatInputChipsView.symbol(layout.expanded ? "chevron.down" : "chevron.right", color: colors.grayText, size: 8, weight: .semibold) : nil
        let chevronSize: CGSize? = layout.hasIO ? (chevron?.backingSize ?? .zero) : nil
        let line = ActivityGeometry.stepLine(header: header, icon: icon.layoutSize, title: layout.title.layoutSize, mark: mark?.backingSize ?? .zero,
                                             time: timeLayout.layoutSize, chevron: chevronSize)
        addActivityText(icon, at: line.icon, into: &card)
        addActivityText(layout.title, at: line.title, into: &card)
        addActivityText(timeLayout, at: line.time, into: &card)
        if let mark {
            card.add(.picture(mark, line.mark, flipped: false))
        }
        if let chevron, let frame = line.chevron {
            card.add(.picture(chevron, frame, flipped: false))
        }
        if let fraction = layout.fraction {
            let bar = ActivityGeometry.progress(width: width, groupOffset: groupOffset, fraction: fraction)
            card.open("step.\(index).bar", frame: CGRect(x: origin.x, y: origin.y, width: width, height: groupOffset + ActivityRow.stepHeight),
                      animation: (duration: 0.25, curve: "easeOut"))
            card.add(.fill(bar.track, colors.grayText.withAlphaComponent(0.18), radius: 1))
            card.add(.fill(bar.bar, colors.accent, radius: 1))
        }
        if layout.hasIO {
            card.region("step.\(index)", header)
            card.add(.tap(header, "step.\(index)"))
        }
        let blocks = ActivityGeometry.ioBlocks(width: width, groupOffset: groupOffset, input: layout.input.map { ChatCompactActivityItem.blockHeight($0) },
                                               output: layout.output.map { ChatCompactActivityItem.blockHeight($0) })
        for (part, title, text, frame) in [("input", L.chat.activityRowItemInput, layout.input, blocks.input), ("output", L.chat.activityRowItemOutput, layout.output, blocks.output)] {
            guard let text, let frame else { continue }
            card.open("step.\(index).\(part)", frame: CGRect(x: origin.x + frame.minX, y: origin.y + frame.minY, width: frame.width, height: frame.height),
                      transition: "|fade/0.2", keyframes: keys("step.\(index).\(part)"))
            let label = TextViewLayout(.initialize(string: title, color: colors.grayText, font: .medium(.small)), maximumNumberOfLines: 1)
            label.measure(width: .greatestFiniteMagnitude)
            let parts = ActivityGeometry.ioParts(CGRect(origin: .zero, size: frame.size), label: label.layoutSize)
            addActivityText(label, at: parts.label, into: &card)
            card.add(.fill(parts.box, colors.grayForeground.withAlphaComponent(0.6), radius: 8))
            addActivityText(text, at: parts.text, into: &card)
            card.role(text, .other, selectable: true)
        }
    }
}
