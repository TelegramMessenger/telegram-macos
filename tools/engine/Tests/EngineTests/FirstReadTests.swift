import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class FirstReadTests: FolderTests {
    private let saved = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
    private let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8))
    private let held = DispatchSemaphore(value: 0)
    private let seen = Atomic<[String]>(value: [])

    private func note(_ step: String) {
        _ = seen.modify { $0 + [step] }
    }

    func testOnlyWhatIsFollowedGoesBeforeTheWaitingWrites() throws {
        let postbox = try XCTUnwrap(testPostbox(root))
        let data = TelegramEngine.EngineData(accountPeerId: saved, postbox: postbox)
        let done = expectation(description: "the last step")

        _ = postbox.transaction(changing: []) { _ in self.held.wait() }.start()
        _ = postbox.transaction(changing: [saved]) { _ in self.note("save") }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("write") }.start()
        _ = postbox.first(history(of: .peer(peerId: saved, threadId: nil), in: postbox), of: [saved]).start(next: { _ in self.note("saved chat") })
        _ = postbox.first(history(of: .peer(peerId: other, threadId: nil), in: postbox), of: [other]).start(next: { _ in
            self.note("other chat")
            _ = postbox.transaction { _ in self.note("nested write") }.start(completed: { done.fulfill() })
        })
        _ = data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("read once") })
        _ = data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("followed") })
        _ = data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: saved)).start(next: { _ in self.note("saved peer") })
        _ = postbox.transaction { _ in self.note("last") }.start()
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["other chat", "read once", "followed", "save", "saved chat", "saved peer", "write", "last", "nested write"])
    }

    func testReadsThatStartEachOtherLetTheWaitingWritesThrough() throws {
        let postbox = try XCTUnwrap(testPostbox(root))
        let done = expectation(description: "the last read")

        func read(_ number: Int) {
            _ = postbox.first(history(of: .peer(peerId: other, threadId: nil), in: postbox), of: [other]).start(next: { _ in
                self.note("read \(number)")
                number == 500 ? done.fulfill() : read(number + 1)
            })
        }

        _ = postbox.transaction(changing: []) { _ in self.held.wait() }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("first write") }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("second write") }.start()
        read(1)
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertLessThan(try XCTUnwrap(seen.with { $0.firstIndex(of: "second write") }), 10)
    }

    func testTheFirstHistoryHasTheEarlierChangesOfItsChat() throws {
        for named in [Set([saved]), nil] {
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                self.store([self.message(4, date: 40)], in: transaction)
            }, [1, 2, 7, 3, 4])
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                transaction.deleteMessages([self.message(3, date: 30).index!.id], forEachMedia: nil)
            }, [1, 2, 7])
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                let moved = self.message(7, date: 50, isSending: true)
                transaction.updateMessage(moved.index!.id) { _ in .update(moved) }
            }, [1, 2, 3, 7])
        }
    }

    func testAWriteThatNamesNoChatIsWaitedForByEveryChat() throws {
        initializeAccountManagement()
        let comments = ReplyThreadMessageAttribute(count: 1, latestUsers: [], commentsPeerId: other, maxMessageId: nil, maxReadMessageId: nil)
        XCTAssertEqual(try firstHistory(after: nil, shown: { $0.map { $0.attributes.count } }) { transaction in
            transaction.addPeer(self.other)
            let post = self.message(3, date: 30, attributes: [comments])
            transaction.updateMessage(post.index!.id) { _ in .update(post) }
        }, [0, 0, 0, 1])
        XCTAssertEqual(try firstHistory(after: nil) { transaction in
            let sending = MessageId(peerId: self.saved, namespace: Namespaces.Message.Local, id: 7)
            transaction.updateMessage(sending) { _ in .update(self.message(5, date: 50)) }
        }, [1, 2, 3, 5])
    }

    func testAPeerThatIsBeingAddedIsFound() throws {
        for named in [Set([saved]), nil] {
            for follows in [true, false] {
                let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString)))
                let data = TelegramEngine.EngineData(accountPeerId: other, postbox: postbox), item = TelegramEngine.EngineData.Item.Peer.Peer(id: saved)
                _ = postbox.transaction(changing: [other]) { _ in Thread.sleep(forTimeInterval: 0.08) }.start()
                _ = postbox.transaction(changing: named) { $0.addPeer(self.saved) }.start()
                let peer = awaited(follows ? data.subscribe(item) : data.get(item))
                XCTAssertEqual(try XCTUnwrap(peer)?.id, saved)
            }
        }
    }

    func testAnEntryThatIsBeingWrittenIsRead() throws {
        let key = PreferencesKeys.contentSettings, cached = ItemCacheEntryId(collectionId: 1, key: key)
        let location = ChatLocationInput.peer(peerId: saved, threadId: nil)
        let reads: [(names: Set<AnyHashable>?, isFresh: Bool)] = [
            (location.entries(with: [.preferencesEntry(key), .cacheEntry(cached), .peer(other)]), true), (location.entries(with: []), false), (nil, true),
        ]
        for write in [key, cached, other] as [AnyHashable] {
            for (names, isFresh) in reads {
                XCTAssertEqual(try order(of: names, after: [write]), isFresh ? ["change", "read"] : ["read", "change"])
            }
        }
        for follows in [true, false] {
            let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString)))
            let data = TelegramEngine.EngineData(accountPeerId: other, postbox: postbox)
            let setting = TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key)
            let stored = TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: 1, id: key)
            _ = postbox.transaction(changing: [other]) { _ in Thread.sleep(forTimeInterval: 0.08) }.start()
            _ = postbox.transaction(changing: [key]) { $0.setPreferencesEntry(key: key, value: PreferencesEntry(LimitsConfiguration.defaultValue)) }.start()
            _ = postbox.transaction(changing: [cached]) { $0.putItemCacheEntry(id: cached, entry: CodableEntry(LimitsConfiguration.defaultValue)!) }.start()
            XCTAssertNotNil(try XCTUnwrap(awaited(follows ? data.subscribe(setting) : data.get(setting))))
            XCTAssertNotNil(try XCTUnwrap(awaited(follows ? data.subscribe(stored) : data.get(stored))))
        }
    }

    private func order(of names: Set<AnyHashable>?, after change: Set<AnyHashable>?) throws -> [String] {
        let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString))), done = expectation(description: "both")
        done.expectedFulfillmentCount = 2
        _ = seen.swap([])
        _ = postbox.transaction(changing: []) { _ in Thread.sleep(forTimeInterval: 0.08) }.start()
        _ = postbox.transaction(changing: change) { _ in self.note("change") }.start(completed: { done.fulfill() })
        read(in: postbox, of: names) {
            self.note("read")
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return seen.with { $0 }
    }

    func testAReadStartsInItsTurnAtTheLatest() {
        let queue = Queue(), started = expectation(description: "the read")
        queue.justDispatch { self.held.wait() }
        queue.justDispatch { queue.justDispatch { self.note("write") } }
        _ = queue.startFirst(when: { false }) {
            self.note("read")
            started.fulfill()
        }
        queue.justDispatch { queue.justDispatch { self.note("later write") } }
        held.signal()

        wait(for: [started], timeout: 30)
        queue.sync {}
        XCTAssertEqual(seen.with { $0.prefix(2) }, ["write", "read"])
    }

    func testAReadOfNoCertainChatWaitsForEveryChangeOfAChat() throws {
        for (named, steps) in [([saved], ["change", "read"]), (nil, ["change", "read"]), ([], ["read", "change"])] as [(Set<AnyHashable>?, [String])] {
            XCTAssertEqual(try order(of: nil, after: named), steps)
        }
    }

    func testACancelledReadNeverStarts() throws {
        let postbox = try XCTUnwrap(testPostbox(root)), done = expectation(description: "the last write")
        let read = Signal<Void, NoError> { _ in
            self.note("read")
            return EmptyDisposable
        }
        _ = postbox.transaction(changing: [saved]) { _ in self.held.wait() }.start()
        let waiting = [saved, other].map { postbox.first(read, of: [$0]).start() }
        waiting.forEach { $0.dispose() }
        held.signal()
        _ = postbox.transaction { _ in }.start(completed: { done.fulfill() })

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, [])
    }

    func testWritesKeepTheOrderInWhichTheyWereAskedFor() {
        for hasTurns in [true, false] {
            let queue = Queue(), done = expectation(description: "the writes")
            let order = (hasTurns ? ["before the read"] : []) + ["by the read", "by the read next"] + (hasTurns ? ["after the read"] : []) + ["by a callback", "by a waiting object"]
            done.expectedFulfillmentCount = order.count
            _ = seen.swap([])
            func write(_ name: String) {
                queue.dispatchTurn(userInteractive: false) {
                    self.note(name)
                    done.fulfill()
                }
            }
            queue.justDispatch { self.held.wait() }
            if hasTurns {
                queue.justDispatch { write("before the read") }
                queue.dispatchTurn(userInteractive: false) { write("after the read") }
            }
            _ = queue.startFirst(when: { true }) {
                write("by the read")
                write("by the read next")
            }
            queue.justDispatch { write("by a callback") }
            QueueLocalObject(queue: queue, generate: { NSObject() }).with { _ in write("by a waiting object") }
            held.signal()

            wait(for: [done], timeout: 30)
            XCTAssertEqual(seen.with { $0 }, order)
        }
    }

    func testAWriteReachesTheQueueBeforeALaterOneGetsItsNumber() {
        let queue = Queue(), asked = DispatchSemaphore(value: 0), done = expectation(description: "both writes")
        done.expectedFulfillmentCount = 2
        func write(_ name: String, whileAsking: @escaping () -> Void = {}) {
            queue.takePlace { place in
                whileAsking()
                return {
                    queue.dispatchTurn(userInteractive: false, at: place) {
                        self.note(name)
                        done.fulfill()
                    }
                }
            }
        }
        Thread.detachNewThread {
            write("first") {
                asked.signal()
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        asked.wait()
        write("second")

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["first", "second"])
    }

    func testTheLaterDraftAndTheLaterVisibilityStay() throws {
        let shown = PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil)
        let orders: [String: (Postbox, @escaping () -> Void, @escaping () -> Void) -> Void] = [
            "by a read, then by a completion": { postbox, first, second in
                self.hold(postbox)
                _ = postbox.transaction(changing: []) { _ in }.start(completed: second)
                self.read(in: postbox, first)
            },
            "from outside, then by a read": { postbox, first, second in
                self.hold(postbox)
                first()
                self.read(in: postbox, second)
            },
            "from outside, then by a completion": { postbox, first, second in
                self.hold(postbox, completed: second)
                first()
            },
        ]
        for (name, ask) in orders {
            XCTAssertEqual(try stored(old: 1, new: 2, ask, write: { transaction, date in
                let draft = StoredPeerChatInterfaceState(overrideChatTimestamp: date, historyScrollMessageIndex: nil, associatedMessageIds: [], data: nil)
                transaction.setPeerChatInterfaceState(self.saved, state: draft)
            }, read: { $0.getPeerChatInterfaceState(self.saved)?.overrideChatTimestamp }), 2, name)
            XCTAssertEqual(try stored(old: shown, new: .notIncluded, ask, write: { $0.updatePeerChatListInclusion(self.saved, inclusion: $1) },
                                      read: { $0.getPeerChatListInclusion(self.saved) }), .notIncluded, name)
        }
    }

    private func hold(_ postbox: Postbox, completed: @escaping () -> Void = {}) {
        let running = DispatchSemaphore(value: 0)
        _ = postbox.transaction(changing: []) { _ in
            running.signal()
            self.held.wait()
        }.start(completed: completed)
        running.wait()
    }

    private func read(in postbox: Postbox, of names: Set<AnyHashable>? = [], _ start: @escaping () -> Void) {
        _ = postbox.first(Signal<Void, NoError> { _ in
            start()
            return EmptyDisposable
        }, of: names).start()
    }

    private func stored<T>(old: T, new: T, _ ask: (Postbox, @escaping () -> Void, @escaping () -> Void) -> Void,
                           write: @escaping (Transaction, T) -> Void, read: @escaping (Transaction) -> T?) throws -> T? {
        let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString))), done = expectation(description: "both writes")
        done.expectedFulfillmentCount = 2
        func save(_ value: T) {
            _ = postbox.transaction { write($0, value) }.start(completed: { done.fulfill() })
        }
        ask(postbox, { save(old) }, { save(new) })
        held.signal()
        wait(for: [done], timeout: 30)
        return try XCTUnwrap(awaited(postbox.transaction { read($0) }))
    }

    func testAWriteOfACompletionThatWaitedForTransactionsStaysBehindTheRead() throws {
        let postbox = try XCTUnwrap(testPostbox(root)), queue = Postbox.sharedQueue, done = expectation(description: "both writes")
        done.expectedFulfillmentCount = 2
        func write(_ name: String) {
            _ = postbox.transaction { _ in self.note(name) }.start(completed: { done.fulfill() })
        }
        postbox.setCanBeginTransactions(false)
        _ = postbox.transaction { _ in }.start(completed: { write("by the completion") })
        (1 ... 3).forEach { _ in queue.sync {} }
        queue.justDispatch { self.held.wait() }
        _ = queue.startFirst(when: { true }) { write("by the read") }
        postbox.setCanBeginTransactions(true)
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["by the read", "by the completion"])
    }

    private func firstHistory(after named: Set<PeerId>?, shown: @escaping ([Message]) -> [Int] = { $0.map { Int($0.id.id) } },
                              _ change: @escaping (Transaction) -> Void) throws -> [Int] {
        let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString)))
        _ = awaited(postbox.transaction { transaction in
            self.store([1, 2, 3].map { self.message($0, date: $0 * 10) } + [self.message(7, date: 25, isSending: true)], in: transaction)
        })
        let unrelated = Atomic(value: false)
        _ = postbox.transaction(changing: [other]) { _ in Thread.sleep(forTimeInterval: 0.08) }.start()
        _ = postbox.transaction(changing: named, change).start()
        _ = postbox.transaction(changing: [other]) { _ in _ = unrelated.swap(true) }.start()
        let read = postbox.first(history(of: .peer(peerId: saved, threadId: nil), in: postbox), of: [saved])
        let first = awaited(read |> map { view in
            XCTAssertFalse(unrelated.with { $0 })
            return shown(view.0.entries.map { $0.message })
        })
        return try XCTUnwrap(first)
    }

    private func store(_ messages: [StoreMessage], in transaction: Transaction) {
        _ = transaction.addMessages(messages, location: .Random)
        transaction.closeHistoryRange(peerId: saved, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
    }

    private func message(_ number: Int32, date: Int32, isSending: Bool = false, attributes: [MessageAttribute] = []) -> StoreMessage {
        let namespace = isSending ? Namespaces.Message.Local : Namespaces.Message.Cloud
        return StoreMessage(id: MessageId(peerId: saved, namespace: namespace, id: number), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                            threadId: nil, timestamp: date, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                            text: "", attributes: attributes, media: [])
    }
}

private extension Transaction {
    func addPeer(_ id: PeerId) {
        updatePeersInternal([TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                                          restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                          backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
                                          verificationIconFileId: nil)]) { _, updated in updated }
    }
}
