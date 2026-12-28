import Foundation
import SwiftSignalKit
import TelegramCore

public enum LaunchNavigation : Equatable {
    case chat(EnginePeer.Id, necessary: Bool)
    case thread(EngineMessage.Id, EngineMessage.Id?, MessageHistoryThreadData?, necessary: Bool)
    case profile(EnginePeer, necessary: Bool)
    case settings
    case story(EnginePeer.Id)
}

private final class PrimaryAccountSelection<Primary: AnyObject>: Disposable {
    private let lock = NSLock()
    private var hasSelection = false
    private var account: Primary?
    private var pending: DisposableSet?
    private var completed = false
    var subscription: Disposable?

    func select(_ account: Primary?) -> DisposableSet? {
        lock.lock()
        guard !completed, !hasSelection || self.account !== account else {
            lock.unlock()
            return nil
        }
        let previousAccount = self.account
        let previousRead = pending
        let read = DisposableSet()
        self.account = account
        hasSelection = true
        pending = read
        lock.unlock()
        withExtendedLifetime(previousAccount) {
            previousRead?.dispose()
        }
        return read
    }

    func isCurrent(_ read: DisposableSet) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending === read
    }

    func finish(_ read: DisposableSet) -> Bool {
        lock.lock()
        guard pending === read else {
            lock.unlock()
            return false
        }
        pending = nil
        let done = completed
        lock.unlock()
        read.dispose()
        return done
    }

    func finishPrimary() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return false }
        completed = true
        return pending == nil
    }

    func dispose() {
        lock.lock()
        completed = true
        let previousAccount = account
        account = nil
        let read = pending
        pending = nil
        let subscription = self.subscription
        self.subscription = nil
        lock.unlock()
        withExtendedLifetime(previousAccount) {
            read?.dispose()
        }
        subscription?.dispose()
    }
}

public func primaryAccountLaunch<Primary: AnyObject, Initial, Folders>(
    _ primary: Signal<Primary?, NoError>,
    initialData: @escaping (Primary) -> Signal<Initial, NoError>,
    folders: @escaping (Primary) -> Signal<Folders, NoError>
) -> Signal<(account: Primary, initialData: Initial, folders: Folders)?, NoError> {
    Signal { subscriber in
        let selection = PrimaryAccountSelection<Primary>()
        selection.subscription = primary.start(next: { account in
            guard let read = selection.select(account), selection.isCurrent(read) else { return }
            func finish() {
                if selection.finish(read) {
                    subscriber.putCompletion()
                }
            }
            guard let account else {
                Queue.mainQueue().async {
                    guard selection.isCurrent(read) else { return }
                    subscriber.putNext(nil)
                    finish()
                }
                return
            }
            let initial = initialData(account)
            guard selection.isCurrent(read) else { return }
            var startedFolders = false
            read.add(initial.start(next: { data in
                guard !startedFolders, selection.isCurrent(read) else { return }
                startedFolders = true
                let source = folders(account)
                guard selection.isCurrent(read) else { return }
                read.add((source |> take(1)).start(next: { folders in
                    Queue.mainQueue().async {
                        if selection.isCurrent(read) {
                            subscriber.putNext((account, data, folders))
                        }
                    }
                }, completed: {
                    Queue.mainQueue().async(finish)
                }))
            }, completed: {
                if !startedFolders {
                    Queue.mainQueue().async(finish)
                }
            }))
        }, completed: {
            if selection.finishPrimary() {
                subscriber.putCompletion()
            }
        })
        return selection
    }
}
