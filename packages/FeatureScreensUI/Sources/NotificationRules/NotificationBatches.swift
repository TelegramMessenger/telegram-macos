import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public func startNotificationBatches<Message, Reaction>(messages: Signal<[Message], NoError>, reactions: Signal<[Reaction], NoError>,
                                                  start: (Signal<([Message], [Reaction]), NoError>) -> Disposable) -> Disposable {
    let subscriptions = DisposableSet()
    subscriptions.add(start(messages |> map { ($0, []) }))
    subscriptions.add(start(reactions |> map { ([], $0) }))
    return subscriptions
}

public func deliverNotificationBatches<Batch>(screenLocked: Signal<Bool, NoError>) -> (Signal<(Batch, Bool), NoError>) -> Signal<(Batch, Bool), NoError> {
    { batches in
        batches |> deliverOnMainQueue |> mapToQueue { batch, wasLocked -> Signal<(Batch, Bool), NoError> in
            if wasLocked { return .single((batch, true)) }
            return screenLocked |> take(1) |> deliverOnMainQueue |> map { (batch, $0) }
        }
    }
}

public func shouldPrepareNotifications(primary: Bool, notifyAllAccounts: Bool, enabled: Bool, muteUntil: Int32,
                                now: @autoclosure () -> Int32 = Int32(Date().timeIntervalSince1970)) -> Bool {
    enabled && (primary || notifyAllAccounts) && muteUntil < now()
}

public func notificationPhotos<Key, Photo>(screenLocked: Signal<Bool, NoError>,
                                    load: @escaping () -> [(Key, Signal<Photo, NoError>)]) -> Signal<([(Key, Photo)], Bool), NoError> {
    screenLocked |> distinctUntilChanged |> mapToSignal { locked -> Signal<([(Key, Photo)], Bool), NoError> in
        guard !locked else { return .single(([], true)) }
        let photos = load()
        if photos.isEmpty { return .single(([], false)) }
        if photos.count == 1 {
            let (key, photo) = photos[0]
            return photo |> map { ([(key, $0)], false) }
        }
        return combineLatest(photos.map { $0.1 }) |> map { values in (values.indices.map { (photos[$0].0, values[$0]) }, false) }
    } |> take(1)
}

public func notificationPhotosByKey<Key: Hashable, Photo>(_ photos: [(Key, Photo?)]) -> [Key: Photo] {
    photos.reduce(into: [:]) { result, photo in
        if let image = photo.1 { result[photo.0] = image }
    }
}

public func notificationResources<Resource>(_ resources: Signal<Resource, NoError>, lockedValue: Resource,
                                     initiallyLocked: Bool, screenLocked: Signal<Bool, NoError>) -> Signal<(Resource, Bool), NoError> {
    guard !initiallyLocked else { return .single((lockedValue, true)) }
    return screenLocked |> distinctUntilChanged |> mapToSignal { locked -> Signal<(Resource, Bool), NoError> in
        guard !locked else { return .single((lockedValue, true)) }
        return resources |> map { ($0, false) }
    } |> take(1)
}

public func storyNotificationResources<Photo, Path>(photos: Signal<[Photo], NoError>, paths: Signal<[Path], NoError>,
                                              initiallyLocked: Bool, screenLocked: Signal<Bool, NoError>) -> Signal<([Photo], [Path], Bool), NoError> {
    notificationResources(combineLatest(photos, paths), lockedValue: ([], []), initiallyLocked: initiallyLocked, screenLocked: screenLocked)
    |> map { resources, locked in (resources.0, resources.1, locked) }
}

public final class NotificationSubscriptions<Instance: AnyObject> {
    private typealias Entry = (account: Instance, primary: Bool, listeners: Disposable)

    private var active: [AccountRecordId: Entry] = [:]

    public init() {}

    public func update(_ accounts: [(AccountRecordId, Instance)], primary: AccountRecordId?, start: (Instance, Bool) -> (Disposable, Disposable)) {
        for id in active.keys where !accounts.contains(where: { $0.0 == id }) {
            active.removeValue(forKey: id)?.listeners.dispose()
        }
        for (id, account) in accounts {
            let isPrimary = id == primary
            if let entry = active[id], entry.account === account, entry.primary == isPrimary { continue }
            active.removeValue(forKey: id)?.listeners.dispose()
            let (observer, listeners) = start(account, isPrimary)
            active[id] = (account, isPrimary, ActionDisposable { observer.dispose(); listeners.dispose() })
        }
    }

    deinit {
        for entry in active.values { entry.listeners.dispose() }
    }
}

public final class StoryNotificationHistory {
    private let knownTimestamps = Atomic<[(PeerId, Int32)]?>(value: nil)

    public init() {}

    public func update(_ items: [EngineStorySubscriptions.Item], accountId: PeerId, minTimestamp: Int32) -> [EnginePeer]? {
        guard !items.isEmpty else { return knownTimestamps.swap([]) == nil ? nil : [] }
        let current = items.map { ($0.peer.id, $0.lastTimestamp) }
        guard let previous = knownTimestamps.swap(current) else { return nil }
        lazy var timestamps = Dictionary(previous, uniquingKeysWith: { _, last in last })
        var lookups = 0, newPeers: [EnginePeer] = []
        for (index, item) in items.enumerated() where item.hasUnseen && item.lastTimestamp >= minTimestamp {
            let id = current[index].0
            guard id != accountId else { continue }
            lookups += 1
            let last = lookups <= 4 ? previous.last(where: { $0.0 == id })?.1 : timestamps[id]
            if item.lastTimestamp > (last ?? 0) { newPeers.append(item.peer) }
        }
        return newPeers
    }
}

public struct StoryNotification {
    public let peer: EnginePeer, hideSender: Bool, sound: PeerMessageSound
    public init(peer: EnginePeer, hideSender: Bool, sound: PeerMessageSound) {
        (self.peer, self.hideSender, self.sound) = (peer, hideSender, sound)
    }
}

public func storyNotificationPhotos<Photo>(_ notifications: [StoryNotification], screenLocked: Bool,
                                           load: (Peer) -> Signal<(PeerId, Photo?), NoError>) -> Signal<[(PeerId, Photo?)], NoError> {
    guard !screenLocked else { return .single([]) }
    var photos: [Signal<(PeerId, Photo?), NoError>] = []
    for notification in notifications where !notification.hideSender {
        if photos.isEmpty { photos.reserveCapacity(notifications.count) }
        photos.append(load(notification.peer._asPeer()))
    }
    if photos.count == 1 { return photos[0] |> map { [$0] } }
    return combineLatest(photos)
}
