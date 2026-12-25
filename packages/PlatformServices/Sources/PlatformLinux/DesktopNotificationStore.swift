import Foundation
import PlatformServices

public struct DesktopNotificationStore {
    public enum Command: Equatable {
        case notify(ticket: UInt64, replaces: UInt32, call: DesktopNotificationCall)
        case close(UInt32)
    }

    public enum Event {
        case delivered(PlatformDeliveredNotification)
        case response(PlatformDeliveredNotification, PlatformNotificationResponse)
    }

    public struct Update {
        public var commands: [Command] = []
        public var events: [Event] = []
        var supersededTickets: [UInt64] = []
    }

    struct Key: Hashable {
        let account: Int64?
        let identifier: String

        init(_ request: PlatformNotificationRequest) {
            account = request.userInfo["accountId"] as? Int64
            identifier = request.identifier
        }
    }

    private static let pictures = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first.flatMap(startPictures)

    static func startPictures(in cache: URL) -> URL? {
        let files = FileManager.default
        let root = cache.appendingPathComponent("org.telegram.desktop-notifications", isDirectory: true)
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let folder = root.appendingPathComponent(pid, isDirectory: true)
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try files.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType == .typeDirectory else { return nil }
            for name in try files.contentsOfDirectory(atPath: root.path) where Int32(name) != nil {
                if name == pid || !files.fileExists(atPath: "/proc/\(name)") { try? files.removeItem(at: root.appendingPathComponent(name)) }
            }
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return folder
        } catch { return nil }
    }

    private final class Picture {
        let file: URL

        init?(_ image: PlatformImage) {
            guard let folder = pictures, let png = PlatformPNG.notification(image) else { return nil }
            file = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
            guard (try? png.write(to: file, options: .atomic)) != nil else { return nil }
        }

        deinit { try? FileManager.default.removeItem(at: file) }
    }

    private struct Record {
        let ticket: UInt64
        var id: UInt32
        let call: DesktopNotificationCall
        let notification: PlatformDeliveredNotification
        var picture: Picture?
        var replacementClosed = false

        var liveReplacement: UInt32 { replacementClosed ? 0 : id }
    }

    private struct EarlyResponse {
        let id: UInt32
        let throughTicket: UInt64
        let action: DesktopNotificationAction
        let response: PlatformNotificationResponse
    }

    private var earlyResponses: [EarlyResponse] = []
    private var pendingRecords: [Key: Record] = [:]
    private var deliveredRecords: [Key: Record] = [:]
    private var tickets: [UInt64: Key] = [:]
    private var earlierPosts: [Key: [Record]] = [:]
    private var supersededReplacements: [UInt64: Record] = [:]
    private var deferredCloses: [UInt64: UInt32] = [:]
    private var closedEarly: [UInt32: UInt64] = [:]
    private var lastTicket: UInt64 = 0

    public init() { _ = Self.pictures }

    public var pending: [PlatformDeliveredNotification] { notifications(pendingRecords) }
    public var delivered: [PlatformDeliveredNotification] { notifications(deliveredRecords) }

    private func notifications(_ records: [Key: Record]) -> [PlatformDeliveredNotification] {
        records.values.sorted { $0.ticket < $1.ticket }.map(\.notification)
    }

    public mutating func post(_ request: PlatformNotificationRequest, call: DesktopNotificationCall) -> Update {
        var call = call
        let picture = request.image.flatMap(Picture.init)
        if let picture { call.hints["image-path"] = .string(picture.file.absoluteString) }
        let key = Key(request)
        let notification = PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo)
        let replaces = deliveredRecords[key]?.id ?? pendingRecords[key]?.liveReplacement ?? 0
        if let previous = pendingRecords[key] {
            if previous.id == 0 {
                earlierPosts[key, default: []].append(previous)
            } else if previous.liveReplacement == deliveredRecords[key]?.id {
                supersededReplacements[previous.ticket] = previous
            }
        }
        lastTicket += 1
        tickets[lastTicket] = key
        pendingRecords[key] = Record(ticket: lastTicket, id: replaces, call: call, notification: notification, picture: picture)
        discardObsoleteSignals()
        return Update(commands: [.notify(ticket: lastTicket, replaces: replaces, call: call)])
    }

    public mutating func acknowledge(ticket: UInt64, id: UInt32) -> Update {
        guard id != 0 else { return fail(ticket: ticket) }
        guard let key = tickets.removeValue(forKey: ticket) else { return Update() }
        let current = pendingRecords[key]
        let removed = deferredCloses.removeValue(forKey: ticket)
            ?? (current?.ticket == ticket && deliveredRecords[key] == nil ? current?.liveReplacement : nil)
        var commands: [Command] = []
        if let removed, removed != 0, removed != id, closedEarly[removed] == nil,
           self.key(for: removed) == nil,
           !pendingRecords.values.contains(where: { $0.ticket != ticket && $0.liveReplacement == removed }) {
            commands.append(.close(removed))
        }
        defer { discardObsoleteSignals() }
        if let pending = current, pending.ticket == ticket {
            pendingRecords[key] = nil
            var update = Update(commands: commands)
            if let earlier = earlierPosts.removeValue(forKey: key) {
                supersede(earlier[...], keeping: id, update: &update)
            }
            return deliver(pending, for: key, id: id, update: update)
        }
        if let index = earlierPosts[key]?.firstIndex(where: { $0.ticket == ticket }) {
            var update = Update()
            if let older = earlierPosts[key]?.prefix(index) { supersede(older, keeping: id, update: &update) }
            earlierPosts[key]?.removeFirst(index)
            earlierPosts[key]?[0].id = id
            if (closedEarly[id] ?? 0) >= ticket { earlierPosts[key]?[0].picture = nil }
            return update
        }
        let wasClosed = (closedEarly.removeValue(forKey: id) ?? 0) >= ticket
        earlyResponses.removeAll { $0.id == id }
        if let replacement = supersededReplacements.removeValue(forKey: ticket), replacement.id == id,
           let delivered = deliveredRecords[key], delivered.id == id, delivered.ticket < ticket {
            deliveredRecords[key] = replacement
            return Update(commands: commands, events: [.delivered(replacement.notification)],
                          supersededTickets: releaseOlderEdits(for: key, before: ticket))
        }
        if let pending = current {
            let isCurrent = pending.id == id || deliveredRecords[key]?.id == id
            if !isCurrent && !wasClosed { commands.append(.close(id)) }
            return Update(commands: commands)
        }
        if let delivered = deliveredRecords[key], delivered.id == id {
            guard delivered.ticket < ticket else { return Update(commands: commands) }
            deliveredRecords[key] = nil
        }
        if !wasClosed { commands.append(.close(id)) }
        return Update(commands: commands)
    }

    private mutating func releaseOlderEdits(for key: Key, before ticket: UInt64) -> [UInt64] {
        let older = supersededReplacements.keys.filter { $0 < ticket && tickets[$0] == key }
        for previous in older { supersededReplacements[previous] = nil }
        return older
    }

    private mutating func supersede(_ older: ArraySlice<Record>, keeping id: UInt32, update: inout Update) {
        update.supersededTickets = older.map(\.ticket)
        guard let previous = older.first?.id, previous != 0, previous != id else { return }
        earlyResponses.removeAll { $0.id == previous }
        if closedEarly.removeValue(forKey: previous) == nil { update.commands.append(.close(previous)) }
    }

    private mutating func deliver(_ record: Record, for key: Key, id: UInt32, update: Update = Update()) -> Update {
        var pending = record
        var update = update
        if pending.id != 0 {
            update.supersededTickets += releaseOlderEdits(for: key, before: pending.ticket)
        }
        update.events.append(.delivered(pending.notification))
        let closed = (closedEarly.removeValue(forKey: id) ?? 0) >= pending.ticket || (pending.replacementClosed && pending.id == id)
        defer { earlyResponses.removeAll { $0.id == id } }
        if let match = earlyResponses.first(where: { $0.id == id && pending.ticket <= $0.throughTicket && pending.call.offers($0.action) }) {
            deliveredRecords[key] = nil
            if !closed { update.commands.append(.close(id)) }
            update.events.append(.response(pending.notification, match.response))
        } else {
            pending.id = id
            deliveredRecords[key] = closed ? nil : pending
        }
        return update
    }

    public mutating func fail(ticket: UInt64) -> Update {
        guard let key = tickets.removeValue(forKey: ticket) else { return Update() }
        defer {
            if earlierPosts[key]?.isEmpty == true { earlierPosts[key] = nil }
            discardObsoleteSignals()
        }
        supersededReplacements[ticket] = nil
        if let id = deferredCloses.removeValue(forKey: ticket) {
            return Update(commands: closedEarly[id] != nil || self.key(for: id) != nil ? [] : [.close(id)])
        }
        guard let pending = pendingRecords[key], pending.ticket == ticket else {
            earlierPosts[key]?.removeAll { $0.ticket == ticket }
            return Update()
        }
        pendingRecords[key] = nil
        if let previous = earlierPosts[key]?.popLast() {
            if previous.id != 0 { return deliver(previous, for: key, id: previous.id) }
            pendingRecords[key] = previous
            return Update()
        }
        let leftover = pending.liveReplacement != 0 && deliveredRecords[key] == nil
        return Update(commands: leftover ? [.close(pending.id)] : [])
    }

    @discardableResult
    public mutating func removePending(identifiers: [String]) -> [UInt64] {
        let removed = cancelPending(identifiers: identifiers)
        for (ticket, id) in removed.banners { deferredCloses[ticket] = id }
        return removed.tickets
    }

    mutating func cancelPending(identifiers: [String]) -> (tickets: [UInt64], banners: [UInt64: UInt32]) {
        var banners: [UInt64: UInt32] = [:]
        let identifiers = Set(identifiers)
        let removed = tickets.filter { identifiers.contains($0.value.identifier) }.keys.sorted()
        for ticket in removed { supersededReplacements[ticket] = nil }
        for (key, pending) in pendingRecords where identifiers.contains(key.identifier) {
            if let id = earlierPosts.removeValue(forKey: key)?.first?.id, id != 0 {
                earlyResponses.removeAll { $0.id == id }
                if closedEarly.removeValue(forKey: id) == nil { banners[pending.ticket] = id }
            } else if pending.liveReplacement != 0 && deliveredRecords[key] == nil {
                deferredCloses[pending.ticket] = pending.liveReplacement
            }
            pendingRecords[key] = nil
        }
        discardObsoleteSignals()
        return (removed, banners)
    }

    public mutating func removeDelivered(identifiers: [String]) -> Update {
        let identifiers = Set(identifiers)
        let removed = deliveredRecords.filter { identifiers.contains($0.key.identifier) }.sorted { $0.value.ticket < $1.value.ticket }
        return Update(commands: removed.flatMap { remove($0.key, id: $0.value.id) })
    }

    public mutating func closed(id: UInt32) {
        guard id != 0 else { return }
        if let key = key(for: id) ?? pendingRecords.first(where: { $0.value.id == id })?.key {
            deliveredRecords[key] = nil
            // The daemon can close the replacement under the old ID before Notify replies.
            if pendingRecords[key]?.id == id { pendingRecords[key]?.replacementClosed = true }
        } else if !tickets.isEmpty {
            closedEarly[id] = lastTicket
            if let key = earlierPosts.first(where: { $0.value.first?.id == id })?.key {
                earlierPosts[key]?[0].picture = nil
            }
        }
    }

    public mutating func invoked(id: UInt32, action: String) -> Update {
        switch DesktopNotificationAction(rawValue: action) {
        case .open?: return respond(id, .open, .opened)
        case .dismiss?: return respond(id, .dismiss, .dismissedWithButton)
        case .reply?, nil: return Update()
        }
    }

    public mutating func replied(id: UInt32, text: String) -> Update {
        guard text.contains(where: { !$0.isWhitespace }) else { return Update() }
        return respond(id, .reply, .replied(text))
    }

    public mutating func serverLost() -> [UInt64] {
        let unsent = pendingRecords.values.map(\.ticket).sorted()
        pendingRecords = [:]
        deliveredRecords = [:]
        tickets = [:]
        earlierPosts = [:]
        supersededReplacements = [:]
        deferredCloses = [:]
        closedEarly = [:]
        earlyResponses = []
        return unsent
    }

    private mutating func respond(_ id: UInt32, _ action: DesktopNotificationAction, _ response: PlatformNotificationResponse) -> Update {
        if let key = key(for: id), let record = deliveredRecords[key] {
            guard record.call.offers(action) else { return Update() }
            deliveredRecords[key] = nil
            if pendingRecords[key]?.id == id { pendingRecords[key]?.replacementClosed = true }
            return Update(commands: [.close(id)], events: [.response(record.notification, response)])
        }
        guard id != 0, closedEarly[id] == nil, earlyResponses.count < 64,
              !earlyResponses.contains(where: { $0.id == id && $0.action == action }),
              !pendingRecords.values.contains(where: { $0.id == id }),
              pendingRecords.values.contains(where: { $0.call.offers(action) }) ||
              earlierPosts.values.contains(where: { $0.contains { $0.call.offers(action) } }) else { return Update() }
        if case let .replied(text) = response, text.utf8.count > 16_384 { return Update() }
        earlyResponses.append(EarlyResponse(id: id, throughTicket: lastTicket, action: action, response: response))
        return Update()
    }

    private mutating func remove(_ key: Key, id: UInt32) -> [Command] {
        deliveredRecords[key] = nil
        return pendingRecords[key]?.id == id ? [] : [.close(id)]
    }

    private func key(for id: UInt32) -> Key? {
        deliveredRecords.first { $0.value.id == id }?.key
    }

    private mutating func discardObsoleteSignals() {
        guard !earlyResponses.isEmpty || !closedEarly.isEmpty else { return }
        let oldest = min(pendingRecords.values.lazy.map(\.ticket).min() ?? UInt64.max,
                         earlierPosts.values.lazy.compactMap { $0.first?.ticket }.min() ?? UInt64.max)
        earlyResponses.removeAll { $0.throughTicket < oldest }
        if closedEarly.count > tickets.count {
            closedEarly = closedEarly.filter { id, throughTicket in
                throughTicket >= oldest || deferredCloses.values.contains(id)
            }
        }
    }
}
