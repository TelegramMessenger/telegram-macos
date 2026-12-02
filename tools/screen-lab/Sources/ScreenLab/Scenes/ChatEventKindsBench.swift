import AppKit
import ChatHistoryModel
import ChatUI
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

enum ChatEventKindsBench {
    private typealias Controller = ChatController<LabAccountContext>

    private static let size = NSSize(width: 600, height: 800)
    private static let environment = ProcessInfo.processInfo.environment
    private static let baseTimestamp: Int32 = {
        let day = DateComponents(year: 2025, month: 11, day: 27, hour: 12)
        return Int32(Calendar(identifier: .gregorian).date(from: day)!.timeIntervalSince1970)
    }()

    private static let members: [Peer] = [ChatHistoryLoomBench.user(7_770_411, "Alice", "Kind"), ChatHistoryLoomBench.user(7_770_412, "Bob", "Kind")]
    private static let person = ChatHistoryLoomBench.user(7_770_401, "Kind", "Private")
    private static let group = ChatBubbleLoomBench.group(7_770_402, title: "Kind Group")
    private static let channel = makeChannel(7_770_403, title: "Kind Channel", info: .broadcast(.init(flags: [])))
    private static let supergroup = makeChannel(7_770_404, title: "Kind Supergroup", info: .group(.init(flags: [])))
    private static let bot = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_405)), accessHash: nil,
                                          firstName: "Kind", lastName: "Bot", username: "kind_bot", phone: nil, photo: [],
                                          botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil,
                                          usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                          profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    private static let secretPeer = ChatHistoryLoomBench.user(7_770_406, "Kind", "Secret")
    private static let secret = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7_770_407)), creationDate: 0,
                                                   regularPeerId: secretPeer.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)

    private static func makeChannel(_ id: Int64, title: String, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                        title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: info, flags: [], restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private enum Tail: String {
        case text
        case service
        case album
        case sticker
        case pendingMedia
    }

    private struct Kind {
        let name: String
        let peer: Peer
        var authors: [PeerId] = []
        var tail: Tail = .text
        var unreadOpen = false
        var scrollUp: CGFloat = 0
        var secret = false
        var expectsSlide = true
        var messages: Int32 = 60
        var gapArrival = false
        var onlyWhenNamed = false
    }

    private static let people: [Peer] = (0 ..< 12).map { ChatHistoryLoomBench.user(7_770_420 + Int64($0), "Kind", "Person \($0)") }

    private static var kinds: [Kind] {
        [
            Kind(name: "private", peer: person),
            Kind(name: "group-avatars", peer: group, authors: members.map(\.id)),
            Kind(name: "channel", peer: channel, onlyWhenNamed: true),
            Kind(name: "supergroup", peer: supergroup, authors: members.map(\.id), onlyWhenNamed: true),
            Kind(name: "bot", peer: bot),
            Kind(name: "secret", peer: secret, secret: true),
            Kind(name: "service-last", peer: people[0], tail: .service),
            Kind(name: "album-last", peer: people[1], tail: .album),
            Kind(name: "sticker-last", peer: people[2], tail: .sticker),
            Kind(name: "pending-media-last", peer: people[3], tail: .pendingMedia),
            Kind(name: "unread-open", peer: people[4], unreadOpen: true),
            Kind(name: "unread-open-short", peer: people[5], unreadOpen: true, messages: 12),
            Kind(name: "short-chat", peer: people[6], messages: 4),
            Kind(name: "slightly-above", peer: people[7], scrollUp: 1.5),
            Kind(name: "reading-above", peer: people[8], scrollUp: 240, expectsSlide: false),
            Kind(name: "gap-arrival", peer: people[9], gapArrival: true),
        ]
    }

    private static func transact<T>(_ postbox: Postbox, _ body: @escaping (Transaction) -> T) -> T? {
        var result: T?
        let disposable = (postbox.transaction(body) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        guard Measure.spin(until: { result != nil }, timeout: 10) else { return nil }
        return result
    }

    private struct Fixture {
        let kind: Kind
        let accountId: PeerId
        let photos: [Int32: TelegramMediaImage]

        var peerId: PeerId { kind.peer.id }
        var namespace: MessageId.Namespace { kind.secret ? Namespaces.Message.Local : Namespaces.Message.Cloud }

        func author(_ value: Int32) -> PeerId {
            if kind.peer is TelegramChannel, case .broadcast = (kind.peer as! TelegramChannel).info {
                return peerId
            }
            if kind.authors.isEmpty {
                return kind.secret ? secretPeer.id : peerId
            }
            return kind.authors[Int(value) % kind.authors.count]
        }

        func outgoing(_ value: Int32) -> Bool {
            if kind.peer is TelegramChannel, case .broadcast = (kind.peer as! TelegramChannel).info {
                return false
            }
            return value % 3 == 0 && value < kind.messages
        }

        func message(_ value: Int32, incoming: Bool? = nil) -> StoreMessage {
            let isIncoming = incoming ?? !outgoing(value)
            var media: [Media] = []
            var groupingKey: Int64?
            var text = "Kind \(kind.name) message \(value) " + String(repeating: "words ", count: Int(value % 5) * 3)
            if value == kind.messages || (kind.tail == .album && value == kind.messages - 1) {
                switch kind.tail {
                case .text:
                    break
                case .service:
                    media = [TelegramMediaAction(action: .pinnedMessageUpdated)]
                    text = ""
                case .album:
                    media = photos[value].map { [$0] } ?? []
                    groupingKey = 9
                    text = ""
                case .sticker:
                    media = ChatBubbleCorpus.media(value, family: .stickers)
                    text = ""
                case .pendingMedia:
                    media = [ChatOpenLoomBench.benchmarkPendingPhoto(9_000 + value)]
                    text = ""
                }
            }
            let authorId = isIncoming ? author(value) : accountId
            if kind.secret {
                return StoreMessage(peerId: peerId, namespace: namespace, customStableId: nil, globallyUniqueId: Int64(value) + 77_000, groupingKey: groupingKey,
                                    threadId: nil, timestamp: baseTimestamp + value, flags: isIncoming ? [.Incoming] : [], tags: [], globalTags: [],
                                    localTags: [], forwardInfo: nil, authorId: authorId, text: text, attributes: [], media: media)
            }
            return StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: value), customStableId: nil, globallyUniqueId: nil,
                                groupingKey: groupingKey, threadId: nil, timestamp: baseTimestamp + value, flags: isIncoming ? [.Incoming] : [],
                                tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: authorId, text: text, attributes: [], media: media)
        }

        func seed(_ postbox: Postbox) -> Bool {
            let count = kind.messages
            return transact(postbox) { transaction in
                if kind.secret {
                    _ = transaction.addMessages((1 ... count).map { message($0) }, location: .Random)
                    return true
                }
                _ = transaction.addMessages((1 ... count).map { message($0) }, location: .UpperHistoryBlock)
                transaction.removeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... Int32.max)
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: .id(count))
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: 1_000, invalidatedPts: nil, synchronizedUntilMessageId: count))
                }
                let read = kind.unreadOpen ? count - 4 : count
                transaction.resetIncomingReadStates([peerId: [
                    namespace: .idBased(maxIncomingReadId: read, maxOutgoingReadId: count, maxKnownId: count, count: kind.unreadOpen ? 4 : 0, markedUnread: false)
                ]])
                return transaction.getMessage(MessageId(peerId: peerId, namespace: namespace, id: count)) != nil
            } == true
        }
    }

    private struct Trace {
        var first: CGFloat?
        var last: CGFloat?
        var settled: CGFloat?
        var samples = 0
        var frames = 0
        var commits: UInt32?

        var travel: CGFloat {
            guard let first, let settled else { return 0 }
            return abs(first - settled)
        }
    }

    private static func follow(_ id: () -> MessageId?, controller: Controller, window: NSWindow, seconds: Double = 0.45) -> Trace {
        var trace = Trace()
        let begin = CACurrentMediaTime()
        let startCommits = CACommitCounter.read()
        while CACurrentMediaTime() - begin < seconds {
            window.displayIfNeeded()
            Measure.pump(1.0 / 120)
            CATransaction.flush()
            trace.frames += 1
            guard let id = id(), let frame = controller.benchmarkPresentedFrame(id), frame.height > 0 else { continue }
            if trace.first == nil { trace.first = frame.minY }
            trace.last = frame.minY
            trace.samples += 1
        }
        if let startCommits, let end = CACommitCounter.read() {
            trace.commits = end &- startCommits
        }
        Measure.pump(0.3)
        window.displayIfNeeded()
        CATransaction.flush()
        if let id = id() {
            trace.settled = controller.benchmarkPresentedFrame(id)?.minY
        }
        return trace
    }

    static func run(_ options: ChatUpdateOptions) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        LabAccount.seed([person, group, channel, supergroup, bot, secretPeer, secret] + members + people)
        LabAccount.open()
        LabChatHooks.install()
        ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
        ChatInputUIHooks.install(.placeholder)
        if !ChatHistoryModelHooks.isInstalled { ChatHistoryModelHooks.install(.placeholder) }
        guard let context = LabAccount.context else { return false }
        let postbox = context.account.postbox
        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in false }, mainWindow: { [weak window] in window! },
                                       detectExternalURL: { _ in nil }, loomEnvironment: { _ in LabLoom.environment }))
        let rootController = ViewController()
        let navigation = MajorNavigationController(ViewController.self, rootController, window)
        navigation.loadViewIfNeeded(root.bounds)
        navigation.view.frame = root.bounds
        root.addSubview(navigation.view)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        Measure.pump(0.5)
        let only = environment["CHATKINDS_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        print("chatkinds viewport=600x800 scale=\(window.backingScaleFactor)")
        var failures: [String] = []
        var nextValue: Int32 = 500
        return ChatOpenLoomBench.withDrawnChat {
            for kind in kinds where only.map({ $0.contains(kind.name) }) ?? !kind.onlyWhenNamed {
                let photoIds = kind.tail == .album ? [kind.messages - 1, kind.messages] : []
                let fixture = Fixture(kind: kind, accountId: context.peerId, photos: ChatOpenLoomBench.benchmarkPhotos(photoIds, mediaBox: postbox.mediaBox))
                guard fixture.seed(postbox) else {
                    print("chatkinds kind=\(kind.name) seeding failed FAIL")
                    failures.append(kind.name)
                    continue
                }
                let controller = ChatController(context: context, chatLocation: .peer(kind.peer.id))
                navigation.push(controller, false)
                let opened = Measure.spin(until: {
                    window.displayIfNeeded()
                    return navigation.controller === controller && controller.benchmarkFirstHistoryFrameReady
                }, timeout: 30)
                guard opened else {
                    print("chatkinds kind=\(kind.name) open timed out FAIL")
                    failures.append(kind.name)
                    navigation.back(animated: false)
                    continue
                }
                Measure.pump(0.6)
                window.displayIfNeeded()
                if kind.scrollUp > 0 {
                    controller.benchmarkScroll(by: -kind.scrollUp)
                    Measure.pump(0.4)
                    window.displayIfNeeded()
                }
                let mode = controller.benchmarkPositionMode

                nextValue += 1
                let incomingValue = kind.secret ? Int32(0) : kind.messages + (kind.gapArrival ? 3 : 1)
                var incomingId: MessageId?
                let uniqueIncoming = Int64(nextValue) + 88_000
                let added = transact(postbox) { transaction -> MessageId? in
                    if kind.secret {
                        let store = StoreMessage(peerId: kind.peer.id, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: uniqueIncoming,
                                                 groupingKey: nil, threadId: nil, timestamp: baseTimestamp + 1000, flags: [.Incoming], tags: [], globalTags: [],
                                                 localTags: [], forwardInfo: nil, authorId: secretPeer.id, text: "Kind incoming", attributes: [], media: [])
                        return transaction.addMessages([store], location: .Random)[uniqueIncoming]
                    }
                    _ = transaction.addMessages([fixture.message(incomingValue, incoming: true)], location: kind.gapArrival ? .UpperHistoryBlock : .InOrder)
                    return MessageId(peerId: kind.peer.id, namespace: Namespaces.Message.Cloud, id: incomingValue)
                }
                incomingId = added ?? nil
                let incoming = follow({ incomingId }, controller: controller, window: window)
                let incomingEvents = controller.benchmarkHistoryEvents
                let incomingSlides = incoming.travel >= 8
                let incomingOk = kind.expectsSlide ? incomingSlides : incoming.travel < 0.5
                let verdict = incomingOk ? "ok" : "FAIL"
                print("chatkinds kind=\(kind.name) event=incoming mode=\(mode) travelPt=\(String(format: "%.1f", incoming.travel)) samples=\(incoming.samples) frames=\(incoming.frames) commits=\(incoming.commits.map(String.init) ?? "-") events=[\(incomingEvents)] \(verdict)")
                if !incomingOk { failures.append("\(kind.name):incoming") }

                if kind.expectsSlide {
                    Measure.pump(0.3)
                    if kind.scrollUp > 0 {
                        controller.benchmarkScrollToNewest()
                        Measure.pump(0.5)
                        controller.benchmarkScroll(by: -kind.scrollUp)
                        Measure.pump(0.4)
                        window.displayIfNeeded()
                    }
                    let unique = Int64(nextValue) + 99_000
                    var localId: MessageId?
                    localId = transact(postbox) { transaction -> MessageId? in
                        let store = StoreMessage(peerId: kind.peer.id, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: unique,
                                                 groupingKey: nil, threadId: nil, timestamp: baseTimestamp + 2000, flags: [.Unsent],
                                                 tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: context.peerId,
                                                 text: "Kind own send", attributes: [], media: [])
                        return transaction.addMessages([store], location: .Random)[unique]
                    } ?? nil
                    let send = follow({ localId }, controller: controller, window: window)
                    let sendEvents = controller.benchmarkHistoryEvents
                    let rises = send.travel >= 8
                    print("chatkinds kind=\(kind.name) event=own-send travelPt=\(String(format: "%.1f", send.travel)) samples=\(send.samples) frames=\(send.frames) commits=\(send.commits.map(String.init) ?? "-") events=[\(sendEvents)] \(rises ? "ok" : "FAIL")")
                    if !rises { failures.append("\(kind.name):send") }
                }
                if kind.gapArrival, let arrival = incomingId {
                    Measure.pump(0.3)
                    window.displayIfNeeded()
                    CATransaction.flush()
                    let before = controller.benchmarkPresentedFrame(arrival)?.minY
                    let gap = (kind.messages + 1 ... incomingValue - 1).map { fixture.message($0, incoming: true) }
                    _ = transact(postbox) { transaction -> Bool in
                        _ = transaction.addMessages(gap, location: .InOrder)
                        return true
                    }
                    var worst: CGFloat = 0
                    let begin = CACurrentMediaTime()
                    while CACurrentMediaTime() - begin < 0.6 {
                        window.displayIfNeeded()
                        Measure.pump(1.0 / 120)
                        CATransaction.flush()
                        if let before, let y = controller.benchmarkPresentedFrame(arrival)?.minY {
                            worst = max(worst, abs(y - before))
                        }
                    }
                    Measure.pump(0.3)
                    window.displayIfNeeded()
                    let filled = gap.allSatisfy { message in
                        guard case let .Id(id) = message.id else { return false }
                        return controller.benchmarkPresentedFrame(id) != nil
                    }
                    let kept = before != nil && worst <= 0.5 && filled
                    print("chatkinds kind=\(kind.name) event=hole-fill filledRows=\(filled) arrivalShiftPt=\(String(format: "%.2f", worst)) events=[\(controller.benchmarkHistoryEvents)] \(kept ? "ok" : "FAIL")")
                    if !kept { failures.append("\(kind.name):fill") }
                }
                navigation.back(animated: false)
                _ = Measure.spin(until: { navigation.controller === rootController })
                Measure.pump(0.2)
            }
            print("chatkinds failures=\(failures.count) \(failures.joined(separator: ","))")
            return failures.isEmpty
        }
    }
}
