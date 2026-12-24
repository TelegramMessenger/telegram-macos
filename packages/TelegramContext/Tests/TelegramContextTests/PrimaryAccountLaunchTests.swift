import SwiftSignalKit
import XCTest
@testable import TelegramContext

final class PrimaryAccountLaunchTests: XCTestCase {
    private final class Account {
        let initial = ValuePipe<Int>()
        let folders = ValuePipe<Int>()
        var reads = 0
        var cancellations = 0

        func read() -> Signal<Int, NoError> {
            reads += 1
            return initial.signal() |> take(1)
        }

        func loadFolders() -> Signal<Int, NoError> {
            folders.signal() |> afterDisposed { [weak self] in
                self?.cancellations += 1
            }
        }
    }

    private func observe(_ primary: ValuePipe<Account?>, _ next: @escaping ([Int]) -> Void) -> Disposable {
        primaryAccountLaunch(primary.signal(), initialData: { $0.read() }, folders: { $0.loadFolders() })
        .start(next: { result in
            XCTAssertTrue(Thread.isMainThread)
            next(result.map { [$0.initialData, $0.folders] } ?? [])
        })
    }

    func testSwitchCancelsPreviousFoldersBeforeNextAccountFinishesReading() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let first = Account()
            let second = Account()
            var received: [[Int]] = []
            let token = observe(primary) { received.append($0) }
            defer { token.dispose() }
            primary.putNext(first)
            first.initial.putNext(1)
            primary.putNext(first)
            XCTAssertEqual(first.reads, 1)
            XCTAssertEqual(first.cancellations, 0)
            primary.putNext(second)
            XCTAssertEqual(first.cancellations, 1)
            first.folders.putNext(10)
            XCTAssertTrue(received.isEmpty)
            second.initial.putNext(2)
            second.folders.putNext(20)
            second.folders.putNext(21)
            XCTAssertEqual(received, [[2, 20]])
            XCTAssertEqual(second.cancellations, 1)
        }
    }

    func testLogoutAndReselectionCancelEarlierReads() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let account = Account()
            var received: [[Int]] = []
            let token = observe(primary) { received.append($0) }
            primary.putNext(nil)
            primary.putNext(nil)
            primary.putNext(account)
            primary.putNext(nil)
            account.initial.putNext(1)
            account.folders.putNext(10)
            primary.putNext(account)
            account.initial.putNext(2)
            account.folders.putNext(20)
            primary.putNext(nil)
            primary.putNext(account)
            account.initial.putNext(3)
            token.dispose()
            account.folders.putNext(30)
            XCTAssertEqual(account.reads, 3)
            XCTAssertEqual(received, [[], [], [2, 20], []])
            XCTAssertEqual(account.cancellations, 2)
        }
    }

    func testEmptyTransactionCompletesWithoutOpeningFolders() {
        Queue.mainQueue().sync {
            let account = Account()
            var completed = false
            let signal = primaryAccountLaunch(.single(account), initialData: { _ -> Signal<Int, NoError> in
                .complete()
            }, folders: { current in
                XCTFail("Unexpected read")
                return current.loadFolders()
            })
            let token = signal.start(next: { _ in XCTFail("Unexpected account") }, completed: { completed = true })
            defer { token.dispose() }
            XCTAssertTrue(completed)
        }
    }

    func testSwitchDuringInitialReadDoesNotOpenOldFolders() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let first = Account()
            let second = Account()
            var folderReads = 0
            var received: [Int] = []
            let launch = primaryAccountLaunch(primary.signal(), initialData: { account -> Signal<Int, NoError> in
                if account === first {
                    primary.putNext(second)
                    return .single(1)
                }
                return .single(2)
            }, folders: { account -> Signal<Int, NoError> in
                folderReads += 1
                return .single(account === first ? 10 : 20)
            })
            let token = launch.start(next: { received.append($0?.folders ?? 0) })
            defer { token.dispose() }
            primary.putNext(first)
            XCTAssertEqual(folderReads, 1)
            XCTAssertEqual(received, [20])
        }
    }

    func testSwitchDuringSetupDoesNotStartTheSupersededRead() {
        Queue.mainQueue().sync {
            for switchingInFolders in [false, true] {
                let primary = ValuePipe<Account?>()
                let first = Account()
                let second = Account()
                var started: [Int] = []
                var received: [Int] = []
                func read(_ value: Int) -> Signal<Int, NoError> {
                    Signal { subscriber in
                        started.append(value)
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                }
                let signal = primaryAccountLaunch(primary.signal(), initialData: { account in
                    if account === first && !switchingInFolders {
                        primary.putNext(second)
                    }
                    return read(account === first ? 1 : 2)
                }, folders: { account in
                    if account === first {
                        primary.putNext(second)
                    }
                    return read(account === first ? 10 : 20)
                })
                let token = signal.start(next: { received.append($0?.folders ?? 0) })
                primary.putNext(first)
                token.dispose()
                XCTAssertEqual(started, switchingInFolders ? [1, 2, 20] : [2, 20])
                XCTAssertEqual(received, [20])
            }
        }
    }

    func testDisposingDuringFolderSetupDoesNotStartTheRead() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let token = MetaDisposable()
            let signal = primaryAccountLaunch(primary.signal(), initialData: { _ in .single(1) }, folders: { _ in
                token.dispose()
                return Signal<Int, NoError> { _ in
                    XCTFail("Started folders after disposal")
                    return EmptyDisposable
                }
            })
            token.set(signal.start(next: { _ in XCTFail("Delivered after disposal") }))
            primary.putNext(Account())
        }
    }

    func testSwitchWhileCancellingPendingFoldersKeepsTheLastAccount() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let first = Account()
            let skipped = Account()
            let last = Account()
            var received: [Int] = []
            let signal = primaryAccountLaunch(primary.signal(), initialData: { account in
                account.reads += 1
                return .single(1)
            }, folders: { account in
                account.loadFolders() |> afterDisposed {
                    if account === first {
                        primary.putNext(last)
                    }
                }
            })
            let token = signal.start(next: { received.append($0?.folders ?? 0) })
            primary.putNext(first)
            primary.putNext(skipped)
            last.folders.putNext(30)
            token.dispose()
            XCTAssertEqual(skipped.reads, 0)
            XCTAssertEqual(last.reads, 1)
            XCTAssertEqual(received, [30])
            XCTAssertEqual(first.cancellations, 1)
            XCTAssertEqual(last.cancellations, 1)
        }
    }

    func testLogoutDuringSynchronousFolderReplayStaysLoggedOut() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let account = Account()
            var received: [Int] = []
            let launch = primaryAccountLaunch(primary.signal(), initialData: { _ in .single(1) }, folders: { current in
                Signal<Int, NoError> { subscriber in
                    primary.putNext(nil)
                    subscriber.putNext(10)
                    return ActionDisposable { current.cancellations += 1 }
                }
            })
            let token = launch.start(next: { received.append($0?.folders ?? 0) })
            defer { token.dispose() }
            primary.putNext(account)
            XCTAssertEqual(received, [0])
            XCTAssertEqual(account.cancellations, 1)
        }
    }

    func testReplacedReadCannotCompleteTheSelectionWhileNewFoldersArePending() {
        Queue.mainQueue().sync {
            let first = Account()
            let second = Account()
            var switchAccount: (() -> Void)?
            let primary = Signal<Account?, NoError> { subscriber in
                switchAccount = { subscriber.putNext(second) }
                subscriber.putNext(first)
                switchAccount = nil
                subscriber.putCompletion()
                return EmptyDisposable
            }
            var received: [Int] = []
            var completed = false
            let launch = primaryAccountLaunch(primary, initialData: { current -> Signal<Int, NoError> in
                if current === first {
                    switchAccount?()
                    return .complete()
                }
                return .single(2)
            }, folders: { $0.loadFolders() })
            let token = launch.start(next: { received.append($0?.folders ?? 0) }, completed: { completed = true })
            defer { token.dispose() }
            XCTAssertFalse(completed)
            second.folders.putNext(20)
            XCTAssertEqual(received, [20])
            XCTAssertTrue(completed)
            XCTAssertEqual(second.cancellations, 1)
        }
    }

    func testReselectingTheSameAccountDoesNotReviveItsFirstRead() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let account = Account()
            var received: [Int] = []
            let launch = primaryAccountLaunch(primary.signal(), initialData: { current -> Signal<Int, NoError> in
                current.reads += 1
                let read = current.reads
                if read == 1 {
                    primary.putNext(nil)
                    primary.putNext(current)
                }
                return .single(read)
            }, folders: { _ in .single(10) })
            let token = launch.start(next: { received.append($0?.initialData ?? 0) })
            defer { token.dispose() }
            primary.putNext(account)
            XCTAssertEqual(received, [0, 2])
        }
    }

    func testLaunchReleasesCompletedReadsBeforeTheNextSelection() {
        Queue.mainQueue().sync {
            let count = 512
            let primaries = (0..<count).map { _ in ValuePipe<Account?>() }
            let account = Account()
            var tokens: [Disposable] = []
            tokens.reserveCapacity(count)
            var received = 0
            #if os(macOS)
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            #endif
            for primary in primaries {
                let launch = primaryAccountLaunch(primary.signal(), initialData: { _ in .single(1) }, folders: { _ in .single(2) })
                tokens.append(launch.start(next: { _ in received += 1 }))
                primary.putNext(account)
                primary.putNext(account)
            }
            #if os(macOS)
            malloc_zone_statistics(nil, &after)
            #endif
            tokens.forEach { $0.dispose() }
            for primary in primaries {
                primary.putNext(nil)
            }
            XCTAssertEqual(received, count)
            #if os(macOS)
            XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), count * 18)
            #endif
        }
    }

    func testPendingAccountReleasedOnLogout() {
        Queue.mainQueue().sync {
            let primary = ValuePipe<Account?>()
            let token = observe(primary) { _ in }
            defer { token.dispose() }
            weak var pending: Account?
            do {
                let account = Account()
                pending = account
                primary.putNext(account)
                account.initial.putNext(1)
            }
            XCTAssertNotNil(pending)
            primary.putNext(nil)
            XCTAssertNil(pending)
        }
    }

    func testAlreadyQueuedFolderResultCannotRestorePreviousAccount() {
        let drained = expectation(description: "main queue drained")
        let primary = ValuePipe<Account?>()
        let account = Account()
        var received: [[Int]] = []
        let token = observe(primary) { received.append($0) }
        defer { token.dispose() }
        Queue.mainQueue().sync {
            primary.putNext(account)
            account.initial.putNext(1)
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                account.folders.putNext(10)
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
            primary.putNext(nil)
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(received, [[]])
    }
}
