import AppKit
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

struct BenchOp {
    let name: String
    let run: () -> Void
}

final class BenchSide {
    let view: LoomView
    let ops: [BenchOp]
    let applied: () -> Bool

    init(view: LoomView, ops: [BenchOp], applied: (() -> Bool)? = nil) {
        self.view = view
        self.ops = ops
        self.applied = applied ?? { [weak view] in view?.hasPendingUpdate != true }
    }

    var ready: Bool { view.window != nil && !view.hasPendingUpdate }
    func update() { ops.first?.run() }
}

final class Feed {
    var push: ((Value) -> Void)?
    let record: () -> Value

    init(_ record: @escaping () -> Value) {
        self.record = record
    }

    func publish() {
        if ProcessInfo.processInfo.environment["LOOMBENCH_PREPARE"] == "1" {
            let push = self.push, record = self.record
            DispatchQueue.global(qos: .userInitiated).async { push?(record()) }
        } else {
            push?(record())
        }
    }
}

struct EngineScene {
    let name: String
    let summary: String
    let size: NSSize
    var direction: CGFloat = 1
    let source: String
    let make: () -> (Feed, [(String, () -> Void)])

    private static var compiled: [String: Data] = [:]

    func document() -> Document {
        if EngineScene.compiled[name] == nil {
            do {
                EngineScene.compiled[name] = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded()
            } catch {
                print("loom-bench: \(name) does not compile: \(error)")
                exit(3)
            }
        }
        return try! Document(data: EngineScene.compiled[name]!)
    }

    func open(frame: NSRect) -> BenchSide {
        let (feed, ops) = make()
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("storageExceptions.list") { _, _, update in
            feed.push = update
            update(feed.record())
            return {}
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = context.libraries.merged(with: libraries)
        let view = LoomView(document: document(), context: context, frame: frame, trust: .app)
        view.autoresizingMask = [.width, .height]
        if let slice = ProcessInfo.processInfo.environment["LOOMBENCH_PREFETCH_SLICE"].flatMap(Double.init) { view.prefetchSlice = slice }
        if ProcessInfo.processInfo.environment["LOOMBENCH_HOSTED_FOLLOW"] == "1" { view.hostedViewsFollowScroll = true }
        return BenchSide(view: view, ops: ops.map { op in BenchOp(name: op.0) { op.1(); feed.publish() } })
    }
}

enum EngineScenes {
    static let all: [EngineScene] = [members, chatRows, grid, packs, history(400), history(1000), peerMedia(200), peerMedia(2000), emojiPanel(flat: false), emojiPanel(flat: true), newsPager]

    static func named(_ name: String) -> EngineScene? { all.first { $0.name == name } }

    static let newsPager = EngineScene(
        name: "newspager",
        summary: "News home shape: a Pager framed by the width and height state with two pages, each a lazy List of 200 compact posts (avatar, name, time, three-line truncated text, thumbnail): engine part of news.home without NewsUI's Swift rows",
        size: NSMakeSize(380, 800),
        source: header + """

        meta widthState = "width"
        meta heightState = "height"
        state width = 380
        state height = 800
        state page = 0

        component NewsBenchPost(row) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0, alignment: .leading) {
                    HStack(spacing: 0, alignment: .center) {
                        Circle().fill(.accent).frame(width: 18, height: 18)
                        Text(row.name).font(size: 13, weight: "medium").lineLimit(1).margin(leading: 6)
                        Text(row.time).font(size: 13).color(.secondary).lineLimit(1).margin(leading: 6)
                        Spacer()
                    }.pixelCenter().frame(height: 20).fillWidth()
                    Text(row.text).font(size: 13).color(.secondary).lineLimit(3).margin(top: 4)
                }.margin(trailing: row.thumb ? 84 : 0).fillWidth()
                if row.thumb {
                    Rect().fill(.surface).frame(width: 72, height: 72).cornerRadius(10)
                }
            }.padding(horizontal: 6, vertical: 9).fillWidth().cornerRadius(14).margin(horizontal: 8, vertical: 3)
        }

        component NewsBenchPage(tab, rows) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ScrollView {
                        List(spacing: 0) {
                            for row in rows key row.id {
                                ZStack(alignment: .topLeading) {
                                    NewsBenchPost(row: row)
                                }.fillWidth()
                            }
                        }.fillWidth()
                    }.fillWidth().fillHeight().id("feed\\(tab)")
                }.fillWidth().fillHeight()
            }.fillWidth().fillHeight()
        }

        ZStack(alignment: .topLeading) {
            Pager(selection: page) {
                NewsBenchPage(tab: 0, rows: data.items).frame(width: width, height: height).id("page0")
                NewsBenchPage(tab: 1, rows: data.items).frame(width: width, height: height).id("page1")
            }.frame(width: width, height: height).id("pager")
        }.fillWidth().fillHeight()
        """,
        make: {
            var tick = 0
            let words = ["the", "quarterly", "report", "shows", "steady", "growth", "across", "regions", "while", "analysts", "expect", "new", "markets", "to", "open", "next", "year", "with", "stronger", "demand", "for", "services", "and", "devices"]
            let feed = Feed {
                ready((0 ..< 200).map { i in
                    let count = 12 + (i * 7) % 40
                    let text = (0 ..< count).map { words[(i * 3 + $0 * 5) % words.count] }.joined(separator: " ")
                    return .record(["id": .string("n\(i)"), "name": .string("Channel \(i)"), "time": .string("\(i % 24):\(String(format: "%02d", (i + tick) % 60))"), "text": .string(text), "thumb": .bool(i % 3 == 0)])
                })
            }
            return (feed, [("update", { tick += 1 })])
        }
    )

    static let header = """
    import storageExceptions
    state data = ["ready": false, "items": []] from storageExceptions.list()
    """

    static func ready(_ items: [Value]) -> Value {
        .record(["ready": .bool(true), "items": .list(items)])
    }

    static let members = EngineScene(
        name: "members10k",
        summary: "10,000 PeerRow (50/36) in a lazy List: the screen-lab members10k document and record shape, without the LoomScreenController host and avatars",
        size: NSMakeSize(500, 900),
        source: header + """

        ZStack(alignment: .bottom) {
            ScrollView {
                List(spacing: 0) {
                    for e in data.items key e.id {
                        PeerRow(id: e.id, avatar: e.avatar, title: e.title, status: e.status, height: 50, photo: 36)
                    }
                }
            }.background("background").fillWidth().fillHeight()
        }
        """,
        make: {
            var touched = false
            var dropped: Int?
            let feed = Feed {
                ready((0 ..< 10_000).compactMap { i -> Value? in
                    guard i != dropped else { return nil }
                    let status = touched && i == 2 ? "online" : (i % 3 == 0 ? "last seen recently" : "last seen \(i % 59 + 1) minutes ago")
                    return .record(["id": .string(String(1_000_000 + i)), "title": .string("Member \(i)"), "avatar": .string("peer\(i)"), "status": .string(status)])
                })
            }
            return (feed, [("update", { touched.toggle() }), ("delete", { dropped = 3 }), ("insert", { dropped = nil })])
        }
    )

    static let chatRows = EngineScene(
        name: "chatrows5000",
        summary: "5,000 chat-list-shaped rows (avatar, title, date, two-line preview, unread badge) in a lazy List: engine part of chatlist5000 without ChatListLoomBody, media hosts and avatars",
        size: NSMakeSize(400, 900),
        source: header + """

        ScrollView {
            List(spacing: 0) {
                for e in data.items key e.id {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().frame(width: 54, height: 54).fill(e.hue == 0 ? .accent : (e.hue == 1 ? .orange : .green))
                            Text(e.letter).font(size: 20, weight: .semibold).color(.white)
                        }
                        VStack(spacing: 2, alignment: .leading) {
                            HStack {
                                Text(e.title).font(.headline).lineLimit(1)
                                Spacer()
                                Text(e.date).color(.secondary)
                            }
                            HStack {
                                Text(e.text).color(.secondary).lineLimit(2)
                                Spacer()
                                if e.unread > 0 {
                                    Text("\\(e.unread)").font(size: 12, weight: .semibold).color(.white).padding(h: 6, v: 2).background(.accent).cornerRadius(10)
                                }
                            }
                        }
                    }.padding(h: 10, v: 8).frame(height: 70).fillWidth()
                }
            }
        }.background("background").fillWidth().fillHeight()
        """,
        make: {
            var touched = false
            var dropped: Int?
            let feed = Feed {
                ready((0 ..< 5000).compactMap { i -> Value? in
                    guard i != dropped else { return nil }
                    let text = touched && i < 40 ? "typing…" : "Message \(i): the quick brown fox jumps over the lazy dog \(i % 7) times before lunch"
                    return .record(["id": .string("c\(i)"), "title": .string("Chat \(i)"), "letter": .string(String(UnicodeScalar(65 + i % 26)!)), "hue": .int(i % 3),
                                    "date": .string("\(i % 24):\(String(format: "%02d", i % 60))"), "text": .string(text), "unread": .int(i % 4 == 0 ? i % 120 : 0)])
                })
            }
            return (feed, [("update", { touched.toggle() }), ("delete", { dropped = 5 }), ("insert", { dropped = nil })])
        }
    )

    static let grid = EngineScene(
        name: "grid500",
        summary: "500 cards in a LazyGrid of 3 columns: engine part of gifts500 without the gift renderers and stickers",
        size: NSMakeSize(600, 900),
        source: header + """

        ScrollView {
            VStack(spacing: 0) {
                LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                    for g in data.items key g.id {
                        ZStack(alignment: .top) {
                            Rect().fill(.surface).frame(width: 180, height: 160).cornerRadius(10)
                            VStack(spacing: 4) {
                                Circle().frame(width: 80, height: 80).fill(g.pinned ? .orange : .accent)
                                Text(g.title).font(.headline).lineLimit(1)
                                Text(g.price).color(.secondary)
                            }.padding(top: 12)
                        }.frame(width: 180, height: 160)
                    }
                }.frame(width: 560).margin(leading: 20)
            }
        }.background("background").fillWidth().fillHeight()
        """,
        make: {
            var pinned = false
            var dropped: Int?
            let feed = Feed {
                ready((0 ..< 500).compactMap { i -> Value? in
                    guard i != dropped else { return nil }
                    return .record(["id": .string("g\(i)"), "title": .string("Gift #\(i)"), "price": .string("\(100 + i * 7) stars"), "pinned": .bool(pinned && i == 2)])
                })
            }
            return (feed, [("update", { pinned.toggle() }), ("delete", { dropped = 4 }), ("insert", { dropped = nil })])
        }
    )

    static let packs = EngineScene(
        name: "packs250",
        summary: "250 sticker-pack rows with a switch, all toggled at once: engine part of stickers250 without sticker thumbnails",
        size: NSMakeSize(600, 900),
        source: header + """

        ScrollView {
            List(spacing: 0) {
                for p in data.items key p.id {
                    HStack(spacing: 12) {
                        Rect().fill(.surface).frame(width: 36, height: 36).cornerRadius(6)
                        VStack(spacing: 2, alignment: .leading) {
                            Text(p.title).font(.headline).lineLimit(1)
                            Text(p.count).color(.secondary)
                        }
                        Spacer()
                        Switch(on: p.on, enabled: true)
                    }.padding(h: 16, v: 8).frame(height: 56).fillWidth()
                }
            }
        }.background("background").fillWidth().fillHeight()
        """,
        make: {
            var on = true
            let feed = Feed {
                ready((0 ..< 250).map { i in
                    .record(["id": .string("p\(i)"), "title": .string("Sticker pack \(i)"), "count": .string("\(20 + i % 80) stickers"), "on": .bool(on)])
                })
            }
            return (feed, [("toggleAll", { on.toggle() })])
        }
    )

    static func history(_ count: Int) -> EngineScene {
        EngineScene(
            name: "history\(count)",
            summary: "\(count) fixed-height rows in a bottom-anchored List, the shape of chat.history.list (Media rows replaced by plain bubbles): engine part of history\(count) without ChatLoomHistoryListHost",
            size: NSMakeSize(600, 800),
            direction: -1,
            source: header + """

            ScrollView(anchor: .bottom) {
                List(spacing: 0) {
                    for m in data.items key m.id {
                        HStack {
                            if m.out { Spacer() }
                            Text(m.text).lineLimit(0).padding(h: 10, v: 6).background(m.out ? .accent : .surface).cornerRadius(12).frame(maxWidth: 420)
                            if !m.out { Spacer() }
                        }.padding(h: 12, v: 3).frame(height: m.h).fillWidth()
                    }
                }
            }.background("background").fillWidth().fillHeight()
            """,
            make: {
                var total = count
                let feed = Feed {
                    ready((0 ..< total).map { i in
                        .record(["id": .string("m\(i)"), "out": .bool(i % 3 == 0), "h": .int(36 + (i % 5) * 18), "text": .string("Message \(i) " + String(repeating: "lorem ipsum ", count: 1 + i % 5))])
                    })
                }
                return (feed, [("insert", { total += 1 })])
            }
        )
    }

    static func peerMedia(_ count: Int) -> EngineScene {
        EngineScene(
            name: "peermedia\(count)",
            summary: "\(count) music rows in month sections with sticky date headers, grouped cards: the row shape of peermedia.list.loom without the peerMediaList and media libraries",
            size: NSMakeSize(500, 800),
            source: header + """

            state selecting = false
            state playing = ""

            component Row(row) {
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            Rect().fill(.surface).frame(width: 40, height: 40).cornerRadius(20)
                            if playing == row.id { Rect().fill("#00000080").cornerRadius(5).frame(width: 40, height: 40) }
                        }.frame(width: 40, height: 40).id("thumb_\\(row.id)").onTap { playing = row.id }
                        VStack(spacing: 0, alignment: .leading) {
                            HStack(spacing: 5) {
                                Text(row.title).font(size: 13, weight: .medium).lineLimit(1)
                            }.padding(top: 2)
                            Spacer()
                            HStack(spacing: 2, alignment: .bottom) {
                                Text(row.subtitle).font(size: 12).color(.secondary).lineLimit(1)
                            }.padding(bottom: 2)
                        }.frame(height: 40).fillWidth()
                    }.padding(leading: selecting ? 50 : 14, trailing: 14, top: 12, bottom: 12).fillWidth()
                    if row.border {
                        Rect().fill(.separator).frame(height: 1).padding(leading: 64).fillWidth()
                    }
                }.background(.surface)
                    .cornerRadius(topLeading: row.topRadius ?? 0, topTrailing: row.topRadius ?? 0, bottomLeading: row.bottomRadius ?? 0, bottomTrailing: row.bottomRadius ?? 0)
                    .clip().id(row.id).onTap { playing = row.id }
            }

            ScrollView {
                List(spacing: 0) {
                    for row in data.items key row.id {
                        if row.kind == "date" {
                            Text(row.title).font(size: 12).color(.secondary).lineLimit(1).padding(leading: 12, top: 7.5, bottom: 7.5)
                                .fillWidth(alignment: .leading).background("background").id(row.id).sticky("fixed")
                        } else {
                            Row(row: row)
                        }
                    }
                }
            }.background("background").fillWidth().fillHeight()
            """,
            make: {
                var touched = false
                var dropped: Int?
                let perMonth = 12
                var cache: [String: Value] = [:]
                let feed = Feed {
                    var items: [Value] = []
                    func cached(_ key: String, _ make: () -> Value) -> Value {
                        if let value = cache[key] { return value }
                        let value = make()
                        cache[key] = value
                        return value
                    }
                    for i in 0 ..< count where i != dropped {
                        let inMonth = i % perMonth
                        if inMonth == 0 {
                            items.append(cached("date\(i / perMonth)") { .record(["id": .string("date\(i / perMonth)"), "kind": .string("date"), "title": .string("MONTH \(i / perMonth) 2026")]) })
                        }
                        let first = inMonth == 0, last = inMonth == perMonth - 1 || i == count - 1
                        let hot = touched && i < 30
                        items.append(cached("m\(i)_\(hot)_\(first)_\(last)") {
                            let subtitle = hot ? "\(i % 9 + 1).2 MB of 7.4 MB" : "Artist \(i % 37) · \(i % 6 + 2):\(String(format: "%02d", i % 60))"
                            return .record(["id": .string("m\(i)"), "kind": .string("music"), "title": .string("Track \(i) – some long song title"), "subtitle": .string(subtitle),
                                              "border": .bool(!last), "topRadius": .double(first ? 10 : 0), "bottomRadius": .double(last ? 10 : 0)]) })
                    }
                    return ready(items)
                }
                return (feed, [("update", { touched.toggle() }), ("delete", { dropped = 5 }), ("insert", { dropped = nil })])
            }
        )
    }

    static func emojiPanel(flat: Bool) -> EngineScene {
        EngineScene(
            name: flat ? "emojirows" : "emojiblocks",
            summary: flat ? "entertainment.emojies shape with one List row per pack header and per 8-cell grid row: 40 packs of 120 cells" : "entertainment.emojies shape before the split: one List row per pack (header + VStack of 8-cell grid rows), 40 packs of 120 cells",
            size: NSMakeSize(350, 400),
            source: header + """

            component Cell(item) {
                ZStack {
                    Rect().fill(.surface).frame(width: 36, height: 30).cornerRadius(6)
                }.frame(width: 40, height: 34).pixelCenter().id(item.id).pressScale(0.85).pressOpacity(1).onTap { }
            }

            component Block(section) {
                VStack(spacing: 0, alignment: .leading) {
                    HStack(spacing: 4) {
                        Text(upper(section.title)).font(size: 12).color(.secondary).lineLimit(1)
                        Spacer()
                    }.padding(leading: 20, trailing: 15, top: 5, bottom: 7).fillWidth()
                    VStack(spacing: 0, alignment: .leading) {
                        for row in range(ceil(count(section.items) / 8)) key row {
                            HStack(spacing: 0) {
                                for item in slice(section.items, row * 8, min((row + 1) * 8, count(section.items))) key item.id {
                                    Cell(item: item)
                                }
                            }.frame(height: 34)
                        }
                    }.padding(leading: 10, bottom: 7)
                }.fillWidth().id(section.id)
            }

            ScrollView {
                List(spacing: 0) {
                    for section in data.items key section.id {
                        if section.kind == "header" {
                            HStack(spacing: 4) {
                                Text(upper(section.title)).font(size: 12).color(.secondary).lineLimit(1)
                                Spacer()
                            }.padding(leading: 20, trailing: 15, top: 5, bottom: 7).fillWidth().id(section.id)
                        } else if section.kind == "row" {
                            HStack(spacing: 0) {
                                for item in section.items key item.id {
                                    Cell(item: item)
                                }
                            }.frame(height: 34).padding(leading: 10, bottom: section.last ? 7 : 0).fillWidth().id(section.id)
                        } else {
                            Block(section: section)
                        }
                    }
                }
            }.background("background").fillWidth().fillHeight()
            """,
            make: {
                var tick = 0
                let feed = Feed {
                    var items: [Value] = []
                    for p in 0 ..< 40 {
                        let cells: [Value] = (0 ..< 120).map { .record(["id": .string("p\(p)c\($0)_\(tick % 2)")]) }
                        if flat {
                            items.append(.record(["id": .string("h\(p)"), "kind": .string("header"), "title": .string("Pack \(p)")]))
                            let rows = (cells.count + 7) / 8
                            for r in 0 ..< rows {
                                items.append(.record(["id": .string("r\(p)_\(r)"), "kind": .string("row"), "last": .bool(r == rows - 1), "items": .list(Array(cells[(r * 8) ..< min(cells.count, (r + 1) * 8)]))]))
                            }
                        } else {
                            items.append(.record(["id": .string("b\(p)"), "kind": .string("block"), "title": .string("Pack \(p)"), "items": .list(cells)]))
                        }
                    }
                    return ready(items)
                }
                return (feed, [("update", { tick += 1 })])
            }
        )
    }
}
