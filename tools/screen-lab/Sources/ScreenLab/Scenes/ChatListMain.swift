import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import InputDataUI
import ChatListUI
import LoomCore
import LoomUI
import LocalAnimations

enum ChatListMainScene {
    static func checkLayout() -> Bool {
        Bootstrap.install()
        prepare()
        let window = PerfSide.window(scene.windowSize, index: 0)
        guard let context = LabAccount.context, let container = window.contentView else { return false }
        if let failure = ChatListLoomBench.startupFailure(context: context, environment: LabLoom.environment, in: container, chatCount: 100) {
            print(failure)
            return false
        }
        print("chat list layout passed the startup, stories reveal and bottom inset checks")
        return true
    }

    static let scene = ScreenScene(
        name: "chatlistmain",
        summary: "S-401 main chat list body with hundreds of chats: chatlist.list (ChatListLoomBody fed by EngineChatList items: unread, muted, pinned, mentions, outgoing read states, group senders); update = a new message moves the fifth chat to the top with a new unread count",
        variants: ["100", "400", "bumpTop", "bumpMiddle", "bumpBottom", "bumpScrolled", "emoji", "online", "stories", "tags", "ads", "miniapp", "marks", "mono", "forum", "community", "hidden", "topics", "topicsShort", "hiddenTopics", "monoTopics", "peerChips", "saved", "selected", "reselect", "keyboard", "archive", "archiveHidden", "archiveStories", "archiveAutohidden", "banner", "bannerBirthdays", "bannerAddBirthday", "bannerSession", "bannerDeprecated", "bannerIcon", "forumOpen", "forumClose"],
        windowSize: NSMakeSize(400, 900),
        loom: { loom($0, scroll: false) },
        prepare: prepare
    )

    static let scrollScene = ScreenScene(
        name: "chatlistscroll",
        summary: "S-401 scrolling the main chat list body: the same lists as chatlistmain; update = scroll down 60 steps of 120 pt, one layout and display pass per step, then back to the top in 6 steps",
        variants: ["100", "400", "emoji", "online", "stories", "tags", "ads", "miniapp", "marks", "mono", "forum", "community", "hidden", "topics", "topicsShort", "hiddenTopics", "monoTopics", "peerChips", "saved"],
        windowSize: NSMakeSize(400, 900),
        loom: { loom($0, scroll: true) },
        prepare: prepare
    )

    static let pageScene = ScreenScene(
        name: "chatlistpage",
        summary: "chat list paging while scrolling: the window of chats shifts (drop: rows leave at the top) or grows (grow) when the scroll nears the end; update scrolls and checks that no realised rows overlap",
        variants: ["drop", "grow", "dropfast", "twoway", "twowayfast", "fling", "flingstale"],
        windowSize: NSSize(width: 400, height: 700),
        loom: { pageLoom($0) },
        prepare: {
            userCount = 1000
            users = ChatListLoomBench.sampleUsers(userCount)
            prepare()
        }
    )

    static func overlapReport(_ view: LoomView) -> [String] {
        guard let root = view.layer else { return ["no layer"] }
        func frame(_ l: CALayer, presented: Bool) -> CGRect {
            var r = presented ? (l.presentation() ?? l).frame : l.frame
            var p = l.superlayer
            while let x = p, x !== root {
                let px = presented ? (x.presentation() ?? x) : x
                r = r.offsetBy(dx: px.frame.minX - px.bounds.minX, dy: px.frame.minY - px.bounds.minY)
                p = x.superlayer
            }
            return r
        }
        func top(_ e: Element) -> Element? {
            if e.renderObject is CALayer { return e }
            for c in e.children { if let x = top(c) { return x } }
            return nil
        }
        var rows: [(String, CGRect, CGRect, CGRect)] = []
        for fe in view.runtime.lazyForEaches {
            for row in fe.children {
                guard let e = top(row), let l = e.renderObject as? CALayer, l.superlayer != nil, !l.isHidden, l.opacity > 0 else { continue }
                rows.append((e.style.id, view.absoluteFrame(e), frame(l, presented: false), frame(l, presented: true)))
            }
        }
        var out: [String] = []
        let deltas = rows.map { $0.2.minY - $0.1.minY }.sorted()
        guard !deltas.isEmpty else { return out }
        let d = deltas[deltas.count / 2]
        let bounds = view.bounds
        for r in rows where r.1.maxY > 0 && r.1.minY < bounds.height {
            if abs(r.2.minY - r.1.minY - d) > 0.5 { out.append("model layer \(r.0) at \(r.2.minY - d) vs element \(r.1.minY)") }
            if abs(r.3.minY - r.1.minY - d) > 0.5 { out.append("presented \(r.0) at \(r.3.minY - d) vs element \(r.1.minY)") }
        }
        let shown = rows.map { ($0.0, $0.3.offsetBy(dx: 0, dy: -d)) }.filter { $0.1.maxY > 0 && $0.1.minY < bounds.height && $0.1.height > 2 }.sorted { $0.1.minY < $1.1.minY }
        for i in shown.indices.dropFirst() where shown[i].1.minY < shown[i - 1].1.maxY - 0.5 {
            out.append("overlap \(shown[i - 1].0) [\(shown[i - 1].1.minY)-\(shown[i - 1].1.maxY)] \(shown[i].0) [\(shown[i].1.minY)-\(shown[i].1.maxY)]")
        }
        var owned = Set<ObjectIdentifier>()
        func collect(_ e: Element) {
            if let l = e.renderObject as? CALayer { owned.insert(ObjectIdentifier(l)) }
            for c in e.children { collect(c) }
        }
        collect(view.runtime.root)
        var stray = 0
        func walk(_ l: CALayer, depth: Int) {
            guard depth < 40 else { return }
            for c in l.sublayers ?? [] {
                guard !c.isHidden, c.opacity > 0 else { continue }
                if owned.contains(ObjectIdentifier(c)) || String(describing: type(of: c)).hasPrefix("Loom") == false && !(c.superlayer.map { owned.contains(ObjectIdentifier($0)) } ?? false) {
                    walk(c, depth: depth + 1)
                    continue
                }
                if c.frame.height > 20 {
                    let f = frame(c, presented: true)
                    if f.maxY > 0 && f.minY < bounds.height { stray += 1 }
                }
            }
        }
        walk(root, depth: 0)
        if stray > 0 { out.append("\(stray) stray Loom layers on screen") }
        return out
    }

    static func pageLoom(_ variant: String) -> ScreenSide {
        let context = LabAccount.context!
        let all = ChatListLoomBench.sampleItems(Array(users.prefix(1000)), base: base, mix: "", me: context.peerId)
        let window = 100
        var start = 0
        let slice: (Int, Int) -> [EngineChatList.Item] = { a, b in Array(all[min(a, all.count)..<min(b, all.count)]) }
        guard let bench = ChatListLoomBench(context: context, environment: LabLoom.environment, items: slice(0, window), width: 400, mix: "") else {
            fatalError("chatlist.list did not open")
        }
        if variant.hasPrefix("twoway") { return twoWay(bench: bench, all: all, slice: slice, fast: variant == "twowayfast") }
        if variant.hasPrefix("fling") {
            bench.update(slice(0, 15))
            return fling(bench: bench, all: all, slice: slice, staleRetry: variant == "flingstale")
        }
        return ScreenSide(controller: bench.controller, content: bench.controller, update: {
            let window_ = bench.controller.view.window
            guard let view = (bench.controller as? LoomScreenController)?.loomView, let scroll = view.firstScroll() else { print("no view"); return }
            var problems = 0
            var end = window
            let step: CGFloat = variant == "dropfast" ? 300 : 40
            for n in 0 ..< 400 {
                bench.scroll(by: step)
                window_?.displayIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.008))
                for p in overlapReport(view).filter({ !$0.hasSuffix("2 stray Loom layers on screen") }).prefix(3) where problems < 30 { print("step \(n) offset \(scroll.scrollOffset.y): \(p)"); problems += 1 }
                if scroll.scrollOffset.y + scroll.frame.height > scroll.contentSize.height - 1400 {
                    if variant == "grow" { end += 50 } else { start += 50; end += 50 }
                    guard end <= all.count else { break }
                    bench.update(slice(start, end))
                    for k in 0 ..< 6 {
                        window_?.displayIfNeeded()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
                        for p in overlapReport(view).filter({ !$0.hasSuffix("2 stray Loom layers on screen") }).prefix(3) where problems < 30 { print("page \(start)-\(end) +\(k) offset \(scroll.scrollOffset.y): \(p)"); problems += 1 }
                    }
                }
                Measure.finishPass()
            }
            print("chatlistpage \(variant): \(problems) problems, final window \(start)-\(end), offset \(scroll.scrollOffset.y)")
        })
    }

    static func twoWay(bench: ChatListLoomBench, all: [EngineChatList.Item], slice: @escaping (Int, Int) -> [EngineChatList.Item], fast: Bool) -> ScreenSide {
        var range = 0 ..< 100
        var requests: [String] = []
        var lastRequest: CFTimeInterval = 0
        var pending: Range<Int>?
        var deferred: (Bool, CFTimeInterval)?
        var load: (Bool) -> Void = { _ in }
        load = { top in
            let now = CACurrentMediaTime()
            deferred = nil
            guard now - lastRequest >= 0.5 else {
                deferred = (top, lastRequest + 0.5)
                return
            }
            let next: Range<Int>
            if top {
                guard range.lowerBound > 0 else { return }
                next = max(0, range.lowerBound - 50) ..< min(all.count, range.lowerBound + 50)
            } else {
                guard range.upperBound < all.count else { return }
                next = max(0, range.upperBound - 51) ..< min(all.count, range.upperBound + 49)
            }
            lastRequest = now
            requests.append("\(top ? "top" : "bottom") \(range) -> \(next)")
            pending = next
        }
        bench.onLoadMore = { load($0) }
        return ScreenSide(controller: bench.controller, content: bench.controller, update: {
            let window_ = bench.controller.view.window
            guard let view = (bench.controller as? LoomScreenController)?.loomView, let scroll = view.firstScroll() else { print("no view"); return }
            func top(_ e: Element) -> Element? {
                if e.renderObject is CALayer { return e }
                for c in e.children { if let x = top(c) { return x } }
                return nil
            }
            func visible() -> [(String, CGFloat)] {
                let origin = view.absoluteFrame(scroll).minY
                var out: [(String, CGFloat)] = []
                for fe in view.runtime.lazyForEaches {
                    for row in fe.children {
                        guard let e = top(row), let key = view.runtime.rowKey(of: row)?.asString else { continue }
                        let y = view.absoluteFrame(e).minY - origin
                        if e.frame.height > 2, y + e.frame.height > 0.5, y < scroll.frame.height { out.append((key, y)) }
                    }
                }
                return out.sorted { $0.1 < $1.1 }
            }
            func y(of key: String) -> CGFloat? { visible().first { $0.0 == key }?.1 }
            var problems = 0
            func report(_ s: String) { if problems < 30 { print(s) }; problems += 1 }
            func settle() {
                window_?.displayIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.008))
                if let d = deferred, CACurrentMediaTime() >= d.1 { load(d.0) }
                if let next = pending {
                    pending = nil
                    let before = visible().first
                    range = next
                    bench.update(slice(range.lowerBound, range.upperBound))
                    window_?.displayIfNeeded()
                    if let before, let after = y(of: before.0), abs(after - before.1) > 0.5 { report("window \(range): \(before.0) jumped \(before.1) -> \(after)") }
                    if let before, y(of: before.0) == nil { report("window \(range): \(before.0) left the screen") }
                }
                for p in overlapReport(view).filter({ !$0.hasSuffix("2 stray Loom layers on screen") }).prefix(3) { report("offset \(scroll.scrollOffset.y): \(p)") }
                Measure.finishPass()
            }
            let step: CGFloat = fast ? 300 : 40
            var bottoms: Int { requests.filter { $0.hasPrefix("bottom") }.count }
            var tops: Int { requests.filter { $0.hasPrefix("top") }.count }
            var n = 0
            while bottoms < 5 && n < 3000 {
                guard let before = visible().first else { break }
                let y0 = scroll.scrollOffset.y
                bench.scroll(by: step)
                if let after = y(of: before.0), abs((before.1 - after) - (scroll.scrollOffset.y - y0)) > 0.5 { report("down \(n): \(before.0) moved \(before.1 - after), offset \(scroll.scrollOffset.y - y0)") }
                settle()
                n += 1
            }
            let down = range
            while (range.lowerBound > 0 || scroll.scrollOffset.y > 0.5) && n < 8000 {
                guard let before = visible().first else { break }
                let y0 = scroll.scrollOffset.y
                bench.scroll(by: -step)
                if let after = y(of: before.0), abs((before.1 - after) - (scroll.scrollOffset.y - y0)) > 0.5 { report("up \(n): \(before.0) moved \(before.1 - after), offset \(scroll.scrollOffset.y - y0)") }
                settle()
                if scroll.scrollOffset.y <= 0.5 && range.lowerBound > 0 && pending == nil && deferred == nil { report("stuck at the top of window \(range): no top load pending"); break }
                n += 1
            }
            for r in requests { print("  request \(r)") }
            print("chatlistpage twoway\(fast ? "fast" : ""): \(problems) problems, \(bottoms) bottom and \(tops) top loads, deepest window \(down), final window \(range), offset \(scroll.scrollOffset.y), steps \(n)")
        })
    }

    static func fling(bench: ChatListLoomBench, all: [EngineChatList.Item], slice: @escaping (Int, Int) -> [EngineChatList.Item], staleRetry: Bool) -> ScreenSide {
        var range = 0 ..< 15
        var requests: [String] = []
        var lastRequest: CFTimeInterval = 0
        var inFlight: (range: Range<Int>, at: CFTimeInterval)?
        var staleWork: DispatchWorkItem?
        let latency: CFTimeInterval = 0.15
        var loads = 0
        var probe: () -> String = { "" }
        func around(_ i: Int) -> Range<Int> { max(0, i - 100) ..< min(all.count, i + 101) }
        func request(_ top: Bool) {
            let now = CACurrentMediaTime()
            guard now - lastRequest >= 0.5 else { return }
            let next: Range<Int>
            if top {
                guard range.lowerBound > 0 else { return }
                next = around(range.lowerBound)
            } else {
                guard range.upperBound < all.count else { return }
                next = around(range.upperBound - 1)
            }
            lastRequest = now
            requests.append("\(top ? "top" : "bottom") \(range) -> \(next) at \(String(format: "%.2f", now.truncatingRemainder(dividingBy: 1000))) \(probe())")
            inFlight = (next, now)
        }
        if staleRetry {
            bench.onLoadMore = { top in
                loads += 1
                staleWork?.cancel()
                staleWork = nil
                let now = CACurrentMediaTime()
                if now - lastRequest < 0.5 {
                    let work = DispatchWorkItem { request(top) }
                    staleWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + (lastRequest + 0.5 - now) + 0.01, execute: work)
                    return
                }
                request(top)
            }
        } else {
            bench.loadBlockedUntil = { lastRequest + 0.5 }
            bench.onLoadMore = { loads += 1; request($0) }
        }
        return ScreenSide(controller: bench.controller, content: bench.controller, update: {
            let window_ = bench.controller.view.window
            guard let view = (bench.controller as? LoomScreenController)?.loomView, let scroll = view.firstScroll() else { print("no view"); return }
            func top(_ e: Element) -> Element? {
                if e.renderObject is CALayer { return e }
                for c in e.children { if let x = top(c) { return x } }
                return nil
            }
            func visible() -> [(String, CGFloat)] {
                let origin = view.absoluteFrame(scroll).minY
                var out: [(String, CGFloat)] = []
                for fe in view.runtime.lazyForEaches {
                    for row in fe.children {
                        guard let e = top(row), let key = view.runtime.rowKey(of: row)?.asString else { continue }
                        let y = view.absoluteFrame(e).minY - origin
                        if e.frame.height > 2, y + e.frame.height > 0.5, y < scroll.frame.height { out.append((key, y)) }
                    }
                }
                return out.sorted { $0.1 < $1.1 }
            }
            func y(of key: String) -> CGFloat? { visible().first { $0.0 == key }?.1 }
            probe = { "first \(visible().first?.0 ?? "-") offset \(scroll.scrollOffset.y) content \(scroll.contentSize.height)" }
            var problems = 0
            func report(_ s: String) { if problems < 30 { print(s) }; problems += 1 }
            var pages = 0
            var n = 0
            let step: CGFloat = 30
            while pages < 8 && n < 4000 {
                guard let before = visible().first else { break }
                let y0 = scroll.scrollOffset.y
                bench.scroll(by: step)
                if let after = y(of: before.0), abs((before.1 - after) - (scroll.scrollOffset.y - y0)) > 0.5 { report("fling \(n): \(before.0) moved \(before.1 - after), offset \(scroll.scrollOffset.y - y0)") }
                window_?.displayIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.016))
                if let flight = inFlight, CACurrentMediaTime() - flight.at >= latency {
                    inFlight = nil
                    let shown = visible()
                    range = flight.range
                    pages += 1
                    bench.update(slice(range.lowerBound, range.upperBound))
                    for _ in 0 ..< 3 {
                        window_?.displayIfNeeded()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.016))
                    }
                    let kept = shown.filter { y(of: $0.0) != nil }
                    if ProcessInfo.processInfo.environment["FLING_LOG"] != nil { print("landed \(range): before \(shown.map { "\($0.0.dropFirst(7).prefix(3))@\(Int($0.1))" }) after \(visible().map { "\($0.0.dropFirst(7).prefix(3))@\(Int($0.1))" }) offset \(scroll.scrollOffset.y)") }
                    if kept.isEmpty, let first = shown.first { report("page \(range): every visible chat left the screen (first was \(first.0))") }
                    for (key, was) in kept {
                        if let now = y(of: key), abs(now - was) > 0.5 { report("page \(range): \(key) jumped \(was) -> \(now)"); break }
                    }
                }
                if scroll.scrollOffset.y <= 0.5 && n > 20 { report("fling \(n): the list hit the top of window \(range) while flinging down"); break }
                Measure.finishPass()
                n += 1
            }
            staleWork?.cancel()
            for r in requests { print("  request \(r)") }
            print("chatlistpage fling\(staleRetry ? "stale" : ""): \(problems) problems, \(pages) pages, \(loads) load calls, final window \(range), offset \(scroll.scrollOffset.y), steps \(n)")
        })
    }

    static let compactScene = ScreenScene(
        name: "chatlistcompact",
        summary: "S-401 the chat list body in the compact (minimisize) sidebar: avatars only, with the unread badge on the avatar in chatlist.list at 80 pt; update = a new message moves the fifth chat to the top with a new unread count",
        variants: ["100", "topics"],
        windowSize: NSMakeSize(80, 900),
        loom: { loom($0, scroll: false, width: 80) },
        prepare: {
            LabAccount.splitState = .minimisize
            prepare()
        }
    )

    static func prepare() {
        LabAccount.seed(users)
        LabAccount.open()
        seedEmoji()
    }

    private static var emojiSeeded = false

    static func seedEmoji() {
        guard !emojiSeeded else { return }
        emojiSeeded = true
        let account = LabAccount.account
        let animations: [LocalAnimatedSticker] = [.smart_guy, .fly_dollar, .gift, .keychain, .swap_money, .success, .monkey_see, .birthday_cake]
        var files: [TelegramMediaFile] = []
        for (k, id) in ChatListLoomBench.sampleEmojiFileIds.enumerated() {
            let resource = LocalFileMediaResource(fileId: id + 10_000)
            let name = animations[k % animations.count].rawValue
            let repo = Repo.root
            if let data = animations[k % animations.count].data ?? (try? Data(contentsOf: repo.appendingPathComponent("Resources/tgs/\(name).tgs"))) {
                account.postbox.mediaBox.storeResourceData(resource.id, data: data)
            }
            files.append(TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "AnimatedSticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .CustomEmoji(isPremium: false, isSingleColor: k == 0, alt: "\u{1F600}", packReference: nil)], alternativeRepresentations: []))
        }
        var done = false
        _ = account.postbox.transaction { transaction -> Void in
            for file in files { transaction.storeMediaIfNotPresent(media: file) }
        }.start(completed: { done = true })
        _ = Measure.spin(until: { done }, timeout: 30)
    }

    static var userCount = 400
    static var nextItems: [EngineChatList.Item]?
    static var users: [Peer] = ChatListLoomBench.sampleUsers(userCount)

    static let base: Int32 = {
        let now = Date()
        if ProcessInfo.processInfo.environment["LISTBENCH_SHOTS"] != nil,
           let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: now) {
            return Int32(noon.timeIntervalSince1970)
        }
        return Int32(now.timeIntervalSince1970)
    }()

    private static let bumpRows = ["bumpTop": 4, "bumpMiddle": 100, "bumpBottom": 199, "bumpScrolled": 100]
    private static let bumpScrollOffset: CGFloat = 100 * 70 + 13

    static func items(_ variant: String, updated: Bool, me: PeerId) -> [EngineChatList.Item] {
        let bump = bumpRows[variant]
        let count = bump == nil ? (Int(variant) ?? (variant == "emoji" || variant == "online" ? userCount : 100)) : 200
        return ChatListLoomBench.sampleItems(Array(users.prefix(count)), base: base, moved: updated ? (bump ?? 4) : nil, mix: variant, me: me)
    }

    static func forumSwitchLoom(_ variant: String) -> ScreenSide {
        let context = LabAccount.context!
        let list = items("hidden", updated: false, me: context.peerId)
        let start = variant == "forumClose"
        guard let bench = ChatListLoomBench(context: context, environment: LabLoom.environment, items: list, width: 400, mix: start ? "hidden" : "forum") else {
            fatalError("chatlist.list did not open")
        }
        return .loom(bench.controller) { screen in
            func avatars() -> [String: ObjectIdentifier] {
                var result: [String: ObjectIdentifier] = [:]
                screen.loomView?.runtime.root.forEachDescendant { element in
                    if element.kind == .image, element.style.image.hasPrefix("peer"), element.renderObject != nil { result[element.style.image] = ObjectIdentifier(element) }
                }
                return result
            }
            let before = avatars()
            bench.update(list, mix: start ? "forum" : "hidden")
            if ProcessInfo.processInfo.environment["SCREENLAB_FORUM_CHECK"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let after = avatars()
                    let kept = before.filter { after[$0.key] == $0.value }.count
                    var pending = 0
                    screen.loomView?.runtime.root.forEachDescendant { element in
                        if element.renderObject != nil, element.style.id.hasPrefix("c"), element.style.height != nil, element.children.allSatisfy({ $0.kind == .spacer }), !element.children.isEmpty { pending += 1 }
                    }
                    print("forum switch \(variant): avatars before \(before.count) after \(after.count) kept \(kept), spacer rows \(pending)")
                }
            }
        }
    }

    static func loom(_ variant: String, scroll: Bool, width: CGFloat = 400) -> ScreenSide {
        if variant.hasPrefix("forum"), variant != "forum" { return forumSwitchLoom(variant) }
        let context = LabAccount.context!
        guard let bench = ChatListLoomBench(context: context, environment: LabLoom.environment, items: items(variant, updated: false, me: context.peerId), width: width, mix: variant) else {
            fatalError("chatlist.list did not open")
        }
        if variant == "selected" {
            bench.select(items(variant, updated: false, me: context.peerId).dropFirst(3).first)
        }
        let updated = items(variant, updated: true, me: context.peerId)
        if scroll {
            return ScreenSide(controller: bench.controller, content: bench.controller, update: {
                let window = bench.controller.view.window
                for _ in 0 ..< 60 {
                    bench.scroll(by: 120)
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
                for _ in 0 ..< 6 {
                    bench.scroll(by: -1200)
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
            })
        }
        if variant == "keyboard" {
            bench.highlight(items(variant, updated: false, me: context.peerId).dropFirst(3).first)
        }
        if variant == "reselect" {
            let row = items(variant, updated: false, me: context.peerId).dropFirst(3).first
            return .loom(bench.controller) { _ in
                bench.select(row)
            }
        }
        return .loom(bench.controller) { _ in
            if variant == "bumpScrolled" { bench.scroll(by: bumpScrollOffset) }
            bench.update(nextItems ?? updated)
        }
    }
}
