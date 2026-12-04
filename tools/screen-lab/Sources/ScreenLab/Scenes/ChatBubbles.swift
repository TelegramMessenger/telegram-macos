import AppKit
import TGUIKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import ChatUI

enum ChatBubblesScene {
    private static let size = NSMakeSize(
        ProcessInfo.processInfo.environment["SCREENLAB_HISTORY_WIDTH"].flatMap(Double.init).map { CGFloat($0) } ?? 600,
        ProcessInfo.processInfo.environment["SCREENLAB_HISTORY_HEIGHT"].flatMap(Double.init).map { CGFloat($0) } ?? 800
    )
    private static let retainedCount = 400
    static let scene = ScreenScene(
        name: "chatbubbles",
        summary: "S-403 tier C experiment X: a bubbled chat history of plain text messages only (single and multi-line, links, edited, read and unread checks, runs of 1-3 grouped bubbles, a gradient wallpaper; ChatBubbleCorpus) in the tier-A Loom history host (ChatLoomHistoryListHost; -drawn: drawn Loom bubbles); variant = <op>-<count>[-group|-drawn]: scroll = 60 steps of 45 pt up then 60 down, arrive = 10 new messages one by one, read = 10 flips of the unread outgoing checks, edit = 5 edits of the last outgoing message (grows and shrinks, edited mark), react = 4 reaction updates of the last replying (or last unreacted) message: one added, its count raised with a second added, all removed, one added again, each checked for its drawn pills; one layout and display pass per step",
        variants: ["scroll-80", "scroll-400", "arrive-80", "arrive-400", "read-80", "read-400", "edit-80", "edit-400", "scroll-80-group", "arrive-80-group",
                   "scroll-80-drawn", "scroll-400-drawn", "scroll-10000-drawn", "arrive-80-drawn", "arrive-400-drawn",
                   "read-80-drawn", "read-400-drawn", "edit-80-drawn", "edit-400-drawn",
                   "scroll-80-drawn-all", "scroll-400-drawn-all", "arrive-80-drawn-all", "scroll-80-group-drawn-all", "arrive-80-group-drawn-all",
                   "scroll-80-entities", "scroll-80-entities-drawn", "scroll-80-reply", "scroll-80-reply-drawn", "arrive-80-reply-drawn",
                   "scroll-80-reply-group", "scroll-80-reply-group-drawn", "scroll-80-forward", "scroll-80-forward-drawn",
                   "scroll-80-status", "scroll-80-status-drawn", "scroll-80-reactions", "scroll-80-reactions-drawn", "react-80-reactions-drawn", "react-80-reply-drawn",
                   "scroll-80-richtext", "scroll-80-richtext-drawn", "scroll-80-richtext-group-drawn",
                   "scroll-80-file", "scroll-80-file-drawn", "scroll-80-music", "scroll-80-music-drawn", "scroll-80-voice", "scroll-80-voice-drawn",
                   "arrive-80-voice-drawn", "scroll-80-round", "scroll-80-round-drawn",
                   "scroll-80-stickers", "scroll-80-stickers-drawn", "scroll-80-stickers-group", "scroll-80-stickers-group-drawn",
                   "scroll-80-dice", "scroll-80-dice-drawn", "scroll-80-bigemoji", "scroll-80-bigemoji-drawn",
                   "scroll-80-markup", "scroll-80-markup-drawn", "scroll-80-webpage", "scroll-80-webpage-drawn", "scroll-80-contact", "scroll-80-contact-drawn",
                   "scroll-80-poll", "scroll-80-poll-drawn", "scroll-80-todo", "scroll-80-todo-drawn", "scroll-80-invoice", "scroll-80-invoice-drawn",
                   "scroll-80-giveaway", "scroll-80-giveaway-drawn", "scroll-80-richdoc", "scroll-80-richdoc-drawn",
                   "scroll-80-photo", "scroll-80-photo-drawn", "scroll-80-video", "scroll-80-video-drawn", "scroll-80-gif", "scroll-80-gif-drawn",
                   "play-80-video-drawn", "play-80-gif-drawn", "play-80-round-drawn",
                   "scroll-80-album", "scroll-80-album-drawn", "scroll-80-paid", "scroll-80-paid-drawn", "scroll-80-map", "scroll-80-map-drawn",
                   "scroll-80-captions", "scroll-80-captions-drawn", "scroll-80-sending", "scroll-80-sending-drawn", "scroll-80-psa", "scroll-80-psa-drawn",
                   "scroll-80-via", "scroll-80-via-drawn", "scroll-80-factcheck", "scroll-80-factcheck-drawn",
                   "scroll-80-album-group-drawn", "scroll-80-via-group-drawn", "arrive-80-photo-drawn",
                   "scroll-80-channel-drawn-all", "scroll-80-comments", "scroll-80-comments-drawn-all", "scroll-80-comments-poll-drawn-all",
                   "scroll-80-topic-drawn", "scroll-80-comments-thread-drawn", "scroll-80-replies-drawn",
                   "scroll-80-monoforum-drawn", "scroll-80-monoforumVertical-drawn",
                   "scroll-80-reviews-drawn-all", "scroll-80-rankadmin-drawn-all", "scroll-80-saved-drawn-all", "scroll-80-saved-forward-drawn-all", "scroll-80-repliesbot-drawn-all", "scroll-80-verifycode-drawn-all", "scroll-80-secret-drawn-all", "scroll-80-profiles-drawn-all", "scroll-80-authorstatus-group-drawn-all",
                   "scroll-80-ad-channel", "scroll-80-ad-channel-drawn-all", "scroll-80-rtl-channel-drawn-all"],
        windowSize: size,
        loom: { side($0) },
        prepare: prepare
    )

    static let peer = ChatBubbleLoomBench.user(7_770_200, "Bubble", "Lab")
    static let repliesUser = ChatBubbleLoomBench.user(repliesPeerId.id._internalGetInt64Value(), "Replies", "")
    static let secretChat = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7_770_220)), creationDate: 0, regularPeerId: peer.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    static let verifyCodeUser = ChatBubbleLoomBench.user(verifyCodePeerId.id._internalGetInt64Value(), "Verification", "Codes")
    static let group = ChatBubbleLoomBench.group(7_770_201, title: "Bubble Group")
    private static func channel(_ id: Int64, title: String, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                                         title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                                         info: info, flags: [], restrictionInfo: nil, adminRights: nil,
                                         bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                         profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                         subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
    static let channel = channel(7_770_209, title: "Bubble Channel", info: .broadcast(.init(flags: [])))
    static let profilesChannel = channel(7_770_219, title: "Bubble Profiles", info: .broadcast(.init(flags: [.messagesShouldHaveProfiles])))
    static let reviews = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_212)), accessHash: nil, firstName: "Reviews", lastName: nil,
                                      username: "reviews_bot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil,
                                      usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                      subscriberCount: nil, verificationIconFileId: nil)
    static let rankAdminGroup = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_213)), accessHash: nil,
                                                title: "Bubble Ranks", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                                                info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: TelegramChatAdminRights(rights: [.canManageRanks]),
                                                bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                                profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                                subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    static let supergroup = channel(7_770_210, title: "Bubble Supergroup", info: .group(.init(flags: [])))
    static let commentsChannel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_211)), accessHash: nil,
                                                 title: "Bubble Comments", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                                                 info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])), flags: [], restrictionInfo: nil, adminRights: nil,
                                                 bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                                 profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                                 subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    static let members: [Peer] = ["Alice", "Bob", "Carol"].enumerated().map { ChatBubbleLoomBench.user(7_770_202 + Int64($0.offset), $0.element, "Bubble") }
    private static let forum = threadChannel(7_770_210, title: "Bubble Forum", flags: [.isForum])
    private static let discussion = threadChannel(7_770_211, title: "Bubble Discussion", flags: [])
    private static let monoforum = threadChannel(7_770_212, title: "Bubble Direct Messages", flags: [.isMonoforum], linkedMonoforumId: channel.id)

    private static func threadChannel(_ id: Int64, title: String, flags: TelegramChannelFlags, linkedMonoforumId: PeerId? = nil) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                        title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: .group(TelegramChannelGroupInfo(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: linkedMonoforumId)
    }

    static func prepare() {
        LabAccount.seed([peer, group, channel, profilesChannel, supergroup, commentsChannel, forum, discussion, monoforum, reviews, rankAdminGroup, repliesUser, verifyCodeUser, secretChat] + members + ChatLoomDrawnVisualCorpus.statusMembers)
        LabAccount.open()
        LabChatHooks.install()
        let environment = ProcessInfo.processInfo.environment
        if environment["SCREENLAB_LOCKDOWN"] == "1" {
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["lockdown_mode_enabled"] = true
            arguments["lockdown_mode_rule_media"] = "ask"
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        let dark = environment["SCREENLAB_DARK"] != nil
        let wallpaper = environment["SCREENLAB_WALLPAPER"] ?? "gradient"
        if environment["SCREENLAB_DRAWN_VERIFY"] == "1" { verifyDrawnTransitions(wallpaper: wallpaper) }
        ChatBubbleCorpus.applyTheme(dark: dark, wallpaper: wallpaper, bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
        ChatBubbleCorpus.setHistoryThemeContext { LabLoom.context($0) }
        if let argument = environment["SCREENLAB_LEAKS"] {
            guard let mode = ChatBubbleLoomBench.Mode(rawValue: argument) else {
                print("SCREENLAB_LEAKS expects host or drawn")
                exit(2)
            }
            leaks(mode: mode, control: environment["SCREENLAB_LEAKS_CONTROL"] == "1")
        }
    }

    private static func side(_ variant: String, verification: ChatBubbleLoomBench.VerificationCapacity? = nil) -> ScreenSide {
        let parts = variant.split(separator: "-").map(String.init)
        let op = parts.first ?? "scroll"
        let count = parts.count > 1 ? Int(parts[1]) ?? 80 : 80
        let isRankAdmin = parts.contains("rankadmin")
        let isGroup = parts.contains("group") || parts.contains("supergroup") || isRankAdmin
        let isSupergroup = parts.contains("supergroup")
        let isReviews = parts.contains("reviews")
        let isSaved = parts.contains("saved")
        let special: Peer? = parts.contains("repliesbot") ? repliesUser : parts.contains("verifycode") ? verifyCodeUser : parts.contains("secret") ? secretChat : nil
        let isProfiles = parts.contains("profiles")
        let isChannel = parts.contains("channel") || isProfiles
        let isComments = parts.contains("comments") && !parts.contains("thread")
        let mode: ChatBubbleLoomBench.Mode = parts.contains("drawn") ? .drawn : .host
        let counts = ProcessInfo.processInfo.environment["SCREENLAB_DRAWN_COUNTS"] == "1"
        let corpus = ChatBubbleCorpus.Family.from(tokens: Set(parts))
        let historyContext = parts.filter { $0 != "comments" || parts.contains("thread") }.compactMap(ChatBubbleLoomBench.HistoryContext.init(rawValue:)).first
        let families: ChatLoomBubbleFamilies? = parts.contains("all") ? .all : nil
        let bench = make(mode: mode, count: count, isGroup: isGroup, isChannel: isChannel, isSupergroup: isSupergroup, isComments: isComments, isReviews: isReviews, isSaved: isSaved, isProfiles: isProfiles, isRankAdmin: isRankAdmin, special: special, verification: verification, measures: counts, corpus: corpus, families: families, historyContext: historyContext)
        let host = Host(bench)
        if op == "react" { bench.prepareReactions() }
        if counts { report(bench, variant: variant, phase: "setup") }
        if let path = ProcessInfo.processInfo.environment["SCREENLAB_RENDER"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                ChatHistoryScene.render(bench.view, to: path + "-loom-\(variant).png")
            }
        }
        return ScreenSide(controller: host, content: host, update: {
            let window = bench.table.window
            func pass() {
                window?.displayIfNeeded()
                Measure.finishPass()
            }
            switch op {
            case "arrive":
                for _ in 0 ..< 10 { bench.append(); pass() }
            case "read":
                for _ in 0 ..< 10 { bench.toggleRead(); pass() }
            case "idle":
                Measure.pump(1)
            case "play":
                checkPlayback(bench, variant: variant, pass: pass)
            case "edit":
                for _ in 0 ..< 5 { bench.edit(); pass() }
            case "react":
                for _ in 0 ..< 4 {
                    bench.react()
                    pass()
                    if let mismatch = bench.reactionPillMismatch() {
                        print("chatbubbles \(variant): \(mismatch)")
                        if !CommandLine.arguments.contains("--shot") { exit(2) }
                    }
                }
            case "resize":
                for width in [max(380, size.width - 140), size.width + 220, size.width - 60, size.width] {
                    bench.table.setFrameSize(NSMakeSize(width, size.height))
                    pass()
                    for _ in 0 ..< 8 { bench.scroll(by: 90); pass() }
                    for _ in 0 ..< 8 { bench.scroll(by: -90); pass() }
                }
            default:
                for direction in [CGFloat(1), -1] {
                    for _ in 0 ..< 60 { bench.scroll(by: 45 * direction); pass() }
                }
            }
            if counts { report(bench, variant: variant, phase: "update") }
        })
    }

    private static func make(mode: ChatBubbleLoomBench.Mode, count: Int, isGroup: Bool = false, isChannel: Bool = false, isSupergroup: Bool = false, isComments: Bool = false, isReviews: Bool = false, isSaved: Bool = false, isProfiles: Bool = false, isRankAdmin: Bool = false, special: Peer? = nil, verification: ChatBubbleLoomBench.VerificationCapacity? = nil, measures: Bool = false, measurementObserver: ChatHistoryMeasurementObserver? = nil, corpus: ChatBubbleCorpus.Family = .text, families: ChatLoomBubbleFamilies? = nil, historyContext: ChatBubbleLoomBench.HistoryContext? = nil) -> ChatBubbleLoomBench {
        let chat: Peer
        switch historyContext {
        case .topic: chat = forum
        case .comments, .replies: chat = discussion
        case .monoforum, .monoforumVertical: chat = monoforum
        case nil: chat = isSaved ? LabAccount.me as Peer : isReviews ? reviews as Peer : isRankAdmin ? rankAdminGroup as Peer : isComments ? commentsChannel as Peer : isChannel ? channel as Peer : isSupergroup ? supergroup as Peer : isGroup ? group as Peer : ProcessInfo.processInfo.environment["SCREENLAB_STATUS_PEER"] == "1" ? ChatLoomDrawnVisualCorpus.statusMembers[0] as Peer : peer as Peer
        }
        let replay = ProcessInfo.processInfo.environment["SCREENLAB_REPLAY_DUMP"].flatMap { ChatCompactUnsupportedDump.load($0, me: LabAccount.me) }
        guard let bench = ChatBubbleLoomBench(context: LabAccount.context!, environment: LabLoom.environment, mode: mode,
                                            chat: replay?.chat ?? special ?? (isProfiles ? profilesChannel as Peer : chat), members: isGroup || isComments || historyContext != nil || isProfiles || isSaved || special is TelegramUser ? members : special is TelegramSecretChat ? [peer] : [], count: count,
                                            size: size, verification: verification, measures: measures, measurementObserver: measurementObserver,
                                            corpus: corpus, families: families, historyContext: historyContext) else {
            fatalError("chatbubbles did not open")
        }
        return bench
    }

    private static var benchmarkCorpus: ChatBubbleCorpus.Family {
        let environment = ProcessInfo.processInfo.environment
        if environment["SCREENLAB_STICKER_CORPUS"] != nil { return .stickers }
        guard let value = environment["SCREENLAB_MEDIA_CORPUS"] else { return .text }
        return ChatBubbleCorpus.Family(rawValue: value) ?? .photo
    }

    static func listBenchSide(mode: ChatBubbleLoomBench.Mode, count: Int) -> ListBenchSide {
        let value = ProcessInfo.processInfo.environment["SCREENLAB_ATTACHMENT_CORPUS"] ?? ""
        let corpus = ChatBubbleCorpus.Family(rawValue: value) ?? benchmarkCorpus
        let environment = ProcessInfo.processInfo.environment
        if corpus != .text { LabImageDecoder.install() }
        let historyContext = environment["SCREENLAB_THREAD"].flatMap(ChatBubbleLoomBench.HistoryContext.init(rawValue:))
        let families: ChatLoomBubbleFamilies? = historyContext != nil || environment["SCREENLAB_STICKER_CORPUS"] != nil || environment["SCREENLAB_REPLY_CORPUS"] != nil ? .all : nil
        let chat = environment["SCREENLAB_GROUP_MEDIA"]
        let bench = make(mode: mode, count: count, isGroup: chat == "group", isChannel: chat == "channel", corpus: corpus,
                         families: chat == nil ? families : .all, historyContext: historyContext)
        let host = Host(bench)
        let permitsHostedBaseline = environment["SCREENLAB_LIST_MEDIA_CORPUS"] == "1" && environment["SCREENLAB_NO_COMPACT"] == "1"
        let side = ScreenSide(controller: host, content: host, update: {}, ready: {
            mode != .drawn || bench.drawnRows > 0 || (permitsHostedBaseline && bench.hostedRows > 0)
        })
        return ListBenchSide(side: side, scroll: { bench.scroll(by: $0) }, ops: [
            ListBenchOp(name: "insert") { bench.append() },
        ], applied: { true }, report: { backingReport(bench.view) })
    }

    private static func checkPlayback(_ bench: ChatBubbleLoomBench, variant: String, pass: () -> Void) {
        func settle() -> (players: Int, playing: Int, playingOutside: Int, playingOffscreen: Int) {
            Measure.pump(0.6)
            return bench.playbackCensus
        }
        let open = settle()
        for _ in 0 ..< 24 { bench.scroll(by: -90); pass() }
        let away = settle()
        for _ in 0 ..< 24 { bench.scroll(by: 90); pass() }
        let back = settle()
        bench.view.isHidden = true
        let hidden = settle()
        bench.view.isHidden = false
        let shown = settle()
        func text(_ c: (players: Int, playing: Int, playingOutside: Int, playingOffscreen: Int)) -> String {
            "\(c.playing)/\(c.players) outside \(c.playingOutside) offscreen \(c.playingOffscreen)"
        }
        print("chatbubbles \(variant) playback open \(text(open)) away \(text(away)) back \(text(back)) hidden \(text(hidden)) shown \(text(shown))")
        let states = [open, away, back, hidden, shown]
        let ok = open.playing > 0 && back.playing > 0 && shown.playing > 0 && hidden.playing == 0
            && states.allSatisfy { $0.playingOffscreen == 0 }
        if !ok {
            print("chatbubbles \(variant): playback check failed")
            exit(2)
        }
    }

    private static func report(_ bench: ChatBubbleLoomBench, variant: String, phase: String) {
        if RowCensus.enabled { RowCensus.report(bench.view, label: "\(variant)-\(phase)") }
        print("chatbubbles \(variant) \(bench.mode.rawValue) \(phase) drawn=\(bench.drawnRows) hosted=\(bench.hostedRows) empty=\(bench.emptyCompactRows) unrealized=\(bench.unrealizedRows) \(bench.compactHostedReport) \(bench.hostTextReport) \(backingReport(bench.view))")
    }

    private static func backingReport(_ view: NSView) -> String {
        guard let root = view.layer, view.window != nil else { return "backing=?" }
        let visible = view.convert(view.visibleRect, to: nil)
        var seen = Set<ObjectIdentifier>()
        var bytes = 0
        var bitmaps = 0
        var layers = 0
        let dump = ProcessInfo.processInfo.environment["SCREENLAB_BACKING_DUMP"] == "1"
        let all = ProcessInfo.processInfo.environment["SCREENLAB_BACKING_ALL"] == "1"
        func walk(_ layer: CALayer) {
            guard !layer.isHidden, layer.opacity > 0 else { return }
            layers += 1
            let frame = root.convert(layer.bounds, from: layer)
            let inWindow = view.convert(frame, to: nil)
            if all || inWindow.intersects(visible), let contents = layer.contents {
                if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                    let image = contents as! CGImage
                    if seen.insert(ObjectIdentifier(image)).inserted {
                        bytes += image.bytesPerRow * image.height
                        bitmaps += 1
                        if dump { print("backing \(type(of: layer)) \(frame.integral) \(image.width)x\(image.height) \(image.bytesPerRow * image.height)") }
                    }
                } else if seen.insert(ObjectIdentifier(contents as AnyObject)).inserted {
                    let size = Int(ceil(layer.bounds.width * layer.contentsScale) * ceil(layer.bounds.height * layer.contentsScale) * 4)
                    bytes += size
                    bitmaps += 1
                    if dump { print("backing \(type(of: layer)) \(frame.integral) store \(size)") }
                }
            }
            layer.sublayers?.forEach(walk)
        }
        walk(root)
        return String(format: "backing=%.2fMB bitmaps=%d layers=%d", Double(bytes) / 1_048_576, bitmaps, layers) + (ProcessInfo.processInfo.environment["SCREENLAB_VM_TAGS"] == "1" ? " " + vmTags() : "")
    }

    private static func vmTags() -> String {
        var totals: [UInt32: UInt64] = [:]
        var address: mach_vm_address_t = 0
        let page = UInt64(vm_page_size)
        while true {
            var size: mach_vm_size_t = 0
            var info = vm_region_extended_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_extended_info_data_t>.size / MemoryLayout<natural_t>.size)
            var object: mach_port_t = 0
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                    mach_vm_region(mach_task_self_, &address, &size, VM_REGION_EXTENDED_INFO, $0, &count, &object)
                }
            }
            guard result == KERN_SUCCESS else { break }
            totals[info.user_tag, default: 0] += UInt64(info.pages_dirtied + info.pages_swapped_out) * page
            address += size
        }
        return "vm=" + totals.sorted { $0.value > $1.value }.prefix(10).map { "\($0.key):\(String(format: "%.1f", Double($0.value) / 1_048_576))" }.joined(separator: ",")
    }

    private static func verificationWindow(_ bench: ChatBubbleLoomBench) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -14000, y: 0), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: window.contentLayoutRect)
        content.wantsLayer = true
        window.contentView = content
        content.addSubview(bench.view)
        window.orderFrontRegardless()
        return window
    }

    private static func settle(_ window: NSWindow) {
        window.displayIfNeeded()
        CATransaction.flush()
        Measure.pump(0.35)
    }

    private static func verifyRetainedWindows(dark: Bool, wallpaper: String) -> [String] {
        autoreleasepool {
            ChatBubbleCorpus.applyTheme(dark: dark, wallpaper: wallpaper)
            let id: Int32 = dark ? 8 : 11
            let variant = "scroll-\(retainedCount)-drawn"
            let windows = (0 ..< 10).map { PerfSide.window(size, index: $0) }
            var opened: [(side: ScreenSide, bench: ChatBubbleLoomBench)] = []
            defer {
                opened.reversed().forEach { PerfSide.close($0.side) }
                windows.reversed().forEach { $0.close() }
            }
            var firstIDs = Set<String>()
            for (index, window) in windows.enumerated() {
                let screen = side(variant, verification: .ordinary)
                guard let host = screen.content as? Host, PerfSide.show(screen, in: window), Measure.spin(until: screen.ready) else {
                    return ["retained window \(index + 1) did not open"]
                }
                let bench = host.bench
                opened.append((screen, bench))
                let firstPaint = bench.verifyDrawnStructure(messageCount: retainedCount)
                if !firstPaint.isEmpty { return firstPaint.map { "window \(index + 1) first paint: \($0)" } }
                print("retained first-paint window=\(index + 1) dark=\(dark) footprintKB=\(Measure.footprintKB()) \(bench.hostTextReport)")
                settle(window)
                let settled = bench.verifyDrawnStructure(messageCount: retainedCount)
                if !settled.isEmpty { return settled.map { "window \(index + 1) settled: \($0)" } }
                if index == 0 { firstIDs = Set(bench.registeredTextIDs) }
                let first = opened[0].bench
                guard first.isUnpreparedAndUnrealized(id),
                      first.hostTextProbe?.liveIDs(Array(firstIDs)) == firstIDs else {
                    return ["#\(id) was prepared or the first scope lost IDs while opening window \(index + 1)"]
                }
            }
            let first = opened[0].bench
            let firstWindow = windows[0]
            firstWindow.orderFrontRegardless()
            settle(firstWindow)
            var scopes = Set<String>()
            var allIDs = Set<String>()
            for (index, ((_, bench), window)) in zip(opened, windows).enumerated() {
                let ids = Set(bench.registeredTextIDs)
                guard bench.fitsCommittedTextBudget, !bench.hasAdmissionRejects else {
                    return ["retained window \(index + 1) failed committed budget or admission checks (\(bench.hostTextReport))"]
                }
                guard window.isVisible, bench.view.window === window, bench.table.frame.size == size,
                      let scope = bench.hostTextScope, scopes.insert(scope).inserted,
                      let probe = bench.hostTextProbe, probe.isAlive, !ids.isEmpty, probe.count == ids.count,
                      probe.liveIDs(Array(ids)) == ids, ids.isDisjoint(with: allIDs) else {
                    return ["retained window lost its own exact registrations"]
                }
                allIDs.formUnion(ids)
                print("retained settled window=\(index + 1) dark=\(dark) footprintKB=\(Measure.footprintKB()) \(bench.hostTextReport)")
            }
            guard opened.count == 10, firstIDs == Set(first.registeredTextIDs),
                  first.hostTextProbe?.liveIDs(Array(allIDs)) == firstIDs else {
                return ["opening the other windows displaced or shared first-window IDs"]
            }
            let failures = first.verifyRetainedFixture(id) { settle(firstWindow) }
            print("retained windows=\(windows.count) messagesPerWindow=\(retainedCount) fixture=#\(id) dark=\(dark) \(first.hostTextReport)")
            return failures
        }
    }

    private static func verifyDrawnTransitions(wallpaper: String) -> Never {
        var failures = verifyRetainedWindows(dark: false, wallpaper: wallpaper)
        failures += verifyRetainedWindows(dark: true, wallpaper: wallpaper)
        failures += verifyMeasurementTeardown(wallpaper: wallpaper)
        if failures.isEmpty {
            print("verified retained text ink and measurement teardown")
        } else {
            failures.forEach { print($0) }
        }
        exit(failures.isEmpty ? 0 : 2)
    }

    private static func verifyMeasurementTeardown(wallpaper: String) -> [String] {
        ChatBubbleCorpus.applyTheme(dark: false, wallpaper: wallpaper)
        var bench: ChatBubbleLoomBench?
        var completedWidths: [CGFloat] = []
        var pendingWidth: CGFloat?
        var observedIDs = Set<String>()
        let observer = ChatHistoryMeasurementObserver { width in
            completedWidths.append(width)
            guard let current = bench else { return }
            pendingWidth = current.scheduledDrawnMeasurementWidth
            observedIDs.formUnion(current.registeredTextIDs)
            bench = nil
        }
        let fixture: (ChatHistoryMeasurementHandle, NSWindow, ChatBubbleRegistryProbe, [(String, () -> Bool)])? = autoreleasepool {
            let opened = make(mode: .drawn, count: 80, verification: .ordinary, measurementObserver: observer)
            bench = opened
            let window = verificationWindow(opened)
            settle(window)
            observedIDs.formUnion(opened.registeredTextIDs)
            guard let probe = opened.hostTextProbe, !observedIDs.isEmpty,
                  probe.count == observedIDs.count, probe.liveIDs(Array(observedIDs)) == observedIDs,
                  let installed = opened.measurementObserver, installed === observer else {
                window.close()
                bench = nil
                return nil
            }
            let owners = opened.probes().filter { ["bench", "host", "list", "loomView", "drawnRows", "images", "registry"].contains($0.0) }
            return (opened.measurementHandle, window, probe, owners)
        }
        guard let (table, window, probe, owners) = fixture else { return ["missing measurement teardown fixture"] }
        defer {
            bench = nil
            window.close()
        }

        func checkTeardown(expectedWidths: [CGFloat]) -> [String] {
            var failures: [String] = []
            let attachedWindow = table.window
            if attachedWindow !== window {
                failures.append("measurement teardown table window expected=\(window.windowNumber) actual=\(String(describing: attachedWindow?.windowNumber))")
            }
            let installed = table.observer
            if installed !== observer {
                failures.append("measurement teardown observer expected=\(ObjectIdentifier(observer)) actual=\(String(describing: installed.map { ObjectIdentifier($0) }))")
            }
            if completedWidths != expectedWidths {
                failures.append("measurement teardown callbacks expected=\(expectedWidths) actual=\(completedWidths)")
            }
            let aliveOwners = owners.filter { $0.1() }.map(\.0)
            if owners.count != 7 || !aliveOwners.isEmpty {
                failures.append("measurement teardown owner probes=\(owners.count)/7 alive=\(aliveOwners)")
            }
            let registryAlive = probe.isAlive
            let registryCount = probe.count
            let liveIDs = probe.liveIDs(Array(observedIDs)).sorted()
            if registryAlive || registryCount != 0 || !liveIDs.isEmpty {
                failures.append("measurement teardown registry alive=\(registryAlive) count=\(registryCount) liveIDs=\(liveIDs)")
            }
            return failures
        }

        let width = table.frame.width
        let releasedWithPendingMeasurement = autoreleasepool {
            table.setFrameSize(NSMakeSize(width + 1, table.frame.height))
            guard Measure.spin(until: { bench == nil }, timeout: 2), pendingWidth == width + 1 else { return false }
            settle(window)
            return true
        }
        guard releasedWithPendingMeasurement else {
            return ["measurement teardown bench alive=\(bench != nil) pending width expected=\(width + 1) actual=\(String(describing: pendingWidth)) callbacks=\(completedWidths)"]
        }
        let failures = checkTeardown(expectedWidths: [width + 1])
        guard failures.isEmpty else { return failures }

        let receivedSubsequentMeasurement = autoreleasepool {
            table.setFrameSize(NSMakeSize(width + 2, table.frame.height))
            guard Measure.spin(until: { completedWidths.count >= 2 }, timeout: 2) else { return false }
            settle(window)
            return true
        }
        if !receivedSubsequentMeasurement {
            return ["restored observer timed out waiting for a subsequent measurement"] + checkTeardown(expectedWidths: [width + 1, width + 2])
        }
        return checkTeardown(expectedWidths: [width + 1, width + 2])
    }

    private static func leaks(mode: ChatBubbleLoomBench.Mode, control: Bool) -> Never {
        struct CycleSample {
            let owners: [(String, () -> Bool)]
            let aliveAtCapture: [String]
            let scope: String?
            let registryProbe: ChatBubbleRegistryProbe?
            let currentIDs: Set<String>
            let observedIDs: Set<String>
        }
        struct Liveness {
            let owners: [String]
            let registryAlive: Bool
            let registryCount: Int
            let remainingIDs: Set<String>

            var registryReleased: Bool { !registryAlive && registryCount == 0 && remainingIDs.isEmpty }
            var released: Bool { owners.isEmpty && registryReleased }
        }

        let expectedOwners: [String]
        switch mode {
        case .source:
            expectedOwners = ["bench", "interaction", "table", "view"]
        case .host:
            expectedOwners = ["bench", "host", "interaction", "list", "loomView", "table", "view"]
        case .drawn:
            expectedOwners = ["bench", "drawnRows", "host", "images", "interaction", "list", "loomView", "registry", "table", "view"]
        }

        var samples: [CycleSample] = []
        var pin: ChatBubbleLoomBench?
        var cyclesWithText = 0
        var completed = 0
        for iteration in 0 ..< 10 {
            autoreleasepool {
                let bench = make(mode: mode, count: 80, verification: .ordinary, corpus: benchmarkCorpus)
                let window = verificationWindow(bench)
                settle(window)
                var observed = Set(bench.registeredTextIDs)
                for _ in 0 ..< 20 {
                    bench.scroll(by: 45)
                    window.displayIfNeeded()
                    Measure.finishPass()
                }
                bench.append()
                Measure.pump(0.3)
                observed.formUnion(bench.registeredTextIDs)
                bench.edit()
                Measure.pump(0.3)
                let ids = Set(bench.registeredTextIDs)
                observed.formUnion(ids)
                let scope = bench.hostTextScope
                let probe = bench.hostTextProbe
                if let scope, let probe, !ids.isEmpty, ids.allSatisfy({ $0.hasPrefix(scope + "/") }),
                   probe.liveIDs(Array(observed)) == ids, probe.count == ids.count, probe.cost > 0 {
                    cyclesWithText += 1
                }
                print("cycle=\(iteration + 1) \(bench.hostTextReport)")
                let owners = bench.probes()
                let aliveAtCapture = owners.filter { $0.1() }.map(\.0).sorted()
                samples.append(CycleSample(owners: owners, aliveAtCapture: aliveAtCapture, scope: scope, registryProbe: probe,
                                           currentIDs: ids, observedIDs: observed))
                if control, iteration == 0 { pin = bench }
                bench.view.removeFromSuperview()
                window.contentView = nil
                window.orderOut(nil)
                window.close()
                completed += 1
            }
            autoreleasepool { Measure.pump(0.1) }
        }
        autoreleasepool { Measure.pump(0.6) }
        let allObserved = Array(samples.reduce(into: Set<String>()) { $0.formUnion($1.observedIDs) })
        func observe() -> [Liveness] {
            autoreleasepool {
                samples.map { sample in
                    let probe = sample.registryProbe
                    let ids = control ? allObserved : Array(sample.observedIDs)
                    return Liveness(owners: sample.owners.filter { $0.1() }.map(\.0).sorted(),
                                    registryAlive: probe?.isAlive ?? false, registryCount: probe?.count ?? 0,
                                    remainingIDs: probe?.liveIDs(ids) ?? [])
                }
            }
        }

        let before = withExtendedLifetime(pin) { observe() }
        let alive = before.flatMap(\.owners)
        let groups = Dictionary(grouping: samples.flatMap(\.owners), by: { $0.0 })
        if control { print("phase=pre-clear mode=\(mode.rawValue)") }
        for name in groups.keys.sorted() {
            let total = groups[name]?.count ?? 0
            let leaked = alive.filter { $0 == name }.count
            print("\(mode.rawValue) \(name): \(leaked == 0 ? "freed" : "LEAKED") \(leaked)/\(total) alive")
        }
        let sampled = samples.count == 10 && samples.allSatisfy {
            $0.owners.map(\.0).sorted() == expectedOwners && $0.aliveAtCapture == expectedOwners
        }
        let noScopes = samples.allSatisfy { $0.scope == nil }
        let noRegistryProbes = samples.allSatisfy { $0.registryProbe == nil }
        let noRegistryIDs = samples.allSatisfy { $0.currentIDs.isEmpty && $0.observedIDs.isEmpty }
        let scoped = Set(samples.compactMap(\.scope)).count == 10 && samples.allSatisfy { sample in
            guard let scope = sample.scope else { return false }
            return sample.currentIDs.isSubset(of: sample.observedIDs)
                && sample.observedIDs.allSatisfy { $0.hasPrefix(scope + "/") }
        }
        let registryExercised = mode == .drawn ? cyclesWithText == 10 && scoped : noScopes && noRegistryProbes && noRegistryIDs
        let exercised = completed == 10 && sampled && registryExercised
        print("registry captured=\(samples.reduce(0) { $0 + $1.observedIDs.count }) remaining=\(before.reduce(0) { $0 + $1.remainingIDs.count }) cyclesWithText=\(cyclesWithText) completed=\(completed)")
        if !exercised {
            print("sampled=\(sampled) expectedOwners=\(expectedOwners) scoped=\(scoped) noScopes=\(noScopes) noRegistryProbes=\(noRegistryProbes) noRegistryIDs=\(noRegistryIDs)")
        }
        guard control else {
            let clean = exercised && before.allSatisfy(\.released)
            if clean { print("no leaks") }
            exit(clean ? 0 : 2)
        }

        let pinWasSet = autoreleasepool { pin != nil }
        let pinnedRegistryDetected = before.first.map { actual in
            if mode != .drawn { return actual.registryReleased }
            let expected = samples[0].currentIDs
            return actual.registryAlive && actual.registryCount == expected.count && !expected.isEmpty
                && actual.remainingIDs == expected
        } ?? false
        let detected = pinWasSet && before.first?.owners == expectedOwners && pinnedRegistryDetected
            && before.dropFirst().allSatisfy(\.released)
        if !exercised || !detected {
            print("phase=pre-clear pinnedRegistryDetected=\(pinnedRegistryDetected)")
            for (index, result) in before.enumerated() {
                print("phase=pre-clear cycle=\(index + 1) probes=\(samples[index].owners.map(\.0).sorted()) capturedOwners=\(samples[index].aliveAtCapture) owners=\(result.owners) scope=\(samples[index].scope ?? "nil") registryAlive=\(result.registryAlive) registryCount=\(result.registryCount) remainingIDs=\(result.remainingIDs.sorted())")
            }
        }

        autoreleasepool { pin = nil }
        autoreleasepool { Measure.pump(0.6) }
        let after = observe()
        for (index, result) in after.enumerated() {
            print("phase=post-clear cycle=\(index + 1) owners=\(result.owners) scope=\(samples[index].scope ?? "nil") registryAlive=\(result.registryAlive) registryCount=\(result.registryCount) remainingIDs=\(result.remainingIDs.sorted())")
        }
        let released = after.allSatisfy(\.released)
        print("control detected=\(detected) exercised=\(exercised) released=\(released)")
        exit(detected && exercised && released ? 2 : 3)
    }

    final class Host: ViewController {
        let bench: ChatBubbleLoomBench

        init(_ bench: ChatBubbleLoomBench) {
            self.bench = bench
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            bench.view.frame = view.bounds
            bench.view.autoresizingMask = [.width, .height]
            view.addSubview(bench.view)
            readyOnce()
        }
    }
}
