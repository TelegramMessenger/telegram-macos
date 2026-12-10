import AppKit
import QuartzCore
import TGUIKit
import TelegramCore
import NewsUI
import TelegramContext
import InputDataUI
import LoomCore
@_spi(LoomBench) import LoomUI

enum NewsReadingProgress {
    struct Geometry {
        let itemY: [Double]
        let heights: [Double]
        let postRows: [Int]
        let ordinals: [String: Int]
        let rowKeys: [Int]

        func pill(identity: String, fraction: Double) -> (top: Double, height: Double, row: Int)? {
            guard let ordinal = ordinals[identity], ordinal < postRows.count else { return nil }
            let row = postRows[ordinal]
            let next = ordinal + 1 < postRows.count ? postRows[ordinal + 1] : row
            guard row < itemY.count, next < itemY.count else { return nil }
            _ = next
            _ = fraction
            return (4 + itemY[row], heights[row] - 4, row)
        }
    }

    static func numbers(_ value: Value?) -> [Double] {
        (value?.asList ?? []).map { $0.asDouble ?? Double($0.asInt ?? 0) }
    }

    static func geometry(_ view: LoomView) -> Geometry? {
        let runtime = view.runtime
        let itemY = numbers(runtime.value(of: "itemY"))
        let postCount = runtime.value(of: "postCount")?.asInt ?? 0
        let list = runtime.value(of: "channelList")?.asList ?? []
        guard !itemY.isEmpty, postCount > 0, list.count == itemY.count else { return nil }
        var heights: [Double] = []
        var rowKeys: [Int] = []
        var postRows = [Int](repeating: 0, count: postCount)
        for (index, item) in list.enumerated() {
            guard case let .record(record) = item else {
                heights.append(50)
                rowKeys.append(-1)
                continue
            }
            heights.append(record["kind"]?.asString == "header" ? 30 : 50)
            rowKeys.append(record["rowKey"]?.asInt ?? -1)
            if record["kind"]?.asString == "channel", let first = record["first"]?.asInt, let last = record["last"]?.asInt, first >= 0, last < postCount, first <= last {
                for ordinal in first ... last {
                    postRows[ordinal] = index
                }
            }
        }
        var ordinals: [String: Int] = [:]
        if case let .list(identities)? = runtime.value(of: "postIdentities") {
            for (index, identity) in identities.enumerated() {
                if let key = identity.asString, ordinals[key] == nil {
                    ordinals[key] = index
                }
            }
        }
        return Geometry(itemY: itemY, heights: heights, postRows: postRows, ordinals: ordinals, rowKeys: rowKeys)
    }

    static func presentedRect(_ layer: CALayer, upTo stop: CALayer?) -> CGRect {
        let own = layer.presentation() ?? layer
        var rect = CGRect(origin: .zero, size: own.bounds.size)
        var current: CALayer? = layer
        while let model = current, model !== stop {
            let shown = model.presentation() ?? model
            let originX = shown.position.x - shown.bounds.width * shown.anchorPoint.x
            let originY = shown.position.y - shown.bounds.height * shown.anchorPoint.y
            rect.origin.x += originX - shown.bounds.origin.x
            rect.origin.y += originY - shown.bounds.origin.y
            current = model.superlayer
        }
        return rect
    }

    static func layer(of element: Element) -> CALayer? {
        if let layer = element.renderObject as? CALayer {
            return layer
        }
        if let view = element.renderObject as? NSView, let layer = view.layer {
            return layer
        }
        for child in element.children {
            if let layer = layer(of: child) {
                return layer
            }
        }
        return nil
    }

    struct Frame {
        var time: Double
        var phase: Int
        var model: Double
        var shown: Double
        var idealTop: Double?
        var idealHeight: Double?
        var idealOrdinal: Int?
        var idealFromModel: Double?
        var idealFraction: Double?
        var pillTop: Double?
        var pillHeight: Double?
        var pillWindow: Double?
        var fill: Double?
        var fillTop: Double?
        var pillAnimating = false
        var idealRow = -1
        var listModel: Double
        var listShown: Double
        var docOrdinal: Int
        var docFraction: Double
        var animating = false
        var railTrack: Double?
        var idealProgress: Double?
        var rowOut: Bool?
        var chip = false
    }

    static func runScript(host: NewsGateScene.NewsHost, clock: NewsGateClock, sign: Double) -> [Frame] {
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId),
              let home = bench.homeView, let channels = home.scrollElement(id: "channelsScroll"),
              let geometry = geometry(home) else { return [] }
        let readerContent = reader.scrollContentLayers(of: readerScroll).first
        let listContent = home.scrollContentLayers(of: channels).first
        func shownOffset(_ view: LoomView, _ scroll: Element, _ content: CALayer?) -> Double {
            let model = Double(scroll.scrollOffset.y)
            guard let content else { return model }
            let shown = content.presentation()?.position.y ?? content.position.y
            return sign > 0 ? -Double(shown) : model + sign * Double(content.position.y - shown)
        }
        var frames: [Frame] = []
        frames.reserveCapacity(2400)
        var phase = 0
        let started = CACurrentMediaTime()
        clock.onFrame = { now in
            let model = Double(readerScroll.scrollOffset.y)
            let shown = shownOffset(reader, readerScroll, readerContent)
            var frame = Frame(time: now - started, phase: phase, model: model, shown: shown, listModel: Double(channels.scrollOffset.y), listShown: shownOffset(home, channels, listContent),
                              docOrdinal: home.runtime.value(of: "readingOrdinal")?.asInt ?? -1, docFraction: home.runtime.value(of: "readingFraction")?.asDouble ?? 0)
            frame.animating = readerContent?.animationKeys()?.isEmpty == false
            if let point = bench.readingPoint(scrollOffsetY: CGFloat(shown)) {
                let fraction = point.fraction
                if let ideal = geometry.pill(identity: point.identity, fraction: fraction) {
                    frame.idealTop = ideal.top
                    frame.idealRow = ideal.row
                    frame.idealHeight = ideal.height
                    frame.idealOrdinal = point.ordinal
                    frame.idealFraction = fraction
                }
            }
            if let point = bench.readingPoint(scrollOffsetY: CGFloat(model)), let ideal = geometry.pill(identity: point.identity, fraction: point.fraction) {
                frame.idealFromModel = ideal.top
            }
            if let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) {
                let content = presentedRect(layer, upTo: listContent)
                frame.pillTop = Double(content.minY)
                frame.pillHeight = Double(content.height)
                frame.pillWindow = Double(presentedRect(layer, upTo: home.layer).minY)
                frame.pillAnimating = layer.animationKeys()?.isEmpty == false
            }
            if let fill = home.element(id: "news_reading_global"), let layer = fill.renderObject as? CALayer, let rail = home.element(id: "news_reading_rail") {
                frame.fill = Double((layer.presentation() ?? layer).bounds.height)
                frame.railTrack = Double(home.rect(of: rail).height)
            }
            if let ordinal = frame.idealOrdinal, let fraction = frame.idealFraction, !geometry.postRows.isEmpty {
                frame.idealProgress = min(1, (Double(ordinal) + min(1, max(0, fraction))) / Double(geometry.postRows.count))
            }
            if let pillWindow = frame.pillWindow, let pillHeight = frame.pillHeight {
                let list = home.rect(of: channels)
                let bottomInset = home.runtime.value(of: "bottomInset")?.asDouble ?? 0
                let middle = pillWindow + pillHeight / 2
                frame.rowOut = middle < Double(list.minY + channels.contentInsetTop) || middle > Double(list.maxY) - bottomInset
            }
            frame.chip = home.element(id: "news_reading_chip") != nil
            frames.append(frame)
        }
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            reader.scrollWheel(with: event, scrolling: readerScroll)
        }
        send(.began, 0)
        var last = CACurrentMediaTime()
        let steady = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            let now = CACurrentMediaTime()
            send(.changed, 800 * (now - last))
            last = now
        }
        RunLoop.main.add(steady, forMode: .common)
        NewsGateScene.spin(5)
        steady.invalidate()
        send(.ended, 0)
        NewsGateScene.spin(0.6)
        phase = 1
        send(.began, 0)
        last = CACurrentMediaTime()
        let swipeStart = last
        let fling = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
            let now = CACurrentMediaTime()
            if now - swipeStart < 0.08 {
                send(.changed, 6000 * (now - last))
                last = now
            } else {
                send(.ended, 0)
                timer.invalidate()
            }
        }
        RunLoop.main.add(fling, forMode: .common)
        NewsGateScene.spin(3)
        for (index, speed) in followSpeeds.enumerated() {
            phase = 2 + index
            let interval = 0.1
            let wheel = Timer(timeInterval: interval, repeats: true) { _ in
                send(.phaseless, speed * interval)
            }
            RunLoop.main.add(wheel, forMode: .common)
            NewsGateScene.spin(4)
            wheel.invalidate()
            NewsGateScene.spin(0.8)
        }
        phase = followSpeeds.count + 2
        for _ in 0 ..< 45 {
            send(.phaseless, 6)
            NewsGateScene.spin(1.0 / 30)
        }
        NewsGateScene.spin(0.5)
        if let screen = bench.homeScreen, let current = NewsReadingProgress.geometry(home) {
            let ordinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? 0
            let row = current.postRows.indices.contains(ordinal) ? current.postRows[ordinal] : 0
            let below = (row + 1 ..< current.rowKeys.count).filter { current.rowKeys[$0] >= 0 }
            if below.count >= 3 {
                _ = screen.handle("channel", [.int(current.rowKeys[below[2]])])
            }
            for index in 0 ..< 16 {
                _ = screen.handle("listHover", [.bool(index % 2 == 0)])
                home.updateNow()
                NewsGateScene.spin(0.04)
            }
        }
        NewsGateScene.spin(0.6)
        phase = followSpeeds.count + 3
        for _ in 0 ..< 15 {
            send(.phaseless, 50)
            NewsGateScene.spin(0.3)
        }
        NewsGateScene.spin(0.5)
        clock.onFrame = nil
        return frames
    }

    static let followSpeeds: [Double] = [50, 100, 166, 250]

    static func followSoak(host: NewsGateScene.NewsHost, clock: NewsGateClock) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.follow.soak")
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId),
              let home = bench.homeView, let screen = bench.homeScreen else {
            step.notes.append("no views")
            return step
        }
        var remainder = 0.0
        func wheel(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            reader.scrollWheel(with: event, scrolling: readerScroll)
        }
        func pillY() -> Double? {
            guard let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        func fling(_ speed: Double) {
            wheel(.began, 0)
            var last = CACurrentMediaTime()
            let start = last
            var done = false
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
                let now = CACurrentMediaTime()
                if now - start < 0.08 {
                    wheel(.changed, speed * (now - last))
                    last = now
                } else {
                    wheel(.ended, 0)
                    timer.invalidate()
                    done = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            _ = Measure.spin(until: { done }, timeout: 1)
        }
        var chipFrames = 0
        clock.onFrame = { _ in
            if home.element(id: "news_reading_chip") != nil { chipFrames += 1 }
        }
        var rests: [Double] = []
        var labels: [String] = []
        for delta in [3, -4, 5, -3, 7, -5] {
            guard let current = geometry(home) else { break }
            let ordinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? 0
            let row = current.postRows.indices.contains(ordinal) ? current.postRows[ordinal] : 0
            let channelRows = current.rowKeys.indices.filter { current.rowKeys[$0] >= 0 }
            guard let position = channelRows.firstIndex(where: { $0 >= row }) else { break }
            let target = channelRows[min(max(0, position + delta), channelRows.count - 1)]
            _ = screen.handle("channel", [.int(current.rowKeys[target])])
            NewsGateScene.spin(0.6)
            for _ in 0 ..< 30 {
                wheel(.phaseless, 16.6)
                NewsGateScene.spin(0.1)
            }
            NewsGateScene.spin(0.6)
            if let y = pillY() {
                rests.append(y)
                labels.append("jump\(delta):\(Int(y))")
            }
        }
        for speed in [6000.0, 9000, -6000] {
            fling(speed)
            NewsGateScene.spin(2.5)
            if let y = pillY() {
                rests.append(y)
                labels.append("fling\(Int(speed)):\(Int(y))")
            }
        }
        clock.onFrame = nil
        let reference = rests.first ?? 0
        let drift = rests.map { abs($0 - reference) }.max() ?? 0
        step.notes.append(labels.joined(separator: " "))
        step.set("rests", Double(rests.count))
        step.set("pillDriftMaxPt", drift)
        step.set("chipFrames", Double(chipFrames))
        step.set("gate", rests.count == 9 && chipFrames == 0 && drift <= 55 ? 1 : 0)
        return step
    }

    static func analyseFollow(_ frames: [Frame], phase: Int, name: String) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let list = frames.filter { $0.phase == phase }
        guard let first = list.first, list.count > 10 else {
            step.notes.append("no samples")
            return step
        }
        let settled = list.filter { $0.time - first.time > 0.5 }
        let pills = settled.compactMap(\.pillWindow)
        let pillRange = (pills.max() ?? 0) - (pills.min() ?? 0)
        let chipFrames = list.filter(\.chip).count
        var listBackSteps = 0
        var listMaxStep = 0.0
        for (previous, frame) in zip(list, list.dropFirst()) {
            let delta = frame.listShown - previous.listShown
            listMaxStep = max(listMaxStep, abs(delta))
            if delta < -0.25 { listBackSteps += 1 }
        }
        let readerMoved = (list.last?.shown ?? 0) - first.shown
        let listMoved = (list.last?.listShown ?? 0) - first.listShown
        step.set("readerMovedPt", readerMoved)
        step.set("listMovedPt", listMoved)
        step.set("pillWindowRangePt", pillRange)
        step.set("chipFrames", Double(chipFrames))
        step.set("listBackSteps", Double(listBackSteps))
        step.set("listMaxStepPt", listMaxStep)
        let afterJump = phase == followSpeeds.count + 3
        step.set("gate", chipFrames == 0 && pillRange <= 60 && listBackSteps == 0 && (afterJump ? listMoved > 10 : listMaxStep <= 4) ? 1 : 0)
        return step
    }

    static func analyse(_ frames: [Frame], phase: Int, name: String) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let list = frames.filter { $0.phase == phase }
        let paired = list.compactMap { f -> (Frame, Double, Double)? in
            guard let top = f.pillTop, let ideal = f.idealTop else { return nil }
            return (f, top, ideal)
        }
        guard paired.count > 3 else {
            step.notes.append("no samples")
            return step
        }
        let offsets = paired.map { $0.1 - $0.2 }.sorted()
        let constant = offsets[offsets.count / 2]
        var deviations: [Double] = []
        var previousDeviations: [Double] = []
        var behind = 0
        var comparable = 0
        var stallFrames = 0
        var run = 0
        var backSteps = 0
        var jumps = 0
        var rawSteps = 0
        var fillViolations = 0
        var fillDeviations: [Double] = []
        var fillTops: [Double] = []
        var fillStalls = 0
        var fillRun = 0
        var fillBoundary = 0.0
        var fillMaxStep = 0.0
        var listMoved = 0.0
        var listMaxStep = 0.0
        var listBackSteps = 0
        var chipLate = 0
        var chipStale = 0
        var chipFrames = 0
        var failures = 0
        var docStale = 0
        var leadMax = 0.0
        var followSecond = 0.0
        var followReversals = 0
        var followPixelReversals = 0
        var followFrames = 0
        var settleSnaps = 0
        var restMismatch = 0.0
        var hops = 0
        var rowChanges = 0
        for i in paired.indices {
            let (frame, top, ideal) = paired[i]
            let deviation = frame.pillAnimating ? 0 : abs(top - ideal - constant)
            deviations.append(deviation)
            if i > 0 {
                if frame.pillAnimating && !paired[i - 1].0.pillAnimating { hops += 1 }
                if frame.idealRow != paired[i - 1].0.idealRow { rowChanges += 1 }
            }
            if let fill = frame.fill, let progress = frame.idealProgress, let track = frame.railTrack {
                fillDeviations.append(abs(fill - max(3, track * progress)))
            }
            if let fillTop = frame.fillTop { fillTops.append(fillTop) }
            if deviation > 0.5 { failures += 1 }
            listMoved = max(listMoved, abs(frame.listShown - paired[0].0.listShown))
            if i > 0 {
                let listStep = frame.listShown - paired[i - 1].0.listShown
                listMaxStep = max(listMaxStep, abs(listStep))
                if phase == 0, listStep < -0.25 { listBackSteps += 1 }
            }
            if frame.chip { chipFrames += 1 }
            if i > 0, let out = frame.rowOut, let previousOut = paired[i - 1].0.rowOut {
                if out, previousOut, !frame.chip { chipLate += 1 }
                if !out, !previousOut, frame.chip { chipStale += 1 }
            }
            leadMax = max(leadMax, abs(frame.shown - frame.model))
            let resting = !frame.animating
            if resting, let fromModel = frame.idealFromModel { restMismatch = max(restMismatch, abs(top - fromModel - constant)) }
            guard i > 0 else { continue }
            let (previous, previousTop, previousIdeal) = paired[i - 1]
            if resting, previous.animating, abs((top - previousTop) - (ideal - previousIdeal)) > 0.5 { settleSnaps += 1 }
            let moved = abs(frame.shown - previous.shown) > 0.5
            if moved {
                comparable += 1
                let againstPrevious = abs(top - previousIdeal - constant)
                previousDeviations.append(againstPrevious)
                if againstPrevious + 0.1 < deviation { behind += 1 }
                if abs(top - previousTop) < 0.01 && abs((frame.pillHeight ?? 0) - (previous.pillHeight ?? 0)) < 0.01 {
                    run += 1
                    if run >= 2 { stallFrames += 1 }
                } else {
                    run = 0
                }
                let pillStep = top - previousTop
                let idealStep = ideal - previousIdeal
                if abs(pillStep) > 0.25, abs(idealStep) > 0.25, (pillStep > 0) != (idealStep > 0) { backSteps += 1 }
                if abs(pillStep) > 25, frame.idealOrdinal == previous.idealOrdinal { rawSteps += 1 }
                if abs(pillStep - idealStep) > 25 { jumps += 1 }
                if let fill = frame.fill, let previousFill = previous.fill, frame.idealOrdinal == previous.idealOrdinal, frame.shown > previous.shown, fill + 0.25 < previousFill { fillViolations += 1 }
                if let fill = frame.fill, let previousFill = previous.fill, let progress = frame.idealProgress, let previousProgress = previous.idealProgress, let track = frame.railTrack {
                    let idealStep = track * abs(progress - previousProgress)
                    if idealStep > 0.25, abs(fill - previousFill) < 0.01 {
                        fillRun += 1
                        if fillRun >= 2 { fillStalls += 1 }
                    } else {
                        fillRun = 0
                    }
                    fillMaxStep = max(fillMaxStep, abs(fill - previousFill))
                    if frame.idealOrdinal != previous.idealOrdinal {
                        fillBoundary = max(fillBoundary, abs(fill - previousFill))
                    }
                }
                if frame.docOrdinal == previous.docOrdinal && abs(frame.docFraction - previous.docFraction) < 0.0005 { docStale += 1 }
            } else {
                run = 0
            }
            if abs(frame.listShown - previous.listShown) > 0.25, i + 1 < paired.count, let y0 = previous.pillWindow, let y1 = frame.pillWindow, let y2 = paired[i + 1].0.pillWindow {
                followFrames += 1
                followSecond = max(followSecond, abs(y2 - 2 * y1 + y0))
                if abs(y1 - y0) > 0.25, abs(y2 - y1) > 0.25, (y1 - y0 > 0) != (y2 - y1 > 0) { followReversals += 1 }
                if abs(y1 - y0) > 0.5, abs(y2 - y1) > 0.5, (y1 - y0 > 0) != (y2 - y1 > 0) { followPixelReversals += 1 }
            }
        }
        step.set("frames", Double(paired.count))
        step.set("devMaxPt", deviations.max() ?? 0)
        step.set("devP95Pt", NewsGateScene.percentile(deviations, 0.95))
        step.set("framesOver0.5pt", Double(failures))
        step.set("devVsPrevFrameP95Pt", NewsGateScene.percentile(previousDeviations, 0.95))
        step.set("closerToPrevFrame", Double(behind))
        step.set("movingFrames", Double(comparable))
        step.set("constantOffsetPt", constant)
        step.set("stalledFrames", Double(stallFrames))
        step.set("backSteps", Double(backSteps))
        step.set("jumps", Double(jumps))
        step.set("rawSteps", Double(rawSteps))
        step.set("settleSnaps", Double(settleSnaps))
        step.set("restVsModelIdealMaxPt", restMismatch)
        step.set("fillBackSteps", Double(fillViolations))
        let fillTopMedian = fillTops.isEmpty ? 0 : fillTops.sorted()[fillTops.count / 2]
        let fillTopDrift = fillTops.map { abs($0 - fillTopMedian) }.max() ?? 0
        let fillDevMax = fillDeviations.max() ?? 0
        step.set("fillDevMaxPt", fillDevMax)
        step.set("fillTopDriftMaxPt", fillTopDrift)
        step.set("fillStalledFrames", Double(fillStalls))
        step.set("fillBoundaryErrMaxPt", fillBoundary)
        step.set("docStaleMovingFrames", Double(docStale))
        step.set("readerShownMinusModelMaxPt", leadMax)
        step.set("followFrames", Double(followFrames))
        step.set("followMaxSecondDiffPt", followSecond)
        step.set("followReversals", Double(followReversals))
        step.set("followPixelReversals", Double(followPixelReversals))
        step.set("pillHops", Double(hops))
        step.set("rowChanges", Double(rowChanges))
        step.set("railMaxStepPt", fillMaxStep)
        step.set("listMovedPt", listMoved)
        step.set("listMaxStepPt", listMaxStep)
        step.set("listBackSteps", Double(listBackSteps))
        step.set("chipFrames", Double(chipFrames))
        step.set("chipLateFrames", Double(chipLate))
        step.set("chipStaleFrames", Double(chipStale))
        step.set("gate", failures == 0 && hops <= rowChanges && fillViolations == 0 && fillDevMax <= 0.5 && fillStalls == 0 && (phase != 0 || (fillMaxStep <= 2 && fillBoundary <= 2)) && listMaxStep <= (phase == 0 ? 2 : 40) && listBackSteps == 0 && chipFrames == 0 ? 1 : 0)
        return step
    }

    static func layoutTop(_ host: NewsGateScene.NewsHost, identity: String) -> Double? {
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id),
              let key = bench.readerPostKeys(top: -.greatestFiniteMagnitude, bottom: .greatestFiniteMagnitude).first(where: { $0.identity == identity })?.key,
              let row = reader.element(id: "news_row_\(key)") else { return nil }
        return Double(reader.rect(of: row).minY - reader.rect(of: scroll).minY)
    }

    struct Reversals {
        var last: Double?
        var direction: Double = 0
        var count = 0
        var largest = 0.0

        mutating func add(_ value: Double) {
            defer { last = value }
            guard let last else { return }
            let step = value - last
            guard abs(step) > 1 else { return }
            let sign: Double = step > 0 ? 1 : -1
            if direction != 0, sign != direction {
                count += 1
                largest = max(largest, abs(step))
            }
            direction = sign
        }
    }

    static func calibrate(host: NewsGateScene.NewsHost) -> (sign: Double, note: String) {
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id),
              let content = reader.scrollContentLayers(of: scroll).first else { return (1, "no reader") }
        let before = Double(scroll.scrollOffset.y)
        reader.scroll(scroll, toOffset: CGFloat(before + 600), animated: true, duration: 0.5)
        NewsGateScene.spin(0.06)
        let model = Double(scroll.scrollOffset.y)
        let delta = Double(content.position.y - (content.presentation()?.position.y ?? content.position.y))
        NewsGateScene.spin(0.6)
        let plus = model + delta
        let minus = model - delta
        let sign: Double = abs(plus - before) <= abs(minus - before) ? 1 : -1
        return (sign, String(format: "calibration: before %.0f model %.0f layerDelta %.0f -> sign %+.0f", before, model, delta, sign))
    }

    static func jump(host: NewsGateScene.NewsHost, clock: NewsGateClock, sign: Double, name: String, targetIdentity: String) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id),
              let home = bench.homeView, let geometry = geometry(home), let homeOrdinal = geometry.ordinals[targetIdentity],
              homeOrdinal < geometry.postRows.count, let screen = bench.homeScreen else {
            step.notes.append("no target")
            return step
        }
        let rowKey = geometry.rowKeys[geometry.postRows[homeOrdinal]]
        let content = reader.scrollContentLayers(of: scroll).first
        let list = NewsGateScene.mainList(reader)
        func shown() -> Double {
            let model = Double(scroll.scrollOffset.y)
            guard let content else { return model }
            let presented = content.presentation()?.position.y ?? content.position.y
            return sign > 0 ? -Double(presented) : model + sign * Double(content.position.y - presented)
        }
        if ProcessInfo.processInfo.environment["NEWS_READING_NO_HOVER"] != "1" {
            _ = screen.handle("channelHover", [.int(rowKey), .bool(true)])
            NewsGateScene.spin(0.35)
        }
        let before = shown()
        let startRect = bench.readerRowRect(identity: targetIdentity)
        step.set("distancePt", startRect.map { abs(Double($0.minY) - before) } ?? -1)
        clock.reset()
        let cpu = Measure.mainCPU()
        var firstMotion: Double?
        var firstTarget: Double?
        var blankAtTarget = -1
        var lastReader = before
        var lastPill: Double?
        var readerStill = 0
        var pillStill = 0
        var readerLand: Double?
        var pillLand: Double?
        var avatarRelative: [Int: Double] = [:]
        var avatarDeviation = 0.0
        var overlayFrames = 0
        var targetAvatarY: Double?
        let readerHeight = Double(scroll.frame.height)
        func avatarY(_ key: Int, sticky: Bool) -> Double? {
            guard let element = reader.element(id: sticky ? "news_sticky_avatar_\(key)" : "news_post_avatar_slot_\(key)"), let layer = layer(of: element) else { return nil }
            return Double(presentedRect(layer, upTo: reader.layer).minY)
        }
        func rowY(_ key: Int) -> Double? {
            guard let element = reader.element(id: "news_row_\(key)"), let layer = layer(of: element) else { return nil }
            return Double(presentedRect(layer, upTo: reader.layer).minY)
        }
        func visibleAvatar(near identity: String) -> Double? {
            let offset = shown()
            let keys = bench.readerPostKeys(top: CGFloat(offset - readerHeight), bottom: CGFloat(offset + readerHeight))
            guard let target = keys.first(where: { $0.identity == identity }) else { return nil }
            if let own = avatarY(target.key, sticky: false) { return own }
            return keys.compactMap { avatarY($0.key, sticky: true) }.first
        }
        let started = CACurrentMediaTime()
        var readerTurns = Reversals()
        var listTurns = Reversals()
        var listLag = 0.0
        let channels = home.scrollElement(id: "channelsScroll")
        clock.onFrame = { now in
            let elapsed = (now - started) * 1000
            let offset = shown()
            readerTurns.add(offset)
            if let channels {
                let presented = Double(home.visualScrollOffset(of: channels).y)
                listTurns.add(presented)
                listLag = max(listLag, abs(presented - Double(channels.scrollOffset.y)))
            }
            let moving = firstMotion != nil && readerLand == nil
            if moving {
                let keys = bench.readerPostKeys(top: CGFloat(offset - readerHeight), bottom: CGFloat(offset + readerHeight))
                var overlay = false
                for entry in keys {
                    if avatarY(entry.key, sticky: true) != nil { overlay = true }
                    guard let avatar = avatarY(entry.key, sticky: false), let row = rowY(entry.key) else { continue }
                    let relative = avatar - row
                    if let first = avatarRelative[entry.key] {
                        avatarDeviation = max(avatarDeviation, abs(relative - first))
                    } else {
                        avatarRelative[entry.key] = relative
                    }
                    if entry.identity == targetIdentity { targetAvatarY = avatar }
                }
                if overlay { overlayFrames += 1 }
            }
            if firstMotion == nil, abs(offset - before) > 0.5 { firstMotion = elapsed }
            if firstTarget == nil, let rect = bench.readerRowRect(identity: targetIdentity) {
                let top = offset - Double(bench.readerInsetTop)
                let bottom = top + Double(scroll.frame.height)
                if Double(rect.maxY) > top && Double(rect.minY) < bottom {
                    firstTarget = elapsed
                    if let list {
                        blankAtTarget = NewsGateScene.unrealized(list, top: CGFloat(offset), bottom: CGFloat(offset) + scroll.frame.height).count
                    }
                    blankAtTarget += bench.placeholders(.reader).filter { Double($0.bottom) > offset && Double($0.top) < offset + Double(scroll.frame.height) }.count
                }
            }
            if abs(offset - lastReader) < 0.25 { readerStill += 1 } else { readerStill = 0; readerLand = nil }
            if readerStill == 1, firstMotion != nil, readerLand == nil { readerLand = elapsed }
            lastReader = offset
            var pillY: Double?
            if let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) {
                pillY = Double(presentedRect(layer, upTo: home.layer).minY)
            }
            if let pillY, let lastPill, abs(pillY - lastPill) < 0.25 { pillStill += 1 } else { pillStill = 0; pillLand = nil }
            if pillStill == 1, firstMotion != nil, pillLand == nil { pillLand = elapsed }
            lastPill = pillY
        }
        let handled = screen.handle("channel", [.int(rowKey)])
        let syncMs = (CACurrentMediaTime() - started) * 1000
        var waited = 0.0
        if let shots = ProcessInfo.processInfo.environment["NEWS_READING_SHOTS"] {
            let times = (ProcessInfo.processInfo.environment["NEWS_READING_SHOT_TIMES"] ?? "0.64").split(separator: ",").compactMap { Double($0) }.sorted()
            for time in times where time > waited {
                NewsGateScene.spin(time - waited)
                waited = time
                if let window = reader.window, let image = Shot.captureOnScreen(window) {
                    let url = URL(fileURLWithPath: shots).appendingPathComponent("\(name)-\(Int(time * 1000))ms.png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                    print("news-reading shot \(url.path)")
                }
            }
        }
        NewsGateScene.spin(max(0.1, 1.5 - waited))
        clock.onFrame = nil
        if let rect = bench.readerRowRect(identity: targetIdentity) {
            step.set("landTopPt", Double(rect.minY) - shown())
        }
        if let laid = layoutTop(host, identity: targetIdentity) {
            step.set("layoutTopPt", laid)
        }
        step.set("readerReversals", Double(readerTurns.count))
        step.set("readerReversalMaxPt", readerTurns.largest)
        step.set("listReversals", Double(listTurns.count))
        step.set("listReversalMaxPt", listTurns.largest)
        step.set("listModelVsShownMaxPt", listLag)
        step.set("avatarRowDeviationMaxPt", avatarDeviation)
        step.set("stickyOverlayMovingFrames", Double(overlayFrames))
        if let before = targetAvatarY, let after = visibleAvatar(near: targetIdentity) {
            step.set("landingAvatarStepPt", abs(after - before))
        } else {
            step.notes.append("no landing avatar")
        }
        let landedOrdinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? -1
        step.set("pillOnTarget", geometry.postRows.indices.contains(landedOrdinal) && geometry.postRows[landedOrdinal] == geometry.postRows[homeOrdinal] ? 1 : 0)
        let beforeRepeat = shown()
        _ = screen.handle("channel", [.int(rowKey)])
        NewsGateScene.spin(0.6)
        step.set("repeatMovedPt", abs(shown() - beforeRepeat))
        step.set("handled", handled ? 1 : 0)
        step.set("syncMs", syncMs)
        if let firstMotion { step.set("firstMotionMs", firstMotion) } else { step.notes.append("no motion") }
        if let firstTarget { step.set("firstTargetFrameMs", firstTarget) } else { step.notes.append("target never on screen") }
        step.set("blankRowsAtTargetFrame", Double(max(0, blankAtTarget)))
        if let readerLand { step.set("readerLandMs", readerLand) }
        if let pillLand { step.set("pillLandMs", pillLand) }
        if let readerLand, let pillLand { step.set("landGapMs", abs(readerLand - pillLand)) }
        NewsGateScene.summarize(&step, clock: clock, cpu: cpu, wall: CACurrentMediaTime() - started)
        step.set("framesOver16", Double(clock.intervals.filter { $0 > 16.7 }.count))
        let laid = layoutTop(host, identity: targetIdentity)
        let laidOk = laid.map { abs($0 - Double(bench.readerInsetTop) - 12) <= 2 || abs($0 - 12) <= 2 } == true
        step.set("gate", readerTurns.count == 0 && listTurns.count == 0 && laidOk ? 1 : 0)
        return step
    }

    static func visibleRows(_ host: NewsGateScene.NewsHost) -> (rows: Int, keys: [Int]) {
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else { return (0, []) }
        let viewport = reader.rect(of: scroll)
        let offset = Double(scroll.scrollOffset.y)
        let keys = bench.readerPostKeys(top: CGFloat(offset - Double(viewport.height)), bottom: CGFloat(offset + Double(viewport.height) * 2))
        var shown = 0
        var shownKeys: [Int] = []
        for entry in keys {
            guard let element = reader.element(id: "news_row_\(entry.key)"), let layer = layer(of: element) else { continue }
            let rect = presentedRect(layer, upTo: reader.layer)
            var opacity: Float = 1
            var current: CALayer? = layer
            while let item = current, item !== reader.layer {
                opacity *= (item.presentation() ?? item).opacity
                if (item.presentation() ?? item).isHidden { opacity = 0 }
                current = item.superlayer
            }
            if rect.intersects(viewport), opacity > 0.5, rect.height > 20 {
                shown += 1
                shownKeys.append(entry.key)
            }
        }
        return (shown, shownKeys)
    }

    static func farJump(host: NewsGateScene.NewsHost, clock: NewsGateClock, name: String, from: String, to: String) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) else {
            step.notes.append("no reader")
            return step
        }
        if !from.isEmpty {
            bench.jumpToPostForBench(identity: from)
            NewsGateScene.spin(1.5)
        }
        let startY = from.isEmpty ? scroll.scrollOffset.y : (bench.readerRowRect(identity: from)?.minY ?? 0)
        guard let target = bench.readerRowRect(identity: to) else {
            step.notes.append("no rows")
            return step
        }
        step.set("travelPt", Double(target.minY - startY))
        var blankFrames = 0
        var frames = 0
        var firstContent = -1.0
        var times: [Double] = []
        let shotsDir = ProcessInfo.processInfo.environment["NEWS_FAR_SHOTS"]
        clock.reset()
        let started = CACurrentMediaTime()
        let list = NewsGateScene.mainList(reader)
        var holeFrames = 0
        var maxHoles = 0
        var stubFrames = 0
        var maxStubs = 0
        func holes() -> (unrealized: Int, stubs: Int) {
            let offset = scroll.scrollOffset.y
            let unrealized = list.map { NewsGateScene.unrealized($0, top: offset, bottom: offset + scroll.frame.height).count } ?? 0
            let stubs = bench.placeholders(.reader).filter { $0.bottom > offset && $0.top < offset + scroll.frame.height }.count
            return (unrealized, stubs)
        }
        var readerTurns = Reversals()
        var listTurns = Reversals()
        let channels = bench.homeView?.scrollElement(id: "channelsScroll")
        clock.onFrame = { now in
            frames += 1
            readerTurns.add(Double(reader.visualScrollOffset(of: scroll).y))
            if let home = bench.homeView, let channels { listTurns.add(Double(home.visualScrollOffset(of: channels).y)) }
            let rows = visibleRows(host).rows
            times.append(now - started)
            if rows == 0 {
                blankFrames += 1
            } else if firstContent < 0 {
                firstContent = now - started
            }
            if now - started > 0.3 {
                let found = holes()
                if found.unrealized > 0 { holeFrames += 1 }
                if found.stubs > 0 { stubFrames += 1 }
                maxHoles = max(maxHoles, found.unrealized)
                maxStubs = max(maxStubs, found.stubs)
            }
        }
        bench.jumpToPostForBench(identity: to)
        var waited = 0.0
        if let shotsDir {
            for time in [0.1, 0.3, 0.5, 0.8, 1.2] {
                NewsGateScene.spin(time - waited)
                waited = time
                if let window = reader.window, let image = Shot.captureOnScreen(window) {
                    let url = URL(fileURLWithPath: shotsDir).appendingPathComponent("\(name)-\(Int(time * 1000))ms.png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
        NewsGateScene.spin(max(0.1, 1.5 - waited))
        clock.onFrame = nil
        let landed = bench.readerRowRect(identity: to).map { Double($0.minY - scroll.scrollOffset.y) }
        let laid = layoutTop(host, identity: to)
        if let laid { step.set("layoutTopPt", laid) }
        let visible = visibleRows(host)
        step.set("readerReversals", Double(readerTurns.count))
        step.set("readerReversalMaxPt", readerTurns.largest)
        step.set("listReversals", Double(listTurns.count))
        step.set("listReversalMaxPt", listTurns.largest)
        step.set("blankFrames", Double(blankFrames))
        step.set("frames", Double(frames))
        step.set("firstContentMs", firstContent * 1000)
        step.set("landTopPt", landed ?? -1)
        step.set("visibleRowsAfter", Double(visible.rows))
        step.set("unrealizedFrames", Double(holeFrames))
        step.set("maxUnrealized", Double(maxHoles))
        step.set("stubFrames", Double(stubFrames))
        step.set("maxStubs", Double(maxStubs))
        let after = holes()
        let offsetNow = scroll.scrollOffset.y
        for entry in bench.readerPostKeys(top: offsetNow - 200, bottom: offsetNow + scroll.frame.height) {
            var parts: [String] = []
            for prefix in ["news_row_", "news_post_", "news_post_block_"] {
                guard let element = reader.element(id: "\(prefix)\(entry.key)") else {
                    parts.append("\(prefix)missing")
                    continue
                }
                guard let layer = layer(of: element) else {
                    parts.append("\(prefix)nolayer")
                    continue
                }
                let shown = layer.presentation() ?? layer
                let rect = presentedRect(layer, upTo: reader.layer)
                parts.append(String(format: "%@ o%.2f/%.2f y%.0f h%.0f anim[%@] hidden%d", prefix, layer.opacity, shown.opacity, rect.minY, rect.height, (layer.animationKeys() ?? []).joined(separator: ","), layer.isHidden ? 1 : 0))
            }
            step.notes.append("\(entry.key) \(entry.identity): " + parts.joined(separator: " | "))
        }
        func layerless() -> [Int] {
            let offset = scroll.scrollOffset.y
            return bench.readerPostKeys(top: offset, bottom: offset + scroll.frame.height).compactMap { entry in
                guard let element = reader.element(id: "news_row_\(entry.key)") else { return nil }
                return layer(of: element) == nil ? entry.key : nil
            }
        }
        let layerlessAfter = layerless()
        step.set("layerlessRows", Double(layerlessAfter.count))
        if !layerlessAfter.isEmpty {
            reader.updateNow()
            NewsGateScene.spin(0.05)
            let afterUpdate = layerless()
            reader.scroll(scroll, toOffset: scroll.scrollOffset.y + 1, animated: false)
            NewsGateScene.spin(0.05)
            let afterScroll = layerless()
            reader.scroll(scroll, toOffset: scroll.scrollOffset.y - 1, animated: false)
            NewsGateScene.spin(0.05)
            step.notes.append("layerless \(layerlessAfter) afterUpdateNow \(afterUpdate) afterScroll1 \(afterScroll)")
            if let list {
                step.notes.append("created \(list.createdRange) rendered \(list.renderedRange) rows \(list.rowCount)")
            }
        }
        step.set("unrealizedAfter", Double(after.unrealized))
        step.set("stubsAfter", Double(after.stubs))
        let laidOk = laid.map { abs($0 - Double(bench.readerInsetTop) - 12) <= 2 || abs($0 - 12) <= 2 } == true
        step.set("gate", readerTurns.count == 0 && listTurns.count == 0 && blankFrames == 0 && holeFrames == 0 && stubFrames == 0 && layerlessAfter.isEmpty && visible.rows > 0 && laidOk && landed.map { abs($0 - Double(bench.readerInsetTop) - 12) <= 2 || abs($0 - 12) <= 2 } == true ? 1 : 0)
        return step
    }

    static func sidebarFirstFrames(_ name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, expected: Double? = nil, action: () -> Void) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        let bench = host.bench
        var shown: [Double] = []
        var models: [Double] = []
        var pillAnimatingFrames = 0
        var pillVisibleFirst = -1.0
        var pillNote = ""
        var frameIndex = 0
        clock.onFrame = { _ in
            guard let home = bench.homeView, let scroll = home.scrollElement(id: "channelsScroll") else { return }
            frameIndex += 1
            shown.append(Double(home.visualScrollOffset(of: scroll).y))
            models.append(Double(scroll.scrollOffset.y))
            if let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill), let keys = layer.animationKeys(), !keys.isEmpty {
                pillAnimatingFrames += 1
                if pillNote.isEmpty {
                    let runtime = home.runtime
                    pillNote = String(format: "pill animating from frame %d keys %@ model y %.1f shown y %.1f row %d snap %@ channelsSnap %@ ordinal %d", frameIndex, keys.joined(separator: ","), layer.position.y, (layer.presentation() ?? layer).position.y, runtime.value(of: "readingRow")?.asInt ?? -9, runtime.value(of: "readingSnap")?.isTruthy == true ? "yes" : "no", runtime.value(of: "channelsSnap")?.isTruthy == true ? "yes" : "no", runtime.value(of: "readingOrdinal")?.asInt ?? -9)
                }
            }
            if pillVisibleFirst < 0, let track = home.element(id: "news_reading_track"), let layer = layer(of: track) {
                pillVisibleFirst = Double((layer.presentation() ?? layer).opacity)
            }
        }
        action()
        NewsGateScene.spin(2.0)
        clock.onFrame = nil
        guard let first = shown.first, let final = models.last else {
            step.notes.append("no channel list frames")
            return step
        }
        var moves = 0
        for index in shown.indices.dropFirst() where abs(shown[index] - shown[index - 1]) > 0.5 {
            moves += 1
        }
        step.set("frames", Double(shown.count))
        step.set("firstOffset", first)
        step.set("finalOffset", final)
        step.set("firstVsFinalPt", abs(first - final))
        step.set("movedFrames", Double(moves))
        step.set("pillAnimatingFrames", Double(pillAnimatingFrames))
        step.set("trackOpacityFirst", pillVisibleFirst)
        if !pillNote.isEmpty {
            step.notes.append(pillNote)
        }
        var pass = abs(first - final) <= 1 && moves == 0 && pillAnimatingFrames == 0
        if let expected {
            step.set("finalVsExpectedPt", abs(final - expected))
            pass = pass && abs(final - expected) <= 1
        }
        step.set("gate", pass ? 1 : 0)
        return step
    }

    static func sidebarOpen(host: NewsGateScene.NewsHost, root: NSView, clock: NewsGateClock, identities: [String], spare: [EngineFeedEntry], report: (NewsGateStep) -> Void) {
        let bench = host.bench
        bench.jumpToPostForBench(identity: identities[identities.count * 3 / 4])
        NewsGateScene.spin(1.5)
        guard let home = bench.homeView, let scroll = home.scrollElement(id: "channelsScroll") else { return }
        _ = scroll
        autoreleasepool { host.detach() }
        NewsGateScene.spin(0.5)
        report(sidebarFirstFrames("sidebar.open.return", host: host, clock: clock) {
            host.attach(to: root)
        })
        NewsGateScene.spin(0.5)
        report(sidebarOpenAfterHiddenUpdate(host: host, root: root, clock: clock, spare: spare))
        NewsGateScene.spin(0.5)
        report(sidebarFirstFrames("sidebar.tab.added", host: host, clock: clock) {
            _ = bench.selectTab(1)
        })
        report(sidebarFirstFrames("sidebar.tab.back", host: host, clock: clock) {
            _ = bench.selectTab(0)
        })
        guard ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD"] == "1" else { return }
        let delay = Double(ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD_DELAY"] ?? "") ?? 180
        autoreleasepool { host.detach() }
        NewsGateScene.spin(delay + 1.5)
        let unloaded = bench.isUnloaded
        var step = sidebarFirstFrames("sidebar.open.afterUnload", host: host, clock: clock) {
            _ = bench.wake()
            host.attach(to: root)
        }
        step.set("unloaded", unloaded ? 1 : 0)
        report(step)
    }

    static func sidebarOpenAfterHiddenUpdate(host: NewsGateScene.NewsHost, root: NSView, clock: NewsGateClock, spare: [EngineFeedEntry]) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.open.afterHiddenUpdate")
        let bench = host.bench
        guard spare.count >= 95 else {
            step.notes.append("no spare posts")
            return step
        }
        bench.prependForYou(Array(spare.dropFirst(80).prefix(15)))
        let rowsBefore = bench.homeView?.runtime.value(of: "rows0")
        _ = Measure.spin(until: { bench.homeView?.runtime.value(of: "rows0") != rowsBefore }, timeout: 1)
        NewsGateScene.spin(0.05)
        autoreleasepool { host.detach() }
        NewsGateScene.spin(2.0)
        func firstPostAvatar(_ rows: Value?) -> String? {
            guard case let .list(items)? = rows else { return nil }
            for item in items {
                guard case let .record(fields) = item, let kind = fields["kind"]?.asString, kind == "post" || kind == "stub", fields["identity"]?.asString != nil else { continue }
                return fields["avatar"]?.asString
            }
            return nil
        }
        func firstChannelAvatar(_ list: Value?) -> String? {
            guard case let .list(items)? = list else { return nil }
            for item in items {
                guard case let .record(fields) = item, fields["kind"]?.asString == "channel" else { continue }
                return fields["avatar"]?.asString
            }
            return nil
        }
        let runtimeBefore = bench.homeView?.runtime
        let staleBeforeOpen = firstPostAvatar(runtimeBefore?.value(of: "rows0")) != firstChannelAvatar(runtimeBefore?.value(of: "channelList"))
        var frames = 0
        var staleFrames = 0
        var pillHiddenFrames = 0
        var note = ""
        clock.onFrame = { _ in
            guard let home = bench.homeView, home.window != nil else { return }
            frames += 1
            let runtime = home.runtime
            let rowsTop = firstPostAvatar(runtime.value(of: "rows0"))
            let listTop = firstChannelAvatar(runtime.value(of: "channelList"))
            if rowsTop == nil || rowsTop != listTop {
                staleFrames += 1
                if note.isEmpty {
                    note = "frame \(frames): rows top \(rowsTop ?? "nil") list top \(listTop ?? "nil")"
                }
            }
            if (runtime.value(of: "readingRow")?.asInt ?? -1) < 0 {
                pillHiddenFrames += 1
            }
        }
        host.attach(to: root)
        NewsGateScene.spin(1.0)
        clock.onFrame = nil
        if !note.isEmpty {
            step.notes.append(note)
        }
        step.set("staleBeforeOpen", staleBeforeOpen ? 1 : 0)
        step.set("frames", Double(frames))
        step.set("staleFrames", Double(staleFrames))
        step.set("pillHiddenFrames", Double(pillHiddenFrames))
        step.set("gate", frames > 0 && staleFrames == 0 && pillHiddenFrames == 0 ? 1 : 0)
        return step
    }

    static func sidebarDetach(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.detach")
        let bench = host.bench
        guard let home = bench.homeView, let screen = bench.homeScreen, let channels = home.scrollElement(id: "channelsScroll"),
              let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: id) else {
            step.notes.append("no views")
            return step
        }
        bench.jumpToPostForBench(identity: identities[identities.count / 2])
        NewsGateScene.spin(1.0)
        let attachedOffset = Double(channels.scrollOffset.y)
        if let wheel = LabWheel.event(.phaseless, dy: Int32(min(channels.scrollOffset.y, 2000))) {
            home.scrollWheel(with: wheel, scrolling: channels)
        }
        NewsGateScene.spin(0.3)
        let detachedOffset = Double(channels.scrollOffset.y)
        func chipShown() -> Bool {
            guard let edge = home.runtime.value(of: "readingEdge") else { return false }
            return edge != .null
        }
        let chipAfterDetach = chipShown()
        var movedWhileDetached = 0.0
        clock.onFrame = { _ in
            movedWhileDetached = max(movedWhileDetached, abs(Double(channels.scrollOffset.y) - detachedOffset))
        }
        for _ in 0 ..< 40 {
            reader.scroll(readerScroll, toOffset: readerScroll.scrollOffset.y + 6, animated: false)
            NewsGateScene.spin(1.0 / 60)
        }
        clock.onFrame = nil
        _ = screen.handle("revealReading", [])
        NewsGateScene.spin(0.6)
        let chipAfterReveal = chipShown()
        let revealed = Double(channels.scrollOffset.y)
        for _ in 0 ..< 60 {
            reader.scroll(readerScroll, toOffset: readerScroll.scrollOffset.y + 12, animated: false)
            NewsGateScene.spin(1.0 / 60)
        }
        let followsAgain = abs(Double(channels.scrollOffset.y) - revealed) > 0.5
        step.set("attachedOffset", attachedOffset)
        step.set("detachedOffset", detachedOffset)
        step.set("revealedOffset", revealed)
        step.set("chipAfterDetach", chipAfterDetach ? 1 : 0)
        step.set("movedWhileDetachedPt", movedWhileDetached)
        step.set("chipAfterReveal", chipAfterReveal ? 1 : 0)
        step.set("reattached", followsAgain ? 1 : 0)
        step.set("gate", chipAfterDetach && movedWhileDetached <= 0.5 && !chipAfterReveal && followsAgain ? 1 : 0)
        return step
    }

    static func pillOnRow(host: NewsGateScene.NewsHost, tab: Int) -> NewsGateStep {
        var step = NewsGateStep(name: tab == 1 ? "sidebar.pill.added" : "sidebar.pill.foryou")
        let bench = host.bench
        guard let home = bench.homeView, let channels = home.scrollElement(id: "channelsScroll"),
              let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId) else {
            step.notes.append("no views")
            return step
        }
        if tab != 0 {
            _ = bench.selectTab(tab)
            NewsGateScene.spin(1.2)
        }
        func check() -> (pill: Double, height: Double, headers: Int)? {
            guard let list = home.runtime.value(of: "channelList")?.asList, let row = home.runtime.value(of: "readingRow")?.asInt, list.indices.contains(row),
                  case let .record(fields) = list[row], let key = fields["key"]?.asString,
                  let rowElement = home.element(id: "channel_\(key)"), let pill = home.element(id: "news_reading_pill"),
                  let listHeight = home.runtime.value(of: "listHeight")?.asDouble else { return nil }
            let bottomInset = home.runtime.value(of: "bottomInset")?.asDouble ?? 0
            let headers = list.filter { item in
                if case let .record(fields) = item { return fields["kind"]?.asString == "header" }
                return false
            }.count
            return (abs(Double(home.rect(of: pill).minY - home.rect(of: rowElement).minY)), abs(Double(channels.contentSize.height - channels.contentInsetTop) - bottomInset - 12 - listHeight), headers)
        }
        var pillError = 0.0
        var heightError = 0.0
        var samples = 0
        var headers = 0
        for _ in 0 ..< 12 {
            if let event = LabWheel.event(.phaseless, dy: -180) {
                reader.scrollWheel(with: event, scrolling: readerScroll)
            }
            NewsGateScene.spin(0.4)
            if let result = check() {
                samples += 1
                pillError = max(pillError, result.pill)
                heightError = max(heightError, result.height)
                headers = result.headers
            }
        }
        if tab != 0 {
            _ = bench.selectTab(0)
            NewsGateScene.spin(1.2)
        }
        step.set("samples", Double(samples))
        step.set("headers", Double(headers))
        step.set("pillVsRowMaxPt", pillError)
        step.set("contentVsGeometryMaxPt", heightError)
        step.set("gate", samples > 0 && pillError <= 1 && heightError <= 1 ? 1 : 0)
        return step
    }

    static func holdRelease(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "jump.holdRelease")
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId), identities.count > 120 else {
            step.notes.append("no reader")
            return step
        }
        bench.jumpToPostForBench(identity: identities[110])
        NewsGateScene.spin(0.24 + 0.3)
        let before = Double(reader.visualScrollOffset(of: readerScroll).y)
        var frames = 0
        var movedAt = -1
        clock.onFrame = { _ in
            frames += 1
            if movedAt < 0, Double(reader.visualScrollOffset(of: readerScroll).y) - before > 100 {
                movedAt = frames
            }
        }
        if let wheel = LabWheel.event(.phaseless, dy: -200) {
            reader.scrollWheel(with: wheel, scrolling: readerScroll)
        }
        NewsGateScene.spin(0.3)
        clock.onFrame = nil
        let after = Double(reader.visualScrollOffset(of: readerScroll).y)
        step.set("movedPt", after - before)
        step.set("framesToMove", Double(movedAt))
        step.set("gate", after - before > 150 && movedAt >= 0 && movedAt <= 3 ? 1 : 0)
        return step
    }

    static func clickDuringFling(host: NewsGateScene.NewsHost, clock: NewsGateClock, down: Bool) -> NewsGateStep {
        var step = NewsGateStep(name: down ? "jump.duringFling.down" : "jump.duringFling.up")
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId),
              let home = bench.homeView, let screen = bench.homeScreen, let current = geometry(home) else {
            step.notes.append("no views")
            return step
        }
        let sign: Double = down ? 1 : -1
        var remainder = 0.0
        func wheel(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            reader.scrollWheel(with: event, scrolling: readerScroll)
        }
        wheel(.began, 0)
        var last = CACurrentMediaTime()
        let start = last
        while CACurrentMediaTime() - start < 0.1 {
            NewsGateScene.spin(1.0 / 120)
            let now = CACurrentMediaTime()
            wheel(.changed, sign * 4000 * (now - last))
            last = now
        }
        wheel(.ended, 0)
        wheel(.momentumBegan, sign * 30)
        let momentumStart = CACurrentMediaTime()
        while CACurrentMediaTime() - momentumStart < 0.3 {
            NewsGateScene.spin(1.0 / 60)
            wheel(.momentumChanged, sign * 40)
        }
        let ordinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? 0
        let row = current.postRows.indices.contains(ordinal) ? current.postRows[ordinal] : 0
        let channelRows = current.rowKeys.indices.filter { current.rowKeys[$0] >= 0 }
        guard let position = channelRows.firstIndex(where: { $0 >= row }) else {
            step.notes.append("no channel rows")
            return step
        }
        let target = channelRows[min(max(0, position + (down ? 6 : -6)), channelRows.count - 1)]
        guard case let .record(fields)? = home.runtime.value(of: "channelList")?.asList?[target], let identities = fields["identities"]?.asList, let identity = identities.first?.asString else {
            step.notes.append("no target")
            return step
        }
        _ = screen.handle("channel", [.int(current.rowKeys[target])])
        let clickTime = CACurrentMediaTime()
        while CACurrentMediaTime() - clickTime < 0.5 {
            NewsGateScene.spin(1.0 / 60)
            wheel(.momentumChanged, sign * 30)
        }
        wheel(.momentumEnded, 0)
        NewsGateScene.spin(0.6)
        let laid = layoutTop(host, identity: identity)
        step.set("layoutTopPt", laid ?? -1)
        step.set("gate", laid.map { abs($0 - Double(bench.readerInsetTop) - 12) <= 2 || abs($0 - 12) <= 2 } == true ? 1 : 0)
        return step
    }

    static func readerFiles(host: NewsGateScene.NewsHost, clock: NewsGateClock) -> NewsGateStep {
        var step = NewsGateStep(name: "reader.files")
        let bench = host.bench
        let posts = bench.readerFilePosts()
        guard posts.count >= 5, let reader = bench.loomView(.reader) else {
            step.notes.append("file posts \(posts.count)")
            step.set("posts", Double(posts.count))
            return step
        }
        var landedOff = 0
        var missingExpanded = 0
        var missingCompact = 0
        var overflow = 0
        var blankFrames = 0
        var rows = 0
        func check(_ post: (key: Int, identity: String, files: Int), expanded: Bool) {
            let block = reader.element(id: "news_post_block_\(post.key)").map { reader.rect(of: $0) }
            guard let files = reader.element(id: "news_post_files_\(post.key)") else {
                if expanded { missingExpanded += 1 } else { missingCompact += 1 }
                step.notes.append("\(expanded ? "expanded" : "compact") \(post.identity): no files element")
                return
            }
            let frame = reader.rect(of: files)
            if let block, frame.maxY > block.maxY + 0.5 {
                overflow += 1
                step.notes.append(String(format: "%@ %@: files bottom %.1f below block %.1f", expanded ? "expanded" : "compact", post.identity, frame.maxY, block.maxY))
            }
            if expanded {
                rows += (0 ..< post.files).filter { reader.element(id: "news_post_file_\(post.key)_\($0)") != nil }.count
            }
        }
        clock.onFrame = { _ in
            if visibleRows(host).rows == 0 {
                blankFrames += 1
            }
        }
        for post in posts.prefix(6) {
            bench.jumpToPostForBench(identity: post.identity)
            NewsGateScene.spin(1.4)
            if let laid = layoutTop(host, identity: post.identity), abs(laid - Double(bench.readerInsetTop) - 12) > 2 && abs(laid - 12) > 2 {
                landedOff += 1
                step.notes.append(String(format: "%@ landed at %.1f", post.identity, laid))
            }
            check(post, expanded: true)
        }
        let expandedRows = rows
        var thumbs = 0
        for post in posts.prefix(6) where reader.element(id: "news_post_file_thumb_\(post.key)_0") != nil {
            thumbs += 1
        }
        var downloadShown = false
        var downloadCancelled = false
        var quickLooks = 0
        if let post = posts.first {
            AppActions.register(.newsQuickLook) { _, _ in
                quickLooks += 1
            }
            bench.jumpToPostForBench(identity: post.identity)
            NewsGateScene.spin(1.2)
            bench.readerMenuPick(key: post.key, action: "file:0")
            NewsGateScene.spin(0.6)
            bench.readerFileProgress(key: post.key, index: 0, progress: 0.4)
            NewsGateScene.spin(0.4)
            downloadShown = reader.element(id: "news_post_file_progress_\(post.key)_0") != nil && reader.element(id: "news_post_file_ring_\(post.key)_0") != nil
            bench.readerFileProgress(key: post.key, index: 0, progress: nil)
            NewsGateScene.spin(0.4)
            downloadCancelled = reader.element(id: "news_post_file_progress_\(post.key)_0") == nil
        }
        step.set("quickLooks", Double(quickLooks))
        if let post = posts.first {
            bench.jumpToPostForBench(identity: post.identity)
            NewsGateScene.spin(1.2)
            bench.setMode(expanded: false)
            NewsGateScene.spin(1.2)
            for compact in bench.readerFilePosts().prefix(6) where reader.element(id: "news_post_block_\(compact.key)") != nil {
                check(compact, expanded: false)
            }
            bench.setMode(expanded: true)
            NewsGateScene.spin(1.2)
        }
        clock.onFrame = nil
        step.set("posts", Double(posts.count))
        step.set("fileRows", Double(expandedRows))
        step.set("landedOff", Double(landedOff))
        step.set("missingExpanded", Double(missingExpanded))
        step.set("missingCompact", Double(missingCompact))
        step.set("overflow", Double(overflow))
        step.set("blankFrames", Double(blankFrames))
        step.set("thumbs", Double(thumbs))
        step.set("downloadShown", downloadShown ? 1 : 0)
        step.set("downloadCancelled", downloadCancelled ? 1 : 0)
        step.set("gate", landedOff == 0 && missingExpanded == 0 && missingCompact == 0 && overflow == 0 && blankFrames == 0 && expandedRows > 0 && thumbs > 0 && downloadShown && downloadCancelled && quickLooks == 1 ? 1 : 0)
        return step
    }

    static func sidebarPrependLarge(host: NewsGateScene.NewsHost, clock: NewsGateClock, spare: [EngineFeedEntry]) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.prepend.large")
        let bench = host.bench
        let identities = bench.readerPostIdentities()
        guard let home = bench.homeView, let channels = home.scrollElement(id: "channelsScroll"), spare.count >= 153, identities.count > 200 else {
            step.notes.append("no views or spare posts")
            return step
        }
        func pillY() -> Double? {
            guard let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        func rowY(_ key: String) -> Double? {
            guard let row = home.element(id: "channel_\(key)"), let layer = layer(of: row) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        func readingKey() -> String? {
            guard let list = home.runtime.value(of: "channelList")?.asList, let row = home.runtime.value(of: "readingRow")?.asInt, list.indices.contains(row),
                  case let .record(fields) = list[row] else { return nil }
            return fields["key"]?.asString
        }
        bench.jumpToPostForBench(identity: identities[150])
        NewsGateScene.spin(1.5)
        guard let list = home.runtime.value(of: "channelList")?.asList, let row = home.runtime.value(of: "readingRow")?.asInt, list.indices.contains(row),
              case let .record(fields) = list[row], let key = fields["key"]?.asString else {
            step.notes.append("no reading row")
            return step
        }
        let versionBefore = home.runtime.value(of: "channelsVersion")?.asInt ?? -1
        let positionBefore = home.scrollPosition(of: channels)
        var positionDev = 0.0
        var positionKeyChanges = 0
        let pillBefore = pillY()
        let rowBefore = rowY(key)
        var pillDev = 0.0
        var rowDev = 0.0
        var missing = 0
        var movedFrames = 0
        var note = ""
        var rowNote = ""
        var frames = 0
        clock.onFrame = { _ in
            frames += 1
            let shown = Double(home.visualScrollOffset(of: channels).y)
            let version = home.runtime.value(of: "channelsVersion")?.asInt ?? -1
            if let before = pillBefore, let now = pillY() {
                let dev = abs(now - before)
                if dev > 0.5 {
                    movedFrames += 1
                }
                if dev > pillDev {
                    pillDev = dev
                    note = String(format: "frame %d pill %.1f -> %.1f list %.1f v %d", frames, before, now, shown, version)
                }
            }
            if let before = positionBefore, let now = home.scrollPosition(of: channels) {
                if now.key == before.key {
                    positionDev = max(positionDev, Double(abs(now.offset - before.offset)))
                } else {
                    positionKeyChanges += 1
                }
            }
            if let before = rowBefore, let current = readingKey(), let now = rowY(current) {
                let dev = abs(now - before)
                if dev > rowDev {
                    rowDev = dev
                    rowNote = String(format: "frame %d row %@ -> %@ %.1f -> %.1f list %.1f v %d", frames, key, current, before, now, shown, version)
                }
            } else {
                missing += 1
            }
        }
        bench.prependForYou(Array(spare.dropFirst(95).prefix(58)))
        NewsGateScene.spin(1.5)
        clock.onFrame = nil
        let versionAfter = home.runtime.value(of: "channelsVersion")?.asInt ?? -1
        if !note.isEmpty {
            step.notes.append(note)
        }
        if !rowNote.isEmpty {
            step.notes.append(rowNote)
        }
        step.set("versionChanged", versionAfter != versionBefore ? 1 : 0)
        step.set("pillDevPt", pillDev)
        step.set("rowDevPt", rowDev)
        step.set("rowMissingFrames", Double(missing))
        step.set("pillMovedFrames", Double(movedFrames))
        step.set("firstRowDevPt", positionDev)
        step.set("firstRowKeyChanges", Double(positionKeyChanges))
        step.set("gate", versionAfter != versionBefore && positionBefore != nil && pillDev <= 1 && movedFrames == 0 && positionDev <= 1 && positionKeyChanges == 0 ? 1 : 0)
        return step
    }

    static func sidebarPrepend(host: NewsGateScene.NewsHost, clock: NewsGateClock, spare: [EngineFeedEntry]) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.prepend")
        let bench = host.bench
        let identities = bench.readerPostIdentities()
        guard let home = bench.homeView, let channels = home.scrollElement(id: "channelsScroll"), spare.count >= 80, identities.count > 220 else {
            step.notes.append("no views or spare posts")
            return step
        }
        func pillY() -> Double? {
            guard let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        func rowY(_ key: String) -> Double? {
            guard let row = home.element(id: "channel_\(key)"), let layer = layer(of: row) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        func readingKey() -> String? {
            guard let list = home.runtime.value(of: "channelList")?.asList, let row = home.runtime.value(of: "readingRow")?.asInt, list.indices.contains(row),
                  case let .record(fields) = list[row] else { return nil }
            return fields["key"]?.asString
        }
        func firstVisibleKey() -> String? {
            guard let list = home.runtime.value(of: "channelList")?.asList, let tops = home.runtime.value(of: "itemY")?.asList, tops.count == list.count else { return nil }
            let offset = Double(channels.scrollOffset.y)
            for (item, top) in zip(list, tops) {
                guard case let .record(fields) = item, fields["kind"]?.asString == "channel", let y = top.asDouble, y + 50 > offset + 40 else { continue }
                return fields["key"]?.asString
            }
            return nil
        }
        func watch(_ key: String, prepend entries: [EngineFeedEntry]) -> (pill: Double, row: Double, missing: Int) {
            let pillBefore = pillY()
            let positionBefore = home.scrollPosition(of: channels)
            var pillDev = 0.0
            var rowDev = 0.0
            var missing = 0
            var samples: [String] = []
            let started = CACurrentMediaTime()
            clock.onFrame = { now in
                if let before = pillBefore, let now = pillY() { pillDev = max(pillDev, abs(now - before)) }
                if let before = positionBefore, let now = home.scrollPosition(of: channels), now.key == before.key {
                    rowDev = max(rowDev, Double(abs(now.offset - before.offset)))
                } else {
                    missing += 1
                }
                samples.append(String(format: "%.3f pill %.0f list %.0f/%.0f row %d v %d", now - started, pillY() ?? -1, channels.scrollOffset.y, home.visualScrollOffset(of: channels).y, home.runtime.value(of: "readingRow")?.asInt ?? -1, home.runtime.value(of: "channelsVersion")?.asInt ?? -1))
            }
            bench.prependForYou(entries)
            NewsGateScene.spin(1.5)
            clock.onFrame = nil
            var changes: [String] = []
            var last = ""
            for sample in samples {
                let tail = sample.split(separator: " ").dropFirst().joined(separator: " ")
                if tail != last {
                    changes.append(sample)
                    last = tail
                }
            }
            step.notes.append("\(key): " + changes.prefix(40).joined(separator: "; "))
            return (pillDev, rowDev, missing)
        }
        if let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId) {
            reader.scroll(readerScroll, toOffset: 0, animated: false)
        }
        NewsGateScene.spin(1.2)
        var atTop = (pill: -1.0, row: -1.0, missing: -1)
        if let key = readingKey() {
            atTop = watch(key, prepend: Array(spare.dropFirst(60).prefix(20)))
        }
        let chipAtTop = home.element(id: "news_reading_chip") != nil
        var topReadingMatches = false
        if let reader = bench.loomView(.reader), let readerId = bench.scrollId(.reader), let readerScroll = reader.scrollElement(id: readerId),
           let point = bench.readingPoint(scrollOffsetY: readerScroll.scrollOffset.y), case let .record(reading)? = home.runtime.value(of: "reading") {
            topReadingMatches = reading["identity"]?.asString == point.identity
            step.notes.append("top: reader reads \(point.identity), sidebar reading \(reading["identity"]?.asString ?? "nil")")
        }
        bench.jumpToPostForBench(identity: identities[200])
        NewsGateScene.spin(1.2)
        var attached = (pill: -1.0, row: -1.0, missing: -1)
        if let key = readingKey() {
            attached = watch(key, prepend: Array(spare.prefix(30)))
        }
        if let wheel = LabWheel.event(.phaseless, dy: 300) {
            home.scrollWheel(with: wheel, scrolling: channels)
        }
        NewsGateScene.spin(0.6)
        var detached = (pill: -1.0, row: -1.0, missing: -1)
        if let key = firstVisibleKey() {
            detached = watch(key, prepend: Array(spare.dropFirst(30).prefix(30)))
        }
        _ = home.element(id: "news_reading_chip").map { _ in step.notes.append("chip shown while detached") }
        step.set("topPillDevPt", atTop.pill)
        step.set("topRowMissingFrames", Double(atTop.missing))
        step.set("topChip", chipAtTop ? 1 : 0)
        step.set("topReadingMatches", topReadingMatches ? 1 : 0)
        step.set("attachedPillDevPt", attached.pill)
        step.set("attachedRowDevPt", attached.row)
        step.set("attachedRowMissingFrames", Double(attached.missing))
        step.set("detachedRowDevPt", detached.row)
        step.set("detachedRowMissingFrames", Double(detached.missing))
        step.set("gate", topReadingMatches && !chipAtTop && attached.pill >= 0 && attached.pill <= 100 && attached.missing == 0 && detached.row >= 0 && detached.row <= 1 && detached.missing == 0 ? 1 : 0)
        return step
    }

    static func searchClear(host: NewsGateScene.NewsHost) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.search.clear")
        let bench = host.bench
        guard let home = bench.homeView, let screen = bench.homeScreen, let channels = home.scrollElement(id: "channelsScroll") else {
            step.notes.append("no views")
            return step
        }
        func pillY() -> Double? {
            guard let pill = home.element(id: "news_reading_pill"), let layer = layer(of: pill) else { return nil }
            return Double(presentedRect(layer, upTo: home.layer).minY)
        }
        NewsGateScene.spin(0.5)
        let before = pillY()
        let offsetBefore = Double(channels.scrollOffset.y)
        var cleared: [Double] = []
        for query in ["zzzzqqq", "a"] {
            screen.set("channelQuery", .string(query))
            home.updateNow()
            NewsGateScene.spin(0.4)
            screen.set("channelQuery", .string(""))
            home.updateNow()
            var samples: [String] = []
            for wait in [0.0, 0.05, 0.3] {
                NewsGateScene.spin(wait)
                samples.append(String(format: "%.2f: pill %.0f list %.0f/%.0f", wait, pillY() ?? -1, channels.scrollOffset.y, home.visualScrollOffset(of: channels).y))
            }
            step.notes.append("\(query) " + samples.joined(separator: ", "))
            if let y = pillY() { cleared.append(y) }
            NewsGateScene.spin(0.2)
        }
        step.notes.append(String(format: "before pill %.0f list %.0f", before ?? -1, offsetBefore))
        let chip = home.element(id: "news_reading_chip") != nil
        let drift = before.map { first in cleared.map { abs($0 - first) }.max() ?? 999 } ?? 999
        var jumpOk = false
        var jumpNote = "no channel to search"
        if let current = geometry(home), let list = home.runtime.value(of: "channelList")?.asList {
            let ordinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? 0
            let row = current.postRows.indices.contains(ordinal) ? current.postRows[ordinal] : 0
            let far = current.rowKeys.indices.filter { current.rowKeys[$0] >= 0 && abs($0 - row) > 40 }
            if let target = far.last, target < list.count, case let .record(fields) = list[target], let name = fields["name"]?.asString {
                screen.set("channelQuery", .string(name))
                home.updateNow()
                NewsGateScene.spin(0.3)
                _ = screen.handle("channel", [.int(current.rowKeys[target])])
                NewsGateScene.spin(0.8)
                screen.set("channelQuery", .string(""))
                home.updateNow()
                let visible = home.rect(of: channels)
                let pill = pillY()
                let maxOffset = max(0, channels.contentSize.height - channels.frame.height)
                jumpOk = pill.map { Double(visible.minY) + Double(channels.contentInsetTop) <= $0 && $0 <= Double(visible.maxY) - 46 } == true && channels.scrollOffset.y <= maxOffset + 0.5
                jumpNote = String(format: "searched %@ row %d pill %.0f list %.0f-%.0f offset %.0f max %.0f", name, target, pill ?? -1, visible.minY, visible.maxY, channels.scrollOffset.y, maxOffset)
                NewsGateScene.spin(0.5)
            }
        }
        step.notes.append(jumpNote)
        step.set("offsetBefore", offsetBefore)
        step.set("offsetAfter", Double(channels.scrollOffset.y))
        step.set("pillDriftPt", drift)
        step.set("chip", chip ? 1 : 0)
        step.set("jumpClearOk", jumpOk ? 1 : 0)
        step.set("gate", drift <= 2 && !chip && jumpOk ? 1 : 0)
        return step
    }

    static func readStates(host: NewsGateScene.NewsHost, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.readstates")
        let bench = host.bench
        guard let home = bench.homeView, identities.count > 60 else {
            step.notes.append("no home")
            return step
        }
        func runKey(_ identity: String) -> String? {
            guard case let .list(identities)? = home.runtime.value(of: "postIdentities"), let ordinal = identities.firstIndex(of: .string(identity)),
                  case let .list(items)? = home.runtime.value(of: "channelList") else { return nil }
            for item in items {
                guard case let .record(fields) = item, fields["kind"]?.asString == "channel", let lo = fields["first"]?.asInt, let hi = fields["last"]?.asInt, lo <= ordinal, ordinal <= hi else { continue }
                return fields["key"]?.asString
            }
            return nil
        }
        func unread(_ key: String?) -> Int? {
            guard let key, case let .list(counts)? = home.runtime.value(of: "unreadCounts"), case let .list(items)? = home.runtime.value(of: "channelList") else { return nil }
            for item in items {
                guard case let .record(fields) = item, fields["key"]?.asString == key, let n = fields["n"]?.asInt, n < counts.count else { continue }
                return counts[n].asInt
            }
            return nil
        }
        bench.resetViewedForBench()
        NewsGateScene.spin(0.3)
        bench.jumpToPostForBench(identity: identities[20])
        NewsGateScene.spin(1.6)
        let readKey = runKey(identities[20])
        var shownAtLanding = Set<String>()
        if let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) {
            let top = Double(scroll.scrollOffset.y)
            let bottom = top + Double(scroll.frame.height)
            for identity in identities[20 ..< 40] {
                if let rect = bench.readerRowRect(identity: identity), Double(rect.minY) >= top - 1, Double(rect.maxY) <= bottom + 1 {
                    shownAtLanding.insert(identity)
                }
            }
        }
        bench.jumpToPostForBench(identity: identities[40])
        NewsGateScene.spin(1.0)
        let readCount = unread(readKey)
        var skippedBright = 0
        var skippedDim = 0
        var seen = Set<String>()
        for index in 21 ..< 40 {
            guard !shownAtLanding.contains(identities[index]), let key = runKey(identities[index]), key != readKey, seen.insert(key).inserted else { continue }
            if let count = unread(key), count > 0 {
                skippedBright += 1
            } else {
                skippedDim += 1
            }
        }
        step.set("readRunUnread", Double(readCount ?? -1))
        step.set("skippedBright", Double(skippedBright))
        step.set("skippedDim", Double(skippedDim))
        step.set("gate", readCount == 0 && skippedDim == 0 && skippedBright > 0 ? 1 : 0)
        return step
    }

    static func jumpCycle(host: NewsGateScene.NewsHost, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "jump.cycle")
        let bench = host.bench
        guard let home = bench.homeView, let geometry = geometry(home), let screen = bench.homeScreen else {
            step.notes.append("no home")
            return step
        }
        var byRow: [Int: [Int]] = [:]
        for (identity, ordinal) in geometry.ordinals where ordinal < geometry.postRows.count {
            _ = identity
            byRow[geometry.postRows[ordinal], default: []].append(ordinal)
        }
        guard let (row, ordinals) = byRow.filter({ $0.value.count >= 2 }).min(by: { $0.key < $1.key }) else {
            step.notes.append("no run with 2 posts")
            step.set("gate", 1)
            return step
        }
        let sorted = ordinals.sorted()
        let rowKey = geometry.rowKeys[row]
        var landed: [Int] = []
        var landTops: [Double] = []
        var pillMisses = 0
        func click() {
            _ = screen.handle("channel", [.int(rowKey)])
            NewsGateScene.spin(0.7)
            let ordinal = home.runtime.value(of: "readingOrdinal")?.asInt ?? -1
            landed.append(ordinal)
            if !(geometry.postRows.indices.contains(ordinal) && geometry.postRows[ordinal] == row) { pillMisses += 1 }
            if ordinal >= 0, let identity = geometry.ordinals.first(where: { $0.value == ordinal })?.key, let rect = bench.readerRowRect(identity: identity),
               let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) {
                landTops.append(Double(rect.minY - scroll.scrollOffset.y))
            }
        }
        click()
        click()
        click()
        click()
        let refocuses = landed.first == sorted[0] && landed.allSatisfy { $0 == sorted[0] }
        _ = screen.handle("channelPost", [.int(sorted[sorted.count - 1])])
        NewsGateScene.spin(0.7)
        let atLast = home.runtime.value(of: "readingOrdinal")?.asInt ?? -1
        _ = screen.handle("channel", [.int(rowKey)])
        NewsGateScene.spin(0.7)
        let stays = home.runtime.value(of: "readingOrdinal")?.asInt ?? -1
        step.set("posts", Double(sorted.count))
        step.set("refocuses", refocuses ? 1 : 0)
        step.set("postLandsLast", atLast == sorted[sorted.count - 1] ? 1 : 0)
        step.set("repeatStays", stays == sorted[sorted.count - 1] ? 1 : 0)
        step.set("pillMisses", Double(pillMisses))
        step.set("landTopMaxDevPt", landTops.map { abs($0 - 12) }.max() ?? -1)
        step.notes.append("landed \(landed) expected from \(sorted)")
        step.set("gate", refocuses && atLast == sorted[sorted.count - 1] && stays == sorted[sorted.count - 1] && pillMisses == 0 ? 1 : 0)
        return step
    }

    static func sidebarStability(host: NewsGateScene.NewsHost, clock: NewsGateClock) -> NewsGateStep {
        var step = NewsGateStep(name: "sidebar.stability")
        let bench = host.bench
        guard let reader = bench.loomView(.reader), let id = bench.scrollId(.reader), let scroll = reader.scrollElement(id: id),
              let home = bench.homeView, let channels = home.scrollElement(id: "channelsScroll") else {
            step.notes.append("no views")
            return step
        }
        func signature() -> String {
            guard case let .list(items)? = home.runtime.value(of: "channelList") else { return "" }
            return items.compactMap { item -> String? in
                guard case let .record(fields) = item else { return nil }
                return fields["key"]?.asString
            }.joined(separator: ",")
        }
        var last = signature()
        var listChanges = 0
        var offsetJumps = 0
        var maxStep = 0.0
        var maxStepNote = ""
        var frames = 0
        var y = scroll.scrollOffset.y
        var lastShown: Double?
        var shownFrames = 0
        clock.onFrame = { _ in
            let shown = Double(home.visualScrollOffset(of: channels).y)
            defer { lastShown = shown }
            guard let lastShown else { return }
            shownFrames += 1
            let delta = abs(shown - lastShown)
            if delta > maxStep {
                maxStep = delta
                maxStepNote = String(format: "frame %d shown %.1f model %.1f ordinal %d", shownFrames, shown, channels.scrollOffset.y, home.runtime.value(of: "readingOrdinal")?.asInt ?? -1)
            }
            if delta > 60 { offsetJumps += 1 }
        }
        for frame in 0 ..< 240 {
            y += 5
            reader.scroll(scroll, toOffset: y, animated: false)
            if frame % 6 == 0 {
                _ = bench.touchRow(.sidebar, quiet: frame % 12 == 0)
            }
            NewsGateScene.spin(1.0 / 60)
            frames += 1
            let current = signature()
            if current != last {
                listChanges += 1
                last = current
            }
        }
        clock.onFrame = nil
        step.notes.append(maxStepNote)
        step.set("frames", Double(frames))
        step.set("shownFrames", Double(shownFrames))
        step.set("channelListChanges", Double(listChanges))
        step.set("sidebarJumps", Double(offsetJumps))
        step.set("sidebarMaxStepPt", maxStep)
        step.set("gate", listChanges == 0 && offsetJumps == 0 && maxStep <= 2 ? 1 : 0)
        return step
    }

    static func jumpSequence(host: NewsGateScene.NewsHost, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "jump.sequence")
        let bench = host.bench
        guard let home = bench.homeView, let geometry = geometry(home), let screen = bench.homeScreen, identities.count > 40 else {
            step.notes.append("no channels")
            return step
        }
        var empty = 0
        var minShown = Int.max
        var clicks = 0
        var listMoved = 0.0
        let listStart = home.scrollElement(id: "channelsScroll").map { Double($0.scrollOffset.y) } ?? 0
        let shots = ProcessInfo.processInfo.environment["NEWS_READING_SHOTS"]
        let count = identities.count
        let picks = (0 ..< 14).map { identities[max(0, count - 1 - ($0 * 23) % (count / 2))] } + [identities[count - 1], identities[count - 2], identities[count / 2]]
        for (index, identity) in picks.enumerated() {
            guard let ordinal = geometry.ordinals[identity], ordinal < geometry.postRows.count else { continue }
            let rowKey = geometry.rowKeys[geometry.postRows[ordinal]]
            if index % 2 == 0 {
                _ = screen.handle("channelHover", [.int(rowKey), .bool(true)])
                NewsGateScene.spin(0.2)
            }
            _ = screen.handle("channel", [.int(rowKey)])
            clicks += 1
            NewsGateScene.spin(0.6)
            let visible = visibleRows(host)
            minShown = min(minShown, visible.rows)
            if let list = home.scrollElement(id: "channelsScroll") {
                listMoved = max(listMoved, abs(Double(list.scrollOffset.y) - listStart))
            }
            if visible.rows == 0 {
                empty += 1
                if let shots, let window = bench.loomView(.reader)?.window, let image = Shot.captureOnScreen(window) {
                    let url = URL(fileURLWithPath: shots).appendingPathComponent("sequence-empty-\(index).png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                    print("news-reading shot \(url.path)")
                }
            }
        }
        step.set("clicks", Double(clicks))
        step.set("emptyLandings", Double(empty))
        step.set("minVisibleRows", Double(minShown == Int.max ? 0 : minShown))
        step.set("listMovedPt", listMoved)
        step.set("gate", empty == 0 ? 1 : 0)
        return step
    }

    static func run(out: String?) -> Bool {
        Bootstrap.install()
        LabImageDecoder.install()
        ChatHistoryScene.prepare()
        _ = NewsGateContent.installed
        guard let context = LabAccount.context else { return false }
        LoomView.framesIgnoreOcclusion = true
        var steps: [NewsGateStep] = []
        func report(_ step: NewsGateStep) {
            print(step.line)
            fflush(stdout)
            steps.append(step)
        }
        let window = PerfSide.window(NSSize(width: NewsGateScene.sidebarWidth + NewsGateScene.readerWidth, height: NewsGateScene.height), index: 0)
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20))
        }
        window.orderFrontRegardless()
        guard let root = window.contentView else { return false }
        let clock = NewsGateClock()
        clock.start(root)
        defer {
            clock.stop()
            window.close()
        }
        guard let stored = NewsGateFixture.store(context: context, total: 560, forYouCount: 400) else { return false }
        let host = NewsGateScene.NewsHost(context: context)
        host.attach(to: root)
        guard Measure.spin(until: { host.hasContent }, timeout: 8) else {
            print("news-reading: no content")
            return false
        }
        NewsGateScene.spin(1.0)
        guard let home = host.bench.homeView, home.element(id: "channelsScroll") != nil else {
            print("news-reading: the channel list is not shown (settingsInline)")
            return false
        }
        let (sign, note) = calibrate(host: host)
        print("news-reading " + note)
        if ProcessInfo.processInfo.environment["NEWS_MODE_GATE"] == "1" {
            modeGate(host: host, clock: clock, identities: host.bench.readerPostIdentities(), report: report)
            flingGate(host: host, clock: clock, identities: host.bench.readerPostIdentities(), pages: stored.pages, report: report)
            feedbackGate(host: host, clock: clock, identities: host.bench.readerPostIdentities(), report: report)
            return finish(steps, out: out, sign: sign)
        }
        if let reader = host.bench.loomView(.reader), let id = host.bench.scrollId(.reader), let scroll = reader.scrollElement(id: id) {
            reader.scroll(scroll, toOffset: 0, animated: false)
        }
        NewsGateScene.spin(0.8)
        let frames = runScript(host: host, clock: clock, sign: sign)
        report(analyse(frames, phase: 0, name: "reading.steady800"))
        report(analyse(frames, phase: 1, name: "reading.fling6000"))
        for (index, speed) in followSpeeds.enumerated() {
            report(analyseFollow(frames, phase: 2 + index, name: "reading.follow\(Int(speed))"))
        }
        report(analyseFollow(frames, phase: followSpeeds.count + 3, name: "reading.follow.afterJump"))
        report(followSoak(host: host, clock: clock))
        report(searchClear(host: host))
        report(pillOnRow(host: host, tab: 0))
        report(pillOnRow(host: host, tab: 1))
        if let path = ProcessInfo.processInfo.environment["NEWS_READING_FRAMES"] {
            let lines = frames.map { f in
                [f.time, Double(f.phase), f.model, f.shown, f.idealTop ?? -1, f.idealFromModel ?? -1, f.pillTop ?? -1, f.pillHeight ?? -1, f.pillWindow ?? -1, f.fill ?? -1, f.fillTop ?? -1, f.listModel, f.listShown, Double(f.docOrdinal), f.docFraction, Double(f.idealOrdinal ?? -1), f.idealFraction ?? -1]
                    .map { String(format: "%.3f", $0) }.joined(separator: ",")
            }
            try? (["t,phase,readerModel,readerShown,idealTop,idealTopFromModel,pillTop,pillHeight,pillWindowY,fill,fillTop,listModel,listShown,docOrdinal,docFraction,idealOrdinal,idealFraction"] + lines).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            print("news-reading frames written to \(path)")
        }
        NewsGateScene.spin(0.5)
        let identities = host.bench.readerPostIdentities()
        if identities.count > 260, let reader = host.bench.loomView(.reader), let id = host.bench.scrollId(.reader), let scroll = reader.scrollElement(id: id),
           let start = host.bench.readerRowRect(identity: identities[240]) {
            let targets: [(String, String)] = [("jump.near", identities[242]), ("jump.mid", identities[251]), ("jump.far", identities[NewsGateFixture.channelCount - 1])]
            for (name, identity) in targets {
                reader.scroll(scroll, toOffset: start.minY + host.bench.readerInsetTop, animated: false)
                NewsGateScene.spin(1.0)
                report(jump(host: host, clock: clock, sign: sign, name: name, targetIdentity: identity))
            }
            let count = identities.count
            report(farJump(host: host, clock: clock, name: "jump.far.down", from: identities[2], to: identities[count - 8]))
            report(farJump(host: host, clock: clock, name: "jump.far.up", from: identities[count - 8], to: identities[2]))
            report(farJump(host: host, clock: clock, name: "jump.far.down2", from: identities[4], to: identities[count - 30]))
            modeGate(host: host, clock: clock, identities: identities, report: report)
            flingGate(host: host, clock: clock, identities: identities, pages: stored.pages, report: report)
            host.bench.setMode(expanded: false)
            NewsGateScene.spin(1.0)
            report(sidebarFirstFrames("sidebar.tab.added.compact", host: host, clock: clock) {
                _ = host.bench.selectTab(1)
            })
            report(sidebarFirstFrames("sidebar.tab.back.compact", host: host, clock: clock) {
                _ = host.bench.selectTab(0)
            })
            host.bench.setMode(expanded: true)
            NewsGateScene.spin(1.0)
            sidebarOpen(host: host, root: root, clock: clock, identities: identities, spare: stored.pages.flatMap { $0 }, report: report)
            NewsGateScene.spin(0.5)
            report(sidebarDetach(host: host, clock: clock, identities: identities))
            report(readStates(host: host, identities: identities))
            NewsGateScene.spin(0.5)
            report(jumpCycle(host: host, identities: identities))
            report(sidebarStability(host: host, clock: clock))
            report(jumpSequence(host: host, identities: identities))
            report(clickDuringFling(host: host, clock: clock, down: true))
            report(clickDuringFling(host: host, clock: clock, down: false))
            report(holdRelease(host: host, clock: clock, identities: identities))
            report(sidebarPrependLarge(host: host, clock: clock, spare: stored.pages.flatMap { $0 }))
            report(sidebarPrepend(host: host, clock: clock, spare: stored.pages.flatMap { $0 }))
            report(readerFiles(host: host, clock: clock))
            if ProcessInfo.processInfo.environment["NEWS_READING_TEARDOWN"] == "1" {
                host.bench.setDormant(true)
                NewsGateScene.spin(Double(ProcessInfo.processInfo.environment["NEWS_READING_TEARDOWN_WAIT"] ?? "") ?? 9)
                host.bench.setDormant(false)
                NewsGateScene.spin(1.0)
                var after = jumpSequence(host: host, identities: identities)
                after.name = "jump.sequence.afterTeardown"
                report(after)
                host.bench.setDormant(true)
                NewsGateScene.spin(Double(ProcessInfo.processInfo.environment["NEWS_READING_TEARDOWN_WAIT"] ?? "") ?? 9)
                host.bench.setDormant(false)
                NewsGateScene.spin(0.3)
                let total = identities.count
                report(farJump(host: host, clock: clock, name: "jump.teardown.down", from: "", to: identities[total * 3 / 4]))
                report(farJump(host: host, clock: clock, name: "jump.teardown.up", from: "", to: identities[total / 4]))
                host.bench.setDormant(true)
                NewsGateScene.spin(Double(ProcessInfo.processInfo.environment["NEWS_READING_TEARDOWN_WAIT"] ?? "") ?? 9)
                host.bench.setDormant(false)
                NewsGateScene.spin(0.3)
                report(farJump(host: host, clock: clock, name: "jump.teardown.mid", from: "", to: identities[total / 2 + 7]))
            }
        }
        return finish(steps, out: out, sign: sign)
    }

    static func finish(_ steps: [NewsGateStep], out: String?, sign: Double) -> Bool {
        if let out {
            let payload: [String: Any] = ["date": ISO8601DateFormatter().string(from: Date()), "sign": sign, "steps": steps.map(\.json)]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
            }
        }
        let failed = steps.contains { step in step.values.contains { $0.0 == "gate" && $0.1 == 0 } }
        print("news-reading result \(failed ? "FAIL" : "PASS")")
        return !failed
    }
}
