import AppKit
import ChatHistoryModel
import ChatUI
import InputDataUI
import InputView
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

enum ChatUpdateBenchScene {
    private typealias Controller = ChatController<LabAccountContext>

    private static let peer = ChatHistoryLoomBench.user(7_770_095, "Update", "Bench")
    private static let alternatePeer = ChatHistoryLoomBench.user(7_770_096, "Another", "Bench")
    private static let size = NSSize(width: 600, height: 800)
    private static let traces = ProcessInfo.processInfo.environment["CHATUPDATE_TRACE"] != nil
    private static let baseTimestamp: Int32 = {
        let day = DateComponents(year: 2025, month: 11, day: 27, hour: 12)
        return Int32(Calendar(identifier: .gregorian).date(from: day)!.timeIntervalSince1970)
    }()

    private struct History {
        let peerId: PeerId
        let accountId: PeerId
        let count: Int32
        let photos: [Int32: TelegramMediaImage]
        let serviceMedia: Bool
        var rich = false

        var spoilerId: MessageId { id(count - 6) }
        var editId: MessageId { id(count - 2) }
        var reactionId: MessageId { id(count - 1) }
        var readId: MessageId { id(count) }
        var incomingId: MessageId { id(count + 1) }

        func id(_ value: Int32) -> MessageId {
            MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value)
        }

        func message(_ value: Int32, incoming: Bool? = nil, nextDay: Bool = false) -> StoreMessage {
            if rich, let special = richMessage(value) { return special }
            let album = serviceMedia && (value == count - 12 || value == count - 11)
            let isIncoming = incoming ?? (value < count - 3 && (album || value % 3 != 0))
            let spoiler = value == spoilerId.id
            let media: [Media]
            if let photo = photos[value] {
                media = [photo]
            } else if serviceMedia && value < count - 16 && value.isMultiple(of: 4) {
                media = [TelegramMediaAction(action: .phoneCall(callId: Int64(value), discardReason: nil, duration: 15, isVideo: false))]
            } else {
                media = []
            }
            return StoreMessage(id: id(value), customStableId: nil, globallyUniqueId: nil,
                                groupingKey: album ? 1 : nil, threadId: nil, timestamp: baseTimestamp + value + (nextDay ? 86_400 : 0),
                                flags: isIncoming ? [.Incoming] : [], tags: [], globalTags: [],
                                localTags: [], forwardInfo: nil, authorId: isIncoming ? peerId : accountId,
                                text: "Update bench message \(value) " + String(repeating: "text ", count: Int(value % 7)),
                                attributes: spoiler ? [MediaSpoilerMessageAttribute()] : value == count ? [ReplyMessageAttribute(messageId: editId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] : [], media: media)
        }

        func richMessage(_ value: Int32) -> StoreMessage? {
            let offset = count - value
            guard [1, 2, 3, 4, 5, 7, 8].contains(offset) else { return nil }
            var text = ""
            var media: [Media] = []
            var attributes: [MessageAttribute] = []
            var groupingKey: Int64?
            switch offset {
            case 1:
                text = "Link https://telegram.org/blog in the opening viewport"
                attributes = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 5 ..< 30, type: .Url)])]
            case 2:
                text = "Mention @durov, read the new series here, #news $TON /start mail@telegram.org +12025550123"
                attributes = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 8 ..< 14, type: .Mention),
                                                                      MessageTextEntity(range: 21 ..< 35, type: .TextUrl(url: "https://telegram.org/blog")),
                                                                      MessageTextEntity(range: 42 ..< 47, type: .Hashtag),
                                                                      MessageTextEntity(range: 48 ..< 52, type: .Hashtag),
                                                                      MessageTextEntity(range: 53 ..< 59, type: .BotCommand),
                                                                      MessageTextEntity(range: 60 ..< 77, type: .Email),
                                                                      MessageTextEntity(range: 78 ..< 90, type: .PhoneNumber)])]
            case 3:
                media = photos[value].map { [$0] } ?? []
            case 4, 5:
                media = photos[value].map { [$0] } ?? []
                groupingKey = 2
            case 7:
                media = ChatBubbleCorpus.media(value, family: .stickers)
            default:
                text = "😀"
            }
            return StoreMessage(id: id(value), customStableId: nil, globallyUniqueId: nil,
                                groupingKey: groupingKey, threadId: nil, timestamp: baseTimestamp + value,
                                flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId,
                                text: text, attributes: attributes, media: media)
        }

        func seed(_ postbox: Postbox) -> Bool {
            transact(postbox) { transaction in
                _ = transaction.addMessages((1 ... count).map { message($0) }, location: .UpperHistoryBlock)
                transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud, anchor: .id(count))
                setReadFrontier(count / 2, knownId: count, transaction: transaction)
                let presence = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: baseTimestamp)
                transaction.updatePeerPresencesInternal(presences: [peerId: presence], merge: { _, updated in updated })
                guard let first = transaction.getMessage(id(1)), let last = transaction.getMessage(readId),
                      let spoiler = transaction.getMessage(spoilerId), first.id == id(1), last.id == readId,
                      rich || !last.flags.contains(.Incoming), !spoiler.media.isEmpty,
                      spoiler.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else { return false }
                return true
            } == true
        }

        func setReadFrontier(_ frontier: Int32, knownId: Int32, transaction: Transaction) {
            transaction.resetIncomingReadStates([peerId: [
                Namespaces.Message.Cloud: .idBased(maxIncomingReadId: knownId, maxOutgoingReadId: frontier,
                                                  maxKnownId: knownId, count: 0, markedUnread: false)
            ]])
        }
    }

    private static func printHistoryAnchor(_ postbox: Postbox, history: History, after stage: String) {
        let state = transact(postbox) { transaction -> String in
            let anchor: String
            switch transaction.getMessageHistoryAnchor(peerId: history.peerId, namespace: Namespaces.Message.Cloud) {
            case let .some(.id(id)):
                anchor = "id(\(id))"
            case .some(.none):
                anchor = "none"
            case nil:
                anchor = "unkept"
            }
            let holes = transaction.getHoles(peerId: history.peerId, namespace: Namespaces.Message.Cloud).rangeView
                .map { "[\($0.lowerBound),\($0.upperBound - 1)]" }
            return "anchor=\(anchor) holes=\(holes.isEmpty ? "none" : holes.joined(separator: ","))"
        }
        print("chatupdate \(state ?? "anchor=unknown holes=unknown") after=\(stage) peer=\(history.peerId.id._internalGetInt64Value())")
        fflush(stdout)
    }

    private static func transact<T>(_ postbox: Postbox, _ body: @escaping (Transaction) -> T) -> T? {
        let result = transactionResult(postbox.transaction(body), timeout: 10)
        if result == nil { print("chatupdate transaction timed out") }
        return result
    }

    private static func transactionResult<T>(_ signal: Signal<T, NoError>, timeout: Double) -> T? {
        var result: T?
        let disposable = (signal |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        guard Measure.spin(until: { result != nil }, timeout: timeout) else { return nil }
        return result
    }

    private static func checkTransactions(_ postbox: Postbox, history: History) -> Bool {
        let stored = postbox.transaction { $0.getMessage(history.readId) != nil }
        let missing = postbox.transaction { $0.getMessage(history.incomingId) != nil }
        let delayed = stored |> delay(0.05, queue: .mainQueue())
        let delivered = transactionResult(delayed, timeout: 1) == true
        let rejected = transactionResult(missing, timeout: 1) == false
        let timedOut = transactionResult(Signal<Bool, NoError>.never(), timeout: 0.005) == nil
        print("chatupdate fixtureTransactions delayed=\(delivered) missing=\(rejected) timeout=\(timedOut)")
        return delivered && rejected && timedOut
    }

    private static func edit(_ transaction: Transaction, id: MessageId, text: String? = nil, attribute: MessageAttribute? = nil) {
        transaction.updateMessage(id, update: { message in
            let attributes = attribute.map { message.attributes + [$0] } ?? message.attributes
            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId,
                                        groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp,
                                        flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags,
                                        localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id,
                                        text: text ?? message.text, attributes: attributes, media: message.media))
        })
    }

    private static func read(_ controller: Controller, _ id: MessageId) -> Bool? {
        if case let .MessageEntry(_, _, read, _, _, _, _)? = controller.benchmarkEntry(id) { return read }
        return nil
    }

    private static func footprintBytes() -> Int {
        Int(Measure.footprintKB() * 1024)
    }

    private static func contentLayers(_ layer: CALayer?) -> Int {
        guard let layer, !layer.isHidden else { return 0 }
        return (layer.contents != nil ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + contentLayers($1) }
    }

    private static func stage(_ name: String) {
        guard traces else { return }
        print("chatupdate stage=\(name)")
        fflush(stdout)
    }

    private static func verifyContents(_ controller: Controller, history: History, expected: Int32, full: Bool) -> Bool {
        guard let status = controller.benchmarkHistoryStatus, status.isComplete,
              let contents = controller.benchmarkHistoryContents() else {
            print("chatupdate model or runtime did not finish applying")
            return false
        }
        let original = Set(contents.originalIds)
        let displayed = Set(contents.modelIds)
        let expectedIds = Set((1 ... expected).map(history.id))
        let bounds = "\(contents.earlierId?.id.description ?? "none")…\(contents.laterId?.id.description ?? "none")"
        let latest = contents.originalIds.last
        let latestVersion = latest.flatMap { controller.benchmarkEntry($0)?.message?.stableVersion }
        print("chatupdate seeded=\(expected) loaded=\(status.loadedCount) originalUnique=\(original.count) displayed=\(displayed.count) rows=\(status.modelRowCount) synthetic=\(contents.syntheticRows) albums=\(contents.albumRows) runtime=\(status.runtimeRowCount) realized=\(contents.realizedRows) earlierLater=\(bounds) first=\(contents.originalIds.first?.id ?? 0) last=\(latest?.id ?? 0) lastVersion=\(latestVersion.map(String.init) ?? "none") revision=\(status.appliedRevision) runtimeRevision=\(status.runtimeRevision)")
        guard original.count == contents.originalIds.count, displayed.count == contents.modelIds.count,
              original == displayed, original.isSubset(of: expectedIds),
              contents.runtimeMatchesModel, contents.realizedRows > 0, contents.realizedRows <= 128,
              contents.originalIds.last == history.id(expected),
              !full || contents.originalIds.first == history.id(1) && displayed == expectedIds else {
            print("chatupdate history membership or realization mismatch")
            return false
        }
        if history.serviceMedia && contents.albumRows != 1 {
            print("chatupdate the two album children did not share a row")
            return false
        }
        return true
    }

    private static func waitForHistory(_ controller: Controller, window: NSWindow, condition: () -> Bool) -> Bool {
        Measure.spin(until: {
            window.displayIfNeeded()
            guard controller.benchmarkHistoryStatus?.isComplete == true, condition() else { return false }
            Measure.finishPass()
            return controller.benchmarkHistoryStatus?.isComplete == true && condition()
        }, timeout: 30)
    }

    private static func measure(_ name: String, controller: Controller, window: NSWindow, timingOnly: Bool,
                                historyUpdate: Bool, target: MessageId?, observe: () -> Bool, action: () -> Bool) -> Bool {
        guard waitForHistory(controller, window: window, condition: { true }),
              let before = controller.benchmarkHistoryStatus else { return false }
        ChatHistoryUpdateProbe.start(timingOnly: timingOnly)
        let firstShot = historyUpdate ? ProcessInfo.processInfo.environment["CHATUPDATE_SHOT"] : nil
        var firstTaken = false
        let meter = EventMeter()
        let (sample, success) = Sample.take {
            guard action() else { return false }
            return waitForHistory(controller, window: window) {
                guard let status = controller.benchmarkHistoryStatus else { return false }
                if let firstShot, !firstTaken, status.appliedRevision > before.appliedRevision {
                    firstTaken = true
                    window.displayIfNeeded()
                    ChatHistoryScene.render(controller.view, to: "\(firstShot)/event-\(name)-first.png")
                }
                return (!historyUpdate || status.appliedRevision > before.appliedRevision) && observe()
            }
        }
        let costs = meter.finish()
        let probe = ChatHistoryUpdateProbe.stop()
        if let shots = ProcessInfo.processInfo.environment["CHATUPDATE_SHOT"], name != "send-local" {
            Measure.pump(1.0)
            window.displayIfNeeded()
            ChatHistoryScene.render(controller.view, to: "\(shots)/event-\(name).png")
        }
        let end = controller.benchmarkHistoryStatus
        let changed = target.flatMap { controller.benchmarkEntry($0)?.message }
        let typingMatches = timingOnly || name != "typing20" || probe[.historySteps] == 0 && probe[.saveStates] == 1
        let noOpMatches = name != "spoiler-noop" || end?.appliedRevision == before.appliedRevision
        let passed = success && probe[.patchMismatches] == 0 && typingMatches && noOpMatches
        let details = timingOnly ? String(format: " applyMs=%.2f maxApplyMs=%.2f heightFlushMs=%.2f", probe.applyMainMs, probe.maxApplyMs, probe.heightFlushMs) : " " + probe.summary
        print("chatupdate event=\(name) success=\(passed) wallMs=\(sample.wall) mainCPUMs=\(sample.main) mainMInstr=\(sample.instructions) \(costs.fields) revision=\(before.appliedRevision)…\(end?.appliedRevision ?? 0) runtimeRevision=\(before.runtimeRevision)…\(end?.runtimeRevision ?? 0) targetId=\(target?.id.description ?? "none") targetVersion=\(changed?.stableVersion.description ?? "none")\(details)")
        fflush(stdout)
        return passed
    }

    private static func sendEvents(controller: Controller, history: History, context: LabAccountContext, window: NSWindow) -> Bool {
        let postbox = context.account.postbox
        let interaction = controller.chatInteraction
        let text = "Outgoing send bench message"
        let cloudId = history.incomingId
        let shots = ProcessInfo.processInfo.environment["CHATUPDATE_SHOT"]
        var localId: MessageId?
        func state(_ id: MessageId?) -> String { id.map { controller.benchmarkDrawnTextRow($0) } ?? "none" }
        func drawn(_ id: MessageId) -> Bool {
            let value = controller.benchmarkDrawnTextRow(id)
            return value.contains("held=0") && value.contains("spacer=false") && !value.contains("texts=0") && !value.contains("texts=-1")
        }
        interaction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: text, selectionRange: text.count ..< text.count, attributes: [])) }
        window.displayIfNeeded()
        Measure.pump(0.3)
        let launched = ProcessInfo.processInfo.environment["CHATUPDATE_NO_FLIGHT"] == nil && controller.benchmarkLaunchTextSendFlight()
        let local = event("send-local", controller: controller, window: window, observe: {
            guard let localId else { return false }
            return controller.benchmarkEntry(localId)?.message?.flags.contains(.Unsent) == true
        }) {
            let ids = transact(postbox) { transaction in
                transaction.addMessages([StoreMessage(peerId: history.peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: 7_770_001,
                                                      groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Unsent],
                                                      tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: history.accountId,
                                                      text: text, attributes: [], media: [])], location: .Random)
            }
            localId = ids?[7_770_001]
            interaction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState()) }
            return localId != nil
        }
        guard local, let localId else { return false }
        print("chatupdate send launched=\(launched) local=\(state(localId))")
        var flightText = !launched
        for (index, delay) in [0.04, 0.08, 0.12].enumerated() {
            Measure.pump(delay)
            window.displayIfNeeded()
            if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/event-send-flight-\(index).png") }
            let busy = controller.benchmarkTextSendFlightBusy
            let text = controller.benchmarkTextSendFlightShowsText
            if index == 0 { flightText = flightText || busy && text }
            print("chatupdate send flight[\(index)] busy=\(busy) text=\(text)")
        }
        guard flightText else {
            print("chatupdate the flying bubble has no text")
            return false
        }
        _ = transact(postbox) { transaction in
            transaction.updateMessage(localId) { message in
                .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: nil, threadId: nil,
                                     timestamp: message.timestamp, flags: [.Unsent, .Sending], tags: message.tags, globalTags: message.globalTags,
                                     localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media))
            }
            return true
        }
        Measure.pump(0.05)
        let cloud = event("send-cloud", controller: controller, window: window, observe: {
            controller.benchmarkEntry(cloudId)?.message?.flags.isEmpty == true
        }) {
            transact(postbox) { transaction in
                transaction.updateMessage(localId) { message in
                    .update(StoreMessage(id: cloudId, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: nil, threadId: nil,
                                         timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: message.globalTags,
                                         localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media))
                }
                return transaction.getMessage(cloudId) != nil
            } == true
        }
        guard cloud else { return false }
        _ = Measure.spin(until: { window.displayIfNeeded(); return !controller.benchmarkTextSendFlightBusy }, timeout: 3)
        Measure.pump(0.5)
        window.displayIfNeeded()
        print("chatupdate send reference=\(state(history.readId))")
        print("chatupdate send cloud=\(state(cloudId)) flying=\(controller.benchmarkTextSendFlightBusy)")
        if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/event-send-settled.png") }
        guard drawn(cloudId) else {
            print("chatupdate the sent message row is not drawn")
            return false
        }
        let readDone = event("send-read", controller: controller, window: window, observe: { read(controller, cloudId) == true }) {
            transact(postbox) { transaction in
                transaction.applyOutgoingReadMaxId(cloudId)
                return true
            } == true
        }
        Measure.pump(0.3)
        print("chatupdate send read=\(state(cloudId))")
        return readDone && drawn(cloudId)
    }

    private static func wakeupSelfCheck() -> (fired: Int, wakeups: Int)? {
        guard let start = Measure.wakeups() else { return nil }
        var fired = 0
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in fired += 1 }
        RunLoop.main.add(timer, forMode: .common)
        Measure.pump(0.5)
        timer.invalidate()
        guard let end = Measure.wakeups() else { return nil }
        return (fired, (end - start).interrupt)
    }

    private static func idleEvent(controller: Controller, window: NSWindow) -> Bool {
        guard waitForHistory(controller, window: window, condition: { true }) else { return false }
        Measure.pump(1)
        let check = wakeupSelfCheck()
        let checkPassed = check.map { $0.fired >= 20 && $0.wakeups * 10 >= $0.fired * 8 } ?? false
        let checkText = check.map { "\($0.wakeups)/\($0.fired)" } ?? "unavailable"
        guard checkPassed else {
            print("chatupdate event=idle success=false idleWakeups=unavailable wakeupSelfCheck=\(checkText)")
            print("chatupdate the interrupt wakeup counter did not count a 60 Hz timer")
            fflush(stdout)
            return false
        }
        Measure.pump(0.5)
        let seconds = 10.0
        let wakeups = Measure.wakeups()
        let meter = EventMeter()
        let start = CACurrentMediaTime()
        let sample = Sample.settle(seconds)
        let wall = (CACurrentMediaTime() - start) * 1000
        let costs = meter.finish()
        guard let wakeups, let end = Measure.wakeups() else {
            print("chatupdate event=idle success=false idleWakeups=unavailable")
            fflush(stdout)
            return false
        }
        let idle = end - wakeups
        print("chatupdate event=idle success=true wallMs=\(wall) mainCPUMs=\(sample.main) mainMInstr=\(sample.instructions) \(costs.fields) idleSeconds=\(Int(seconds)) idleWakeups=\(idle.interrupt) idleTimerBinWakeups=\(idle.timerBins) idlePlatformIdleWakeups=\(idle.platformIdle) wakeupSelfCheck=\(checkText) idleMInstr=\(sample.instructions) idleProcessMInstr=\(costs.processMInstr.map { String($0) } ?? "unavailable")")
        fflush(stdout)
        return true
    }

    private static func event(_ name: String, controller: Controller, window: NSWindow, observe: () -> Bool, action: () -> Bool) -> Bool {
        measure(name, controller: controller, window: window, timingOnly: false, historyUpdate: true, target: nil, observe: observe, action: action)
    }

    private static func positionEvents(controller: Controller, history: History, context: LabAccountContext, window: NSWindow) -> Bool {
        let postbox = context.account.postbox
        let longText = String(repeating: "A much longer line that makes this message several lines taller. ", count: 12)
        setvbuf(stdout, nil, _IONBF, 0)
        var failures: [String] = []
        var nextIncoming = history.count + 1

        func settle(_ seconds: Double = 0.6) {
            let deadline = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < deadline {
                window.displayIfNeeded()
                Measure.pump(1.0 / 120)
            }
        }
        func frame(_ id: MessageId) -> CGRect? {
            controller.benchmarkPresentedFrame(id)
        }
        func visible() -> [MessageId] {
            let viewport = controller.benchmarkHistoryViewport
            var ids: [MessageId] = []
            for value in 1 ... nextIncoming {
                let id = history.id(value)
                guard let rect = frame(id), rect.height > 0, rect.minY >= viewport.minY, rect.maxY <= viewport.maxY else { continue }
                ids.append(id)
            }
            return ids
        }
        func atRest(_ name: String) {
            var worst: CGFloat = 0
            var worstId: Int32 = 0
            for id in visible() {
                guard let rect = frame(id), let engine = controller.benchmarkEngineScreenTop(id) else { continue }
                let delta = abs(rect.minY - engine)
                if delta > worst {
                    worst = delta
                    worstId = id.id
                }
            }
            let ok = worst <= 0.5
            print("chatposition rest=\(name) engineVsPresentedPt=\(String(format: "%.2f", worst)) row=\(worstId) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("rest:\(name)") }
        }
        func watch(_ name: String, _ ids: [MessageId], tolerance: CGFloat = 0.5, seconds: Double = 0.7, action: () -> Bool) {
            settle(0.15)
            var starts: [MessageId: CGFloat] = [:]
            for id in ids {
                if let y = frame(id)?.minY { starts[id] = y }
            }
            guard !starts.isEmpty else {
                print("chatposition event=\(name) rows missing FAIL")
                failures.append(name)
                return
            }
            guard action() else {
                print("chatposition event=\(name) action failed FAIL")
                failures.append(name)
                return
            }
            var worst: CGFloat = 0
            var worstId: Int32 = 0
            var trail: [String] = []
            let begin = CACurrentMediaTime()
            let deadline = begin + seconds
            let probe = starts.keys.sorted { $0.id < $1.id }.last
            while CACurrentMediaTime() < deadline {
                window.displayIfNeeded()
                Measure.pump(1.0 / 120)
                CATransaction.flush()
                for (id, start) in starts {
                    if let y = frame(id)?.minY, abs(y - start) > worst {
                        worst = abs(y - start)
                        worstId = id.id
                    }
                }
                if let probe, let start = starts[probe], let y = frame(probe)?.minY, trail.count < 40 {
                    trail.append(String(format: "%.0f:%.1f/r%.1f/", (CACurrentMediaTime() - begin) * 1000, y - start, controller.benchmarkScrollResidual) + controller.benchmarkScrollState + "/k\(CACommitCounter.read().map(String.init) ?? "-")")
                }
            }
            let ok = worst <= tolerance
            if !ok {
                print("chatposition trail event=\(name) row=\(probe?.id ?? 0) \(trail.joined(separator: " "))")
            }
            print("chatposition event=\(name) rows=\(starts.count) maxShiftPt=\(String(format: "%.2f", worst)) worstRow=\(worstId) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append(name) }
            atRest(name)
        }
        func watch(_ name: String, _ id: MessageId, tolerance: CGFloat = 0.5, seconds: Double = 0.7, action: () -> Bool) {
            watch(name, [id], tolerance: tolerance, seconds: seconds, action: action)
        }
        func rows(above id: MessageId) -> [MessageId] {
            visible().filter { $0.id < id.id }
        }
        func incoming() -> Bool {
            let value = nextIncoming
            nextIncoming += 1
            return transact(postbox) { transaction in
                _ = transaction.addMessages([history.message(value, incoming: true)], location: .InOrder)
                return transaction.getMessage(history.id(value)) != nil
            } == true
        }
        func editLong(_ id: MessageId) -> Bool {
            transact(postbox) { transaction in
                edit(transaction, id: id, text: longText)
                return true
            } == true
        }
        func react(_ id: MessageId) -> Bool {
            let reaction = ReactionsMessageAttribute(canViewList: false, isTags: false,
                                                     reactions: [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)],
                                                     recentPeers: [], topPeers: [])
            return transact(postbox) { transaction in
                edit(transaction, id: id, attribute: reaction)
                return true
            } == true
        }
        func delete(_ id: MessageId) -> Bool {
            transact(postbox) { transaction in
                transaction.deleteMessages([id], forEachMedia: nil)
                return true
            } == true
        }

        func glide(_ name: String, reference: MessageId, seconds: Double = 0.8, again: Double? = nil, action: () -> Bool) {
            settle(0.15)
            guard let start = frame(reference)?.minY else {
                print("chatposition event=\(name) reference row missing FAIL")
                failures.append(name)
                return
            }
            var samples: [(t: Double, y: CGFloat)] = []
            var trail: [String] = []
            let begin = CACurrentMediaTime()
            var acted = false
            var actions = 0
            while CACurrentMediaTime() - begin < seconds {
                if actions == 0 || (actions == 1 && again.map { CACurrentMediaTime() - begin >= $0 } == true) {
                    acted = (actions == 0 || acted) && action()
                    actions += 1
                }
                window.displayIfNeeded()
                Measure.pump(1.0 / 120)
                CATransaction.flush()
                guard let y = frame(reference)?.minY else { continue }
                let t = CACurrentMediaTime() - begin
                samples.append((t, y))
                if trail.count < 48, samples.count == 1 || abs(y - samples[samples.count - 2].y) > 0.01 {
                    trail.append(String(format: "%.0f:%.1f/r%.1f/", t * 1000, y - start, controller.benchmarkScrollResidual) + controller.benchmarkScrollState)
                }
            }
            guard acted, let end = samples.last?.y else {
                print("chatposition event=\(name) action failed FAIL")
                failures.append(name)
                return
            }
            let total = end - start
            let direction: CGFloat = total < 0 ? -1 : 1
            var previous = start
            var monotonic = true
            var maxStep: CGFloat = 0
            var leftAt: Double?
            var arrivedAt: Double?
            for sample in samples {
                let step = (sample.y - previous) * direction
                if step < -0.25 { monotonic = false }
                maxStep = max(maxStep, abs(sample.y - previous))
                previous = sample.y
                if leftAt == nil, abs(sample.y - start) > 0.25 { leftAt = sample.t }
                if arrivedAt == nil, leftAt != nil, abs(sample.y - end) <= 0.25 { arrivedAt = sample.t }
            }
            let movingMs = leftAt.map { left in ((arrivedAt ?? left) - left) * 1000 } ?? 0
            let frames = Int((movingMs / (1000.0 / 60)).rounded(.down)) + (leftAt == nil ? 0 : 1)
            let smooth = abs(total) <= 0.5 || (monotonic && frames >= 8 && maxStep <= abs(total) * 0.35)
            print("chatposition trail event=\(name) row=\(reference.id) \(trail.joined(separator: " "))")
            print("chatposition event=\(name) shiftPt=\(String(format: "%.2f", total)) movingMs=\(String(format: "%.0f", movingMs)) frames60=\(frames) maxStepPt=\(String(format: "%.2f", maxStep)) monotonic=\(monotonic) mode=\(controller.benchmarkPositionMode) \(smooth ? "ok" : "FAIL")")
            if !smooth { failures.append(name) }
        }

        settle()
        atRest("open")
        guard let newestBefore = frame(history.readId) else {
            print("chatposition the newest row is not presented FAIL")
            return false
        }
        glide("pinned-arrival-glide", reference: history.readId) { incoming() }
        settle(0.2)
        if let arrived = frame(history.id(nextIncoming - 1)) {
            let ok = abs(arrived.maxY - newestBefore.maxY) <= 1
            print("chatposition event=pinned-arrival bottomDeltaPt=\(String(format: "%.2f", arrived.maxY - newestBefore.maxY)) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("pinned-arrival") }
        } else {
            print("chatposition event=pinned-arrival missing FAIL")
            failures.append("pinned-arrival")
        }
        atRest("pinned-arrival")
        glide("pinned-burst-glide", reference: history.id(nextIncoming - 1), seconds: 0.9, again: 0.07) { incoming() }
        atRest("pinned-burst")
        if let oldest = controller.benchmarkHistoryContents()?.originalIds.first, oldest.id > 1 {
            _ = editLong(oldest)
            settle(0.6)
            glide("pinned-window-slide-glide", reference: history.id(nextIncoming - 1)) { incoming() }
            atRest("pinned-window-slide")
        }

        controller.benchmarkScroll(by: -controller.benchmarkHistoryViewport.height * 1.6)
        settle(0.6)
        let shown = visible()
        guard shown.count >= 5 else {
            print("chatposition too few rows visible after scrolling up FAIL")
            return false
        }
        let reference = shown[shown.count / 2]
        let top = shown[0]
        print("chatposition reading reference=\(reference.id) visible=\(shown.first!.id)...\(shown.last!.id) mode=\(controller.benchmarkPositionMode)")

        watch("incoming-while-reading", visible()) { incoming() }
        watch("edit-height-offscreen-above", visible()) { editLong(history.id(top.id - 3)) }
        watch("reaction-offscreen-above", visible()) { react(history.id(top.id - 2)) }
        watch("delete-offscreen-above", visible()) { delete(history.id(top.id - 4)) }
        watch("edit-height-visible", rows(above: reference) + [reference]) { editLong(reference) }
        watch("edit-height-below", rows(above: history.id(reference.id + 2))) { editLong(history.id(reference.id + 2)) }
        watch("reaction-visible", rows(above: reference) + [reference]) { react(reference) }
        watch("delete-visible", rows(above: history.id(reference.id + 1))) { delete(history.id(reference.id + 1)) }
        watch("burst-offscreen-and-below", rows(above: history.id(reference.id + 3))) {
            incoming() && editLong(history.id(top.id - 6)) && react(history.id(reference.id + 3)) && delete(history.id(top.id - 8)) && incoming()
        }

        let highlightsBefore = Controller.benchmarkHighlightStarts
        let far = history.id(12)
        guard controller.benchmarkJump(to: far, focus: true) else {
            print("chatposition far jump target missing FAIL")
            return false
        }
        settle(0.08)
        _ = editLong(history.id(10))
        _ = incoming()
        settle(1.2)
        let viewport = controller.benchmarkHistoryViewport
        if let rect = frame(far) {
            let visibleNow = rect.minY >= viewport.minY - 0.5 && rect.maxY <= viewport.maxY + 0.5
            let highlights = Controller.benchmarkHighlightStarts - highlightsBefore
            let ok = visibleNow && highlights == 1
            print("chatposition event=far-jump-with-updates target=\(far.id) top=\(String(format: "%.1f", rect.minY)) bottom=\(String(format: "%.1f", rect.maxY)) viewport=\(String(format: "%.0f-%.0f", viewport.minY, viewport.maxY)) highlights=\(highlights) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("far-jump") }
        } else {
            print("chatposition event=far-jump target not presented FAIL")
            failures.append("far-jump")
        }
        atRest("far-jump")
        watch("after-jump-edit-above", far) { editLong(history.id(8)) }
        watch("after-jump-incoming", far) { incoming() }
        settle(1.2)
        let highlightsAfter = Controller.benchmarkHighlightStarts - highlightsBefore
        print("chatposition event=highlight-once count=\(highlightsAfter) \(highlightsAfter == 1 ? "ok" : "FAIL")")
        if highlightsAfter != 1 { failures.append("highlight-once") }

        let near = history.id(min(far.id + 9, history.count - 1))
        let nearBefore = Controller.benchmarkHighlightStarts
        guard controller.benchmarkJump(to: near, focus: true) else { return false }
        settle(1.0)
        if let rect = frame(near) {
            let visibleNow = rect.minY >= viewport.minY - 0.5 && rect.maxY <= viewport.maxY + 0.5
            let highlights = Controller.benchmarkHighlightStarts - nearBefore
            let ok = visibleNow && highlights == 1
            print("chatposition event=near-jump target=\(near.id) top=\(String(format: "%.1f", rect.minY)) highlights=\(highlights) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("near-jump") }
        } else {
            failures.append("near-jump")
        }
        atRest("near-jump")

        controller.benchmarkScrollToNewest()
        settle(1.2)
        let newest = history.id(nextIncoming - 1)
        if let rect = frame(newest) {
            let ok = rect.maxY <= viewport.maxY + 1 && controller.benchmarkPositionMode.hasPrefix("pinned")
            print("chatposition event=to-newest bottom=\(String(format: "%.1f", rect.maxY)) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("to-newest") }
        } else {
            failures.append("to-newest")
        }
        guard incoming() else { return false }
        settle(0.8)
        atRest("pinned-again")

        let promptValue = nextIncoming
        nextIncoming += 1
        let prompt = history.id(promptValue)
        guard transact(postbox, { transaction in
            _ = transaction.addMessages([history.message(promptValue, incoming: false)], location: .InOrder)
            return true
        }) == true else { return false }
        settle(0.6)
        let draftLocation = PeerAndThreadId(peerId: history.peerId, threadId: nil)
        let draftId: Int64 = 7_700_001
        let draftTimestamp = baseTimestamp + promptValue + 1
        func streamDraft(_ text: String) -> Bool {
            transact(postbox) { transaction in
                transaction.combineTypingDrafts(locations: [draftLocation], update: { _, _ in
                    (id: draftId, namespace: Namespaces.Message.Cloud, threadId: nil, authorId: history.peerId, timestamp: draftTimestamp, text: text,
                     attributes: [TypingDraftMessageAttribute(randomId: draftId, canStop: true, keepOnStop: false, isStopped: false)], isStopped: false)
                })
                return true
            } == true
        }
        func draftFrame() -> CGRect? {
            controller.benchmarkTypingDraftFrame()
        }
        guard streamDraft("Thinking") else { return false }
        settle(0.9)
        let lineTop = controller.benchmarkHistoryViewport.minY + 10
        if let rect = frame(prompt) {
            let ok = abs(rect.minY - lineTop) <= 1 && controller.benchmarkPositionMode.contains("prompt")
            print("chatposition event=prompt-lift top=\(String(format: "%.1f", rect.minY)) expected=\(String(format: "%.1f", lineTop)) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("prompt-lift") }
        } else {
            print("chatposition event=prompt-lift prompt not presented FAIL")
            failures.append("prompt-lift")
        }
        var streamed = "Thinking"
        watch("prompt-stream", [prompt], seconds: 0.4) {
            for index in 0 ..< 12 {
                streamed += " The agent streams another line of its answer number \(index)."
                guard streamDraft(streamed) else { return false }
                let deadline = CACurrentMediaTime() + 0.06
                while CACurrentMediaTime() < deadline {
                    window.displayIfNeeded()
                    Measure.pump(1.0 / 120)
                }
                print("chatposition stream step=\(index) draftHeight=\(draftFrame().map { String(format: "%.1f", $0.height) } ?? "none") draft=\(controller.benchmarkTypingDraftInfo) mode=\(controller.benchmarkPositionMode)")
            }
            return true
        }
        let draftKind = controller.benchmarkTypingDraftInfo
        let draftRenders = !draftKind.hasPrefix("ChatCompactUnsupportedItem") && draftKind != "none"
        print("chatposition event=prompt-draft-renders draft=\(draftKind) \(draftRenders ? "ok" : "FAIL")")
        if !draftRenders { failures.append("prompt-draft-renders") }
        let finalText = streamed + String(repeating: " A long final paragraph that fills the screen.", count: 60)
        guard streamDraft(finalText) else { return false }
        for second in 0 ..< 4 {
            settle(1.0)
            print("chatposition overflow t=\(second + 1)s draftHeight=\(draftFrame().map { String(format: "%.1f", $0.height) } ?? "none") mode=\(controller.benchmarkPositionMode)")
        }
        if let rect = draftFrame() {
            let ok = rect.maxY <= viewport.maxY + 1 && controller.benchmarkPositionMode.hasPrefix("pinned")
            print("chatposition event=prompt-overflow-pins bottom=\(String(format: "%.1f", rect.maxY)) mode=\(controller.benchmarkPositionMode) \(ok ? "ok" : "FAIL")")
            if !ok { failures.append("prompt-overflow-pins") }
        } else {
            failures.append("prompt-overflow-pins")
        }
        atRest("prompt-overflow")

        print("chatposition summary failures=\(failures.count) \(failures.joined(separator: ","))")
        return failures.isEmpty
    }

    private static func runActions(_ options: ChatUpdateOptions, controller: Controller, history: History,
                                   context: LabAccountContext, window: NSWindow) -> Bool {
        let postbox = context.account.postbox
        let interaction = controller.chatInteraction
        let full = options.window.map { $0 >= options.messages + 1 } ?? false
        let shortEdit = "Edited message"
        let longEdit = String(repeating: "A much longer line for testing height changes. ", count: 38)
        let reaction = ReactionsMessageAttribute(canViewList: false, isTags: false,
                                                 reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)],
                                                 recentPeers: [], topPeers: [])
        func event(_ name: String, historyUpdate: Bool = true, target: MessageId? = nil, observe: () -> Bool, action: () -> Bool) -> Bool {
            measure(name, controller: controller, window: window, timingOnly: options.timingOnly,
                    historyUpdate: historyUpdate, target: target, observe: observe, action: action)
        }
        func didReact() -> Bool {
            controller.benchmarkEntry(history.reactionId)?.message?.attributes.contains {
                ($0 as? ReactionsMessageAttribute)?.reactions.first?.value == .builtin("👍")
            } == true
        }
        func inserted() -> Bool {
            if full, controller.benchmarkHistoryStatus?.loadedCount != options.messages + 1 { return false }
            return controller.benchmarkEntry(history.incomingId)?.message?.flags.contains(.Incoming) == true
        }

        if options.suite == .idle {
            return idleEvent(controller: controller, window: window)
        }
        if options.suite == .position {
            return positionEvents(controller: controller, history: history, context: context, window: window)
        }
        if options.suite == .blink {
            return ChatBlinkBench(controller: controller, window: window, postbox: postbox, peerId: history.peerId, count: history.count, readId: history.readId,
                                  context: context, alternatePeerId: options.fixture == .alternating ? alternatePeer.id : nil).run()
        }
        if options.suite == .send {
            return sendEvents(controller: controller, history: history, context: context, window: window)
        }
        if options.suite == .sendMedia {
            return ChatSendMediaBench(controller: controller, peerId: history.peerId, accountId: history.accountId, context: context, window: window,
                                      cloudBase: history.incomingId.id).run()
        }
        if options.suite == .dayBoundary {
            guard let before = controller.benchmarkHistoryContents() else { return false }
            let arrived = event("day-boundary", target: history.incomingId, observe: inserted) {
                transact(postbox) { transaction in
                    _ = transaction.addMessages([history.message(history.incomingId.id, incoming: true, nextDay: true)], location: .InOrder)
                    return transaction.getMessage(history.incomingId)?.flags.contains(.Incoming) == true
                } == true
            }
            let verified = arrived && verifyContents(controller, history: history, expected: history.incomingId.id, full: full)
                && controller.benchmarkHistoryContents()?.syntheticRows == before.syntheticRows + 1
            printHistoryAnchor(postbox, history: history, after: "incoming")
            return verified
        }
        if options.suite == .burst {
            guard let spoiler = controller.benchmarkEntry(history.spoilerId)?.message else { return false }
            let arrived = event("reaction-read-incoming-burst", target: history.incomingId, observe: {
                didReact() && inserted() && controller.benchmarkEntry(history.spoilerId)?.isRevealed == true
            }) {
                interaction.revealMedia(spoiler)
                return transact(postbox) { transaction in
                    edit(transaction, id: history.reactionId, attribute: reaction)
                    transaction.applyOutgoingReadMaxId(history.readId)
                    _ = transaction.addMessages([history.message(history.incomingId.id, incoming: true)], location: .InOrder)
                    return transaction.getMessage(history.incomingId)?.flags.contains(.Incoming) == true
                } == true
            }
            let verified = arrived && verifyContents(controller, history: history, expected: history.incomingId.id, full: full)
            printHistoryAnchor(postbox, history: history, after: "incoming")
            return verified
        }
        if options.suite == .standard || options.suite == .parity {
            let typing = event("typing20", historyUpdate: false, observe: { true }) {
                var text = ""
                for index in 0 ..< 20 {
                    text += index.isMultiple(of: 5) ? " " : "a"
                    let length = text.count
                    interaction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: [])) }
                    window.displayIfNeeded()
                    Measure.pump(0.03)
                }
                Measure.pump(0.6)
                return interaction.presentation.effectiveInput.inputText == text
            }
            guard typing else { return false }

            let now = Int32(Date().timeIntervalSince1970)
            let presence = TelegramUserPresence(status: .present(until: now + 300), lastActivity: now)
            guard event("online", historyUpdate: false, observe: { true }, action: {
                let result = transact(postbox) { transaction in
                    transaction.updatePeerPresencesInternal(presences: [history.peerId: presence], merge: { _, updated in updated })
                    return (transaction.getPeerPresence(peerId: history.peerId) as? TelegramUserPresence) == presence
                }
                Measure.pump(0.1)
                return result == true
            }) else { return false }
        }

        guard event("reaction", target: history.reactionId, observe: didReact, action: {
            transact(postbox) { transaction in
                edit(transaction, id: history.reactionId, attribute: reaction)
                return transaction.getMessage(history.reactionId)?.attributes.contains { $0 is ReactionsMessageAttribute } == true
            } == true
        }) else { return false }

        let repeats = Int(ProcessInfo.processInfo.environment["CHATUPDATE_REPEAT"] ?? "") ?? 0
        for index in 0 ..< repeats {
            let text = "Repeated edit \(index)"
            guard event("edit-repeat", target: history.editId, observe: { controller.benchmarkEntry(history.editId)?.message?.text == text }, action: {
                transact(postbox) { transaction in
                    edit(transaction, id: history.editId, text: text)
                    return true
                } == true
            }) else { return false }
        }

        for (name, text) in [("edit", shortEdit), ("edit-height", longEdit)] {
            let previousHeight = controller.benchmarkRowHeight(history.editId)
            guard event(name, target: history.editId, observe: {
                guard controller.benchmarkEntry(history.editId)?.message?.text == text,
                      controller.benchmarkEntry(history.readId)?.message?.associatedMessages[history.editId]?.text == text else { return false }
                return name == "edit" || controller.benchmarkRowHeight(history.editId) != previousHeight
            }, action: {
                transact(postbox) { transaction in
                    edit(transaction, id: history.editId, text: text)
                    return transaction.getMessage(history.editId)?.text == text
                } == true
            }) else { return false }
        }

        guard let spoiler = controller.benchmarkEntry(history.spoilerId)?.message,
              event("spoiler", target: history.spoilerId, observe: { controller.benchmarkEntry(history.spoilerId)?.isRevealed == true }, action: {
                  interaction.revealMedia(spoiler)
                  return true
              }) else { return false }

        if options.suite == .parity {
            guard event("spoiler-noop", historyUpdate: false, target: history.spoilerId, observe: {
                controller.benchmarkEntry(history.spoilerId)?.isRevealed == true
            }, action: {
                interaction.revealMedia(spoiler)
                Measure.pump(0.1)
                return true
            }) else { return false }
        }

        guard read(controller, history.readId) == false,
              event("read", target: history.readId, observe: { read(controller, history.readId) == true }, action: {
                  transact(postbox) { transaction in
                      transaction.applyOutgoingReadMaxId(history.readId)
                      return transaction.getCombinedPeerReadState(history.peerId)?.isOutgoingMessageIndexRead(MessageIndex(id: history.readId, timestamp: baseTimestamp + history.count)) == true
                  } == true
              }) else {
            print("chatupdate the outgoing unread tail did not advance")
            return false
        }

        if options.suite == .parity {
            guard event("read-retreat", target: history.readId, observe: { read(controller, history.readId) == false }, action: {
                transact(postbox) { transaction in
                    history.setReadFrontier(history.count / 2, knownId: history.count, transaction: transaction)
                    return true
                } == true
            }) else { return false }
        }

        let arrived = event("incoming", target: history.incomingId, observe: inserted, action: {
            transact(postbox) { transaction in
                _ = transaction.addMessages([history.message(history.incomingId.id, incoming: true)], location: .InOrder)
                return transaction.getMessage(history.incomingId)?.flags.contains(.Incoming) == true
            } == true
        })
        let verified = arrived && verifyContents(controller, history: history, expected: history.incomingId.id, full: full)
        printHistoryAnchor(postbox, history: history, after: "incoming")
        guard verified else { return false }

        if options.suite == .sparse { return true }
        let environment = ProcessInfo.processInfo.environment
        let dark = environment["SCREENLAB_DARK"] == nil
        return event("theme", target: history.incomingId, observe: {
            controller.benchmarkEntry(history.incomingId)?.additionalData.chatTheme?.colors.isDark == dark
        }) {
            ChatBubbleCorpus.applyTheme(dark: dark, wallpaper: "gradient", bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
            return true
        }
    }

    static func run(_ options: ChatUpdateOptions) -> Bool {
        if options.suite == .avatars {
            return ChatFloatingAvatarsBench.run(options)
        }
        if options.suite == .kinds {
            return ChatEventKindsBench.run(options)
        }
        Bootstrap.install()
        if options.suite == .sendMedia { LabImageDecoder.install() }
        _ = LabLoom.environment
        let peers = options.fixture == .alternating ? [peer, alternatePeer] : [peer]
        LabAccount.seed(peers)
        LabAccount.open()
        LabChatHooks.install()
        let environment = ProcessInfo.processInfo.environment
        ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: environment["SCREENLAB_LIST_MODE"] != "1")
        ChatInputUIHooks.install(.placeholder)
        if !ChatHistoryModelHooks.isInstalled { ChatHistoryModelHooks.install(.placeholder) }
        guard let context = LabAccount.context else { return false }

        let count = Int32(options.messages)
        let serviceMedia = options.fixture == .serviceMedia
        let rich = options.fixture == .rich
        let photoIds = serviceMedia ? [count - 6, count - 12, count - 11] : rich ? [count - 6, count - 3, count - 4, count - 5] : [count - 6]
        let photos = ChatOpenLoomBench.benchmarkPhotos(photoIds, mediaBox: context.account.postbox.mediaBox)
        let histories = peers.map { History(peerId: $0.id, accountId: context.peerId, count: count, photos: photos, serviceMedia: serviceMedia, rich: rich) }
        guard histories.allSatisfy({ $0.seed(context.account.postbox) }) else {
            print("chatupdate seeding failed")
            return false
        }
        histories.forEach { printHistoryAnchor(context.account.postbox, history: $0, after: "seed") }
        if options.suite == .parity && !checkTransactions(context.account.postbox, history: histories[0]) {
            return false
        }
        stage("seeded")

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

        print("chatupdate suite=\(options.suite.rawValue) fixture=\(options.fixture.rawValue) requested=\(options.window ?? 50) seed=\(options.messages) viewport=600x800 scale=\(window.backingScaleFactor)")
        let cycles = options.suite == .open || options.suite == .reopen ? options.opens : 1
        return ChatOpenLoomBench.withDrawnChat {
            for index in 0 ..< cycles {
                let history = histories[index % histories.count]
                let before = footprintBytes()
                weak var retiredController: Controller?
                weak var retiredView: ChatControllerView?
                weak var retiredInteraction: ChatInteraction?
                let succeeded = autoreleasepool {
                    if options.fixture == .idleControl {
                        Measure.pump(0.25)
                        return true
                    }

                    ChatHistoryUpdateProbe.start(timingOnly: options.timingOnly)
                    var controller: Controller?
                    let firstMeter = EventMeter()
                    let (first, opened) = Sample.take {
                        stage("controller")
                        let chat = ChatController(context: context, chatLocation: .peer(history.peerId))
                        chat.configureHistoryBenchmark(window: options.window)
                        controller = chat
                        navigation.push(chat, false)
                        return Measure.spin(until: {
                            window.displayIfNeeded()
                            return navigation.controller === chat && chat.benchmarkFirstHistoryFrameReady
                        }, timeout: 30)
                    }
                    let firstCosts = firstMeter.finish()
                    guard opened, let controller else {
                        print("chatupdate first frame timed out")
                        _ = ChatHistoryUpdateProbe.stop()
                        return false
                    }
                    stage("first-frame")
                    let shots = environment["CHATUPDATE_SHOT"]
                    if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/open-\(index + 1)-first.png") }
                    let firstRows = controller.genericView.historyCount
                    let firstInteraction = controller.benchmarkInteractionCheck()
                    let firstContentLayers = contentLayers(controller.view.layer)
                    let firstBytes = footprintBytes()
                    let requireAll = options.window.map { $0 > options.messages } ?? false
                    let remainderMeter = EventMeter()
                    let (remainder, completed) = Sample.take {
                        waitForHistory(controller, window: window) {
                            !requireAll || controller.benchmarkHistoryStatus?.loadedCount == options.messages
                        }
                    }
                    let remainderCosts = remainderMeter.finish()
                    let probe = ChatHistoryUpdateProbe.stop()
                    guard completed else {
                        print("chatupdate opening remainder timed out status=\(String(describing: controller.benchmarkHistoryStatus))")
                        return false
                    }
                    stage("remainder")
                    Measure.pump(0.25)
                    let settledBytes = footprintBytes()
                    if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/open-\(index + 1)-settled.png") }
                    let peakBytes = Int(Measure.footprintKB(peak: true) * 1024)
                    guard verifyContents(controller, history: history, expected: count, full: requireAll) else { return false }
                    guard let status = controller.benchmarkHistoryStatus, let firstApplied = status.firstAppliedRowCount else { return false }
                    if options.suite == .parity && options.messages >= 200 && firstApplied >= status.modelRowCount {
                        print("chatupdate the parity fixture did not split the opening")
                        return false
                    }
                    print("chatupdate open=\(index + 1) temperature=\(index == 0 ? "cold" : "warm") firstWallMs=\(first.wall) firstMainCPUMs=\(first.main) firstMInstr=\(first.instructions) firstRows=\(firstRows) firstAppliedRows=\(firstApplied) completeWallMs=\(first.wall + remainder.wall) completeMainCPUMs=\(first.main + remainder.main) completeMInstr=\(first.instructions + remainder.instructions) firstProcessMInstr=\(firstCosts.processMInstr.map { String($0) } ?? "unavailable") completeProcessMInstr=\(firstCosts.processMInstr.flatMap { a in remainderCosts.processMInstr.map { String(a + $0) } } ?? "unavailable") firstCACommits=\(firstCosts.caCommits.map(String.init) ?? "unavailable") completeCACommits=\(firstCosts.caCommits.flatMap { a in remainderCosts.caCommits.map { String(a + $0) } } ?? "unavailable") baselineBytes=\(before) firstBytes=\(firstBytes) settledBytes=\(settledBytes) peakBytes=\(peakBytes)")
                    if !options.timingOnly { print("chatupdate openCounters \(probe.summary)") }
                    if rich {
                        guard let checked = firstInteraction, checked.linkRows >= 8, checked.linkHits == checked.linkRows, checked.linkOpens == checked.linkRows,
                              checked.selectableTexts > 0, checked.selectedTexts == checked.selectableTexts else {
                            print("chatupdate first viewport interaction failed \(String(describing: firstInteraction))")
                            return false
                        }
                        let settledContentLayers = contentLayers(controller.view.layer)
                        var wheel: [String] = []
                        for _ in 0 ..< 6 {
                            let (step, _) = Sample.take {
                                controller.benchmarkScroll(by: -40)
                                window.displayIfNeeded()
                                return true
                            }
                            wheel.append(String(format: "%.2f", step.instructions))
                            Measure.pump(1.0 / 120)
                        }
                        controller.benchmarkScroll(by: 240)
                        window.displayIfNeeded()
                        print("chatupdate interaction open=\(index + 1) drawnRows=\(checked.drawnRows) linkRows=\(checked.linkRows) linkHits=\(checked.linkHits) linkClicks=\(checked.linkClicks) linkOpens=\(checked.linkOpens) failedLinks=\(checked.failedLinks) selectable=\(checked.selectableTexts) selected=\(checked.selectedTexts) firstContentLayers=\(firstContentLayers) settledContentLayers=\(settledContentLayers) firstWheelMInstr=\(wheel.joined(separator: ","))")
                    }

                    let actions = cycles == 1 && options.suite != .open && options.suite != .reopen
                    let finished = probe[.patchMismatches] == 0 && (!actions || runActions(options, controller: controller, history: history, context: context, window: window))
                    retiredController = controller
                    retiredView = controller.genericView
                    retiredInteraction = controller.chatInteraction
                    navigation.back(animated: false)
                    return finished && Measure.spin(until: { navigation.controller === rootController && navigation.index(of: controller) == nil && controller.view.window == nil })
                }
                guard succeeded else { return false }
                Measure.pump(0.25)
                let closed = footprintBytes()
                print("chatupdate closed=\(index + 1) pid=\(getpid()) preReliefBytes=\(closed) stack=\(navigation.stackCount) controllerRetained=\(retiredController != nil) viewRetained=\(retiredView != nil) interactionRetained=\(retiredInteraction != nil)")
                fflush(stdout)
                if options.pauses.contains(index + 1) { kill(getpid(), SIGSTOP) }
            }
            return true
        }
    }
}
